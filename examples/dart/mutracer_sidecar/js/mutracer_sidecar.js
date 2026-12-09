// MuTracer sidecar: path-traces the mirrored Thermion scene on Thermion's own
// browser GPUDevice, composites the result over Thermion's offscreen
// (present-skip) output, and presents the composite on the viewer canvas.
//
// Shared-device import: the engine publishes its GPUDevice on
// Module['thermionWebGPUDevice'] (Thermion_exportWebGPUDevice, which resolves
// the WGPUDevice handle through Emscripten's WebGPU.getJsObject). MuTracer
// takes caller-owned devices via EngineParams.device; internally Emscripten's
// WebGPU.importJsDevice is exactly this JS-object -> handle direction, so
// both engines submit to the same GPUDevice and queues.
//
// The Dart side (web/main.dart) describes its static geometry once as JSON on
// window.thermionSidecarScene and fires 'thermion-sidecar-ready'. This module
// mirrors that description into @meimu/mutracer and commits it with a single
// Engine.update() (the geometry never changes afterwards, so the static BLAS
// is built exactly once). Everything that changes afterwards comes through two
// per-frame channels the Dart side owns:
//
//   window.thermionSidecarCamera  { viewMatrix, position, focus, revision }
//       refreshed EVERY frame. `revision` only increments when the orbit
//       camera moved; a new revision is applied to the MuTracer camera (the
//       column-major view matrix is inverted into its camera-to-world
//       transform) and resets the sample accumulation.
//   window.thermionSidecarMode    'raytrace' | 'viewport'
//       'raytrace' (default): MuTracer's interactive policy — a cheap PREVIEW
//       Render (reduced resolution, adaptive scale) is shown while the camera
//       is moving, the full Render converges once it is stable — and
//       display.present() runs the composite pass below.
//       'viewport': no path tracing at all; Thermion's offscreen snapshot is
//       drawn unchanged to the visible canvas (pass-through of the Filament
//       raster frame). Both modes are presented by this sidecar, on the shared
//       device, and the single offscreen swapchain is kept in both.
//
// Raytrace motion: the first trace() after an accumulation reset can be a
// hidden timing probe (0 samples) and a sample slower than the tile budget is
// split over several refine() calls, so "restart, refine once, present if
// samples > 0" never presents while the camera changes every frame — the
// image froze during a drag and jumped on release. Now a camera change
// restarts the preview and refines it (capped) until it has a visible sample
// for the new view, and present() is called EVERY frame: `render` has the
// preview as its fallback, so display.present(render) shows the preview until
// the full image has its own sample for the current view.
//
// Compositing: every frame (after Thermion rendered) the hidden offscreen
// canvas' current swapchain texture is copied into a sampleable texture on the
// shared queue; Display.addPostProcess registers a pass that runs inside
// engine.display.present() on the same device and blends the path-traced
// image over that copy. present() then draws the blended image to the visible
// canvas — Thermion itself never presents (its swapchain is skipPresent).
// Filament skips frames while the previous frame is still pending on the GPU,
// and Blink hands out a blank texture to the first getCurrentTexture() caller
// of every frame, so the snapshot is only taken on frames Thermion actually
// rendered (see makeCompositor); on skipped frames the latest snapshot is
// reused by both modes.
//
// Screenshot capture: window.thermionSidecarCapture() resolves with the RGBA8
// pixels (top-left origin) of the frame the sidecar presents next. The readback
// (copyTextureToBuffer + mapAsync) is issued in the frame loop right after the
// present of the same frame, on the visible canvas' current texture — the one
// MuTracer just drew into (see makeFrameReader). Requests are queued until a
// frame is actually presented; they are never served from a blank texture.
import {
  Engine,
  Render,
  Camera,
  Mesh,
  Geometry,
  GeometryAttribute as Attribute,
  OpenPBRMaterial,
  DirectionalLight,
} from '@meimu/mutracer';
import { runBake, faceMap } from './mutracer_bake.js';

const progressEl = document.getElementById('progress');
const statusEl = document.getElementById('status');
const setStatus = (text) => {
  // Dart owns the mode + controls hint (#mode_label); progress goes to
  // #progress so the two never overwrite each other.
  (progressEl ?? statusEl)?.replaceChildren(document.createTextNode(text));
};
const fail = (message) => {
  setStatus(message);
  throw new Error(message);
};

// Sidecar-tunable parameters (URL query):
//   ?samples=N   path-traced samples to accumulate (default 256)
//   ?blend=F     0..1 weight of the path-traced image over Thermion's (0.85)
//   ?exposure=E  linear exposure for the path-traced image (1)
//   ?mode=viewport  start in viewport mode (handled by Dart; see main.dart)
//   ?bake=1          cube bake experiment (js/mutracer_bake.js, README "Bake
//                    experiment"): after the scene is committed the sidecar
//                    path-traces the cube from 14 directions into a texture
//                    atlas and exposes window.thermionBakeResult(). Off by
//                    default: without it nothing below changes.
//   ?bakesize=N     bake view size in px; the atlas is 3x2 tiles of N px
//                    (default 256)
//   ?bakesamples=N   samples per bake view (default 64)
//   ?bakedenoiser=X  MuTracer denoiser on the bake views: jnlm (default),
//                    oidn or none
const query = new URLSearchParams(window.location.search);
const maxSamples = Math.max(1, Number(query.get('samples')) || 256);
const blend = Math.min(1, Math.max(0, Number(query.get('blend') ?? 0.85)));
const exposure = Number(query.get('exposure')) || 1;
const bakeEnabled = query.get('bake') === '1';
const bakeSamples = Math.max(1, Number(query.get('bakesamples')) || 64);
const bakeSize = Math.max(16, Math.round(Number(query.get('bakesize')) || 256));
const bakeDenoiser = ['jnlm', 'oidn'].includes(query.get('bakedenoiser')) ? query.get('bakedenoiser')
  : query.get('bakedenoiser') === 'none' ? 'none' : 'jnlm';
// ?bakecompare=1 (headless harness only): also render the held-out comparison
// image and publish window.thermionBakeHeldOut (see README).
const bakeCompare = query.get('bakecompare') === '1';

// Interactive policy (MuTracer RenderLoop defaults): the preview accumulates a
// few samples while it is on screen, a camera edit is followed by a short idle
// window before the full image resumes (so a brief pause between pointer moves
// does not start a full-resolution sample that the next move would discard),
// and after a restart the preview is refined at most this many times in one
// frame until it has a visible sample (hidden probe, tiled first sample); the
// cap keeps a slow adapter from busy-looping inside a frame.
const PREVIEW_SAMPLES = 4;
const IDLE_MS = 150;
const PREVIEW_REFINE_CAP = 6;

// --- Scene mirror -----------------------------------------------------------
// The cube comes from the arrays Dart publishes with the scene description
// (web/main.dart, _CubeGeometry: 24 vertices, per-face normals, atlas UVs),
// so both renderers trace/rasterize the identical mesh. The ground plane is
// vertex data identical to Thermion's GeometryUtils.plane(12, 12).
//
// Object ids for the 'id' surface output (bake experiment): unique integers
// assigned before the one commit, so a pixel's id tells cube from ground.
const AOV_ID_CUBE = 1;
const AOV_ID_GROUND = 2;

function cubeGeometry(m) {
  for (const key of ['positions', 'normals', 'uvs', 'indices']) {
    if (!Array.isArray(m[key]) || m[key].length === 0) fail(`Cube mesh is missing ${key}`);
  }
  return new Geometry({
    position: new Attribute(new Float32Array(m.positions), 3),
    normal: new Attribute(new Float32Array(m.normals), 3),
    uv: new Attribute(new Float32Array(m.uvs), 2),
    indices: new Attribute(new Uint16Array(m.indices), 1),
  });
}

function planeGeometry(width, height) {
  // XZ plane, +Y normal (matches PlaneGeometry.plane).
  const w = width / 2, h = height / 2;
  return new Geometry({
    position: new Attribute(new Float32Array([
      -w, 0, -h, w, 0, -h, w, 0, h, -w, 0, h,
    ]), 3),
    normal: new Attribute(new Float32Array([0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1, 0]), 3),
    indices: new Attribute(new Uint16Array([0, 2, 1, 0, 3, 2]), 1),
  });
}

// Inverts a rigid (rotation + translation, no scale) column-major 4x4 view
// matrix into the camera-to-world transform MuTracer's Camera.transform takes:
// view = [R | t] with t = -R * eye, so inverse = [R^T | -R^T t].
function cameraToWorld(view) {
  const out = new Array(16);
  out[0] = view[0]; out[1] = view[4]; out[2] = view[8]; out[3] = 0;
  out[4] = view[1]; out[5] = view[5]; out[6] = view[9]; out[7] = 0;
  out[8] = view[2]; out[9] = view[6]; out[10] = view[10]; out[11] = 0;
  const tx = view[12], ty = view[13], tz = view[14];
  out[12] = -(view[0] * tx + view[1] * ty + view[2] * tz);
  out[13] = -(view[4] * tx + view[5] * ty + view[6] * tz);
  out[14] = -(view[8] * tx + view[9] * ty + view[10] * tz);
  out[15] = 1;
  return out;
}

function mirrorScene(description) {
  const meshes = description.meshes.map((m) => {
    const geometry = m.geometry === 'unitCube' ? cubeGeometry(m)
      : m.geometry === 'plane12' ? planeGeometry(12, 12)
      : fail(`Unknown geometry in scene description: ${m.geometry}`);
    const material = new OpenPBRMaterial({
      baseColor: m.baseColor,
      baseMetalness: m.metallic,
      specularRoughness: m.roughness,
    });
    const mesh = new Mesh(geometry, material);
    mesh.name = m.name;
    mesh.transform = m.transform; // column-major, same layout as Matrix4.storage
    mesh.aovId = m.name === 'cube' ? AOV_ID_CUBE : AOV_ID_GROUND;
    return mesh;
  });

  const sun = new DirectionalLight({
    color: description.sun.color,
    intensity: description.sun.intensity,
  });
  // MuTracer analytic lights emit along local -Z; aim it down the sun vector.
  const d = description.sun.direction;
  sun.lookAt([d[0], d[1], d[2]]);

  const camera = new Camera({
    projection: 'perspective',
    fov: description.camera.fovDegrees,
    near: description.camera.near,
    far: description.camera.far,
  });
  // Initial camera-to-world; superseded every frame by the per-frame channel.
  camera.transform = description.camera.transform;

  return {
    scene: { meshes, lights: [sun], background: description.background },
    camera,
    aovIds: { cube: AOV_ID_CUBE, ground: AOV_ID_GROUND },
  };
}

// Fullscreen triangle shared by both passes: uv in [0,1], v flipped to image
// (top-first) space, which is also the texel space of the canvas copy.
const fullscreenVertex = /* wgsl */ `
struct VSOut { @builtin(position) pos: vec4f, @location(0) uv: vec2f };
@vertex
fn vs(@builtin(vertex_index) i: u32) -> VSOut {
  let p = vec2f(f32((i << 1u) & 2u), f32(i & 2u));
  var out: VSOut;
  out.pos = vec4f(p * 2.0 - 1.0, 0.0, 1.0);
  out.uv = vec2f(p.x, 1.0 - p.y);
  return out;
}
`;

// --- Compositing pass (raytrace mode) ---------------------------------------
// Runs inside display.present() on the shared device. `input` is MuTracer's
// tone-mapped sRGB image (premultiplied). Thermion's frame is not imported
// directly: WebGPU's importExternalTexture accepts video only, so instead the
// hidden canvas' WebGPU context (created and configured by Emscripten for the
// present-skip swapchain; getContext returns that same context) is asked for
// its current swapchain texture — the one Thermion just rendered into — and
// that texture is copied into a sampleable one on the shared queue, which
// orders the copy after Thermion's submitted frame. The pass blends the
// path-traced image over the copy in linear space and re-encodes; present()
// then draws the result to the visible canvas. Thermion itself never presents
// (its swapchain is skipPresent). The pass receives MuTracer's composed image
// as `input` (a regular texture) and must fully write `output`; the pipeline
// is built per output format and the pass's encoder is borrowed, exactly as
// MuTracer's PostProcessContext documents.
function makeCompositor(device, offscreenCanvas) {
  const thermionContext = offscreenCanvas.getContext('webgpu');
  if (!thermionContext) fail('Thermion\u2019s offscreen canvas has no WebGPU context.');

  // Snapshot of the latest Thermion frame, refreshed by captureThermion().
  let thermionCopy = null;
  const stats = { captures: 0, skippedFrames: 0 };

  // Filament does not necessarily render every animation frame: its beginFrame
  // rejects a frame while the previous frame's GPU work is still pending
  // (routinely every other frame on a software adapter). Blink nevertheless
  // hands a fresh, blank texture to the first getCurrentTexture() caller of
  // EVERY frame, so a sidecar that blindly snapshots "the current texture"
  // copies blank frames on the skipped ones (a flickering composite in
  // raytrace mode, a black canvas in viewport mode). Within one frame
  // getCurrentTexture() returns the same texture to every caller, so the
  // sidecar watches the texture Thermion itself acquires — Thermion's
  // Emscripten surface code calls this very context method — and snapshots
  // only when the current texture is that one, i.e. Thermion rendered this
  // frame. On a skipped frame the previous snapshot stays the latest frame.
  let thermionTexture = null;
  const acquireCurrentTexture = thermionContext.getCurrentTexture.bind(thermionContext);
  thermionContext.getCurrentTexture = () => (thermionTexture = acquireCurrentTexture());

  // Call once per animation frame, after Thermion rendered into the hidden
  // canvas and before present(). Returns whether a new frame was captured.
  const captureThermion = () => {
    const source = acquireCurrentTexture();
    if (source !== thermionTexture) {
      stats.skippedFrames++;
      return false;
    }
    stats.captures++;
    if (!thermionCopy || thermionCopy.width !== source.width ||
        thermionCopy.height !== source.height ||
        thermionCopy.format !== source.format) {
      thermionCopy?.destroy();
      thermionCopy = device.createTexture({
        label: 'thermion-sidecar-frame',
        size: [source.width, source.height],
        format: source.format,
        usage: GPUTextureUsage.TEXTURE_BINDING | GPUTextureUsage.COPY_DST,
      });
    }
    const encoder = device.createCommandEncoder({ label: 'thermion-sidecar-capture' });
    encoder.copyTextureToTexture({ texture: source }, { texture: thermionCopy },
      [source.width, source.height]);
    device.queue.submit([encoder.finish()]);
    return true;
  };

  // scaleX/scaleY map post-process UVs onto the centered requested rectangle
  // when MuTracer's internal target is larger than the requested size.
  const paramsBuffer = device.createBuffer({
    size: 16,
    usage: GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST,
  });
  device.queue.writeBuffer(paramsBuffer, 0, new Float32Array([blend, exposure, 1, 1]));
  const sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });

  const module = device.createShaderModule({
    label: 'thermion-sidecar-composite',
    code: /* wgsl */ `
@group(0) @binding(0) var thermionTexture: texture_2d<f32>;
@group(0) @binding(1) var tracedSampler: sampler;
@group(0) @binding(2) var tracedTexture: texture_2d<f32>;
struct Params { blend: f32, exposure: f32, scaleX: f32, scaleY: f32 };
@group(0) @binding(3) var<uniform> params: Params;

${fullscreenVertex}
fn toLinear(c: vec3f) -> vec3f {
  return select(pow((c + 0.055) / 1.055, vec3f(2.4)), c / 12.92, c <= vec3f(0.04045));
}
fn toSrgb(c: vec3f) -> vec3f {
  let l = max(c, vec3f(0.0));
  return select(1.055 * pow(l, vec3f(1.0 / 2.4)) - 0.055, l * 12.92, l <= vec3f(0.0031308));
}

@fragment
fn fs(in: VSOut) -> @location(0) vec4f {
  // Centered crop of a (possibly larger) fixed render's internal image onto
  // its requested rectangle (scale 1 for the preview), matching Render's
  // fixed-size framing. Thermion's snapshot is the full frame: 1:1.
  let uv = (in.uv - 0.5) * vec2f(params.scaleX, params.scaleY) + 0.5;
  let base = textureSampleLevel(thermionTexture, tracedSampler, in.uv, 0.0);
  let traced = textureSampleLevel(tracedTexture, tracedSampler, uv, 0.0);
  // Both inputs are premultiplied sRGB. Un-premultiply, decode, blend, re-encode.
  let baseRgb = toLinear(base.rgb / max(base.a, 1e-4));
  let tracedRgb = toLinear(traced.rgb / max(traced.a, 1e-4)) * params.exposure;
  let rgb = mix(baseRgb, tracedRgb, params.blend);
  let a = mix(base.a, traced.a, params.blend);
  return vec4f(toSrgb(rgb) * a, a);
}
`,
  });

  const pipelines = new Map();
  const pipelineFor = (format) => {
    let pipeline = pipelines.get(format);
    if (!pipeline) {
      pipeline = device.createRenderPipeline({
        label: 'thermion-sidecar-composite',
        layout: 'auto',
        vertex: { module, entryPoint: 'vs' },
        fragment: { module, entryPoint: 'fs', targets: [{ format }] },
        primitive: { topology: 'triangle-list' },
      });
      pipelines.set(format, pipeline);
    }
    return pipeline;
  };

  // The post-process image (`input`, and `output`) is at the render's internal
  // size. A fixed-size render may round that up and widen the view; its
  // width/height is then the requested centered rectangle, so UVs are scaled
  // into it to keep the framing. A scale-based preview render covers exactly
  // the canvas view at a smaller size: scale 1 (the image is simply upscaled
  // by present()). The Thermion snapshot is the full frame in both cases and
  // is sampled 1:1, so both images line up for either render.
  let lastScaleX = 1, lastScaleY = 1;
  const postProcess = ({ device: passDevice, encoder, input, output, render }) => {
    const scaleX = render.width / input.width, scaleY = render.height / input.height;
    if (scaleX !== lastScaleX || scaleY !== lastScaleY) {
      lastScaleX = scaleX; lastScaleY = scaleY;
      device.queue.writeBuffer(paramsBuffer, 0,
        new Float32Array([blend, exposure, scaleX, scaleY]));
    }
    // The pass must fully write `output`; before the first capture that is
    // a transparent clear.
    const captured = thermionCopy;
    const pass = encoder.beginRenderPass({
      colorAttachments: [{
        view: output.createView(),
        loadOp: 'clear',
        storeOp: 'store',
        clearValue: { r: 0, g: 0, b: 0, a: 0 },
      }],
    });
    if (captured) {
      const pipeline = pipelineFor(output.format);
      const bindGroup = passDevice.createBindGroup({
        layout: pipeline.getBindGroupLayout(0),
        entries: [
          { binding: 0, resource: captured.createView() },
          { binding: 1, resource: sampler },
          { binding: 2, resource: input.createView() },
          { binding: 3, resource: { buffer: paramsBuffer } },
        ],
      });
      pass.setPipeline(pipeline);
      pass.setBindGroup(0, bindGroup);
      pass.draw(3);
    }
    pass.end();
  };

  return {
    captureThermion,
    postProcess,
    get captured() { return thermionCopy; },
    get info() {
      return thermionCopy && { format: thermionCopy.format, width: thermionCopy.width, height: thermionCopy.height };
    },
    get stats() { return { ...stats }; },
  };
}

// --- Viewport pass-through (viewport mode) ----------------------------------
// Presents Thermion's offscreen snapshot UNCHANGED on the visible canvas: no
// path tracing, no blend, no re-encoding — a fullscreen draw that samples the
// copy and writes it to the visible canvas' current swapchain texture on the
// shared device. The visible canvas' WebGPU context is the one MuTracer
// configured for its own presentation (same device); this pass only borrows
// its current texture, exactly as MuTracer's display does, so both modes end
// up in the same place without a second swapchain for Thermion.
function makeViewportPresenter(device, presentCanvas) {
  const context = presentCanvas.getContext('webgpu');
  if (!context) fail('The visible canvas has no WebGPU context.');

  const module = device.createShaderModule({
    label: 'thermion-sidecar-viewport',
    code: /* wgsl */ `
@group(0) @binding(0) var thermionTexture: texture_2d<f32>;
@group(0) @binding(1) var thermionSampler: sampler;

${fullscreenVertex}
@fragment
fn fs(in: VSOut) -> @location(0) vec4f {
  // Pass-through of the Filament raster frame: same texel, same alpha.
  return textureSampleLevel(thermionTexture, thermionSampler, in.uv, 0.0);
}
`,
  });
  const sampler = device.createSampler({ magFilter: 'linear', minFilter: 'linear' });
  const pipelines = new Map();
  let cached = { source: null, format: null, bindGroup: null };
  let lastTarget = null;

  // `source` is the latest captureThermion() copy; call once per frame.
  const presentViewport = (source) => {
    const target = context.getCurrentTexture();
    lastTarget = { format: target.format, width: target.width, height: target.height };
    let pipeline = pipelines.get(target.format);
    if (!pipeline) {
      pipeline = device.createRenderPipeline({
        label: 'thermion-sidecar-viewport',
        layout: 'auto',
        vertex: { module, entryPoint: 'vs' },
        fragment: { module, entryPoint: 'fs', targets: [{ format: target.format }] },
        primitive: { topology: 'triangle-list' },
      });
      pipelines.set(target.format, pipeline);
    }
    if (cached.source !== source || cached.format !== target.format) {
      cached = {
        source,
        format: target.format,
        bindGroup: device.createBindGroup({
          layout: pipeline.getBindGroupLayout(0),
          entries: [
            { binding: 0, resource: source.createView() },
            { binding: 1, resource: sampler },
          ],
        }),
      };
    }
    const encoder = device.createCommandEncoder({ label: 'thermion-sidecar-viewport' });
    const pass = encoder.beginRenderPass({
      colorAttachments: [{
        view: target.createView(),
        loadOp: 'clear',
        storeOp: 'store',
        clearValue: { r: 0, g: 0, b: 0, a: 0 },
      }],
    });
    pass.setPipeline(pipeline);
    pass.setBindGroup(0, cached.bindGroup);
    pass.draw(3);
    pass.end();
    device.queue.submit([encoder.finish()]);
  };

  return { presentViewport, get info() { return lastTarget; } };
}

// --- Frame readback (screenshot capture) ------------------------------------
// Serves window.thermionSidecarCapture(): the visible canvas' current
// swapchain texture — the exact image present() / presentViewport() drew this
// frame — is copied into a MAP_READ buffer on the shared queue (ordered after
// the present draw) and mapped. Must be called in the same frame as the
// present, after it: the texture only exists for that frame, and calling
// getCurrentTexture() on a frame that presents nothing would hand back (and
// clear the canvas to) a blank texture.
function makeFrameReader(device, presentCanvas) {
  const context = presentCanvas.getContext('webgpu');
  if (!context) fail('The visible canvas has no WebGPU context.');

  // MuTracer configures this context for RENDER_ATTACHMENT only, and a canvas
  // texture is only copyable when its configuration asks for COPY_SRC. Keep
  // MuTracer's format (the preferred canvas format: bgra8unorm on most
  // platforms) and alpha mode, add the usage. MuTracer only reconfigures on an
  // HDR toggle, which this spike never enables, so once is enough.
  const configured = context.getConfiguration?.();
  context.configure({
    device,
    format: configured?.format ?? navigator.gpu.getPreferredCanvasFormat(),
    alphaMode: configured?.alphaMode ?? 'premultiplied',
    ...(configured?.colorSpace ? { colorSpace: configured.colorSpace } : {}),
    ...(configured?.toneMapping ? { toneMapping: configured.toneMapping } : {}),
    usage: GPUTextureUsage.RENDER_ATTACHMENT | GPUTextureUsage.COPY_SRC,
  });

  const stats = { requested: 0, readbacks: 0, failures: 0 };
  let last = null; // { format, width, height, bytes } of the last readback
  let lost = null; // device-lost message, if the device was lost
  const pending = []; // { resolve, reject } waiters, served by the next present

  device.lost.then((info) => {
    lost = info?.message || 'GPUDevice lost';
    for (const waiter of pending.splice(0)) {
      waiter.reject(new Error(`MuTracer sidecar capture: GPUDevice lost (${lost}).`));
    }
  });

  // window.thermionSidecarCapture: RGBA8 of the next presented frame.
  const request = () => new Promise((resolve, reject) => {
    if (lost) {
      reject(new Error(`MuTracer sidecar capture: GPUDevice lost (${lost}).`));
      return;
    }
    stats.requested++;
    pending.push({ resolve, reject });
  });

  // Call once per frame, right after a present that actually drew. Returns
  // whether a readback was issued; the waiters resolve once the buffer is
  // mapped (a few frames later on a software adapter).
  const readPresented = () => {
    if (!pending.length) return false;
    const texture = context.getCurrentTexture();
    if (!(texture.usage & GPUTextureUsage.COPY_SRC)) {
      stats.failures++;
      const error = new Error(
        `MuTracer sidecar capture: the canvas texture (${texture.format}) is not copyable.`);
      for (const waiter of pending.splice(0)) waiter.reject(error);
      return false;
    }
    const { width, height } = texture;
    const bgra = texture.format.startsWith('bgra');
    // copyTextureToBuffer needs rows aligned to 256 bytes; the padding is
    // stripped below.
    const bytesPerRow = Math.ceil((width * 4) / 256) * 256;
    const buffer = device.createBuffer({
      label: 'thermion-sidecar-screenshot',
      size: bytesPerRow * height,
      usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ,
    });
    const encoder = device.createCommandEncoder({ label: 'thermion-sidecar-screenshot' });
    encoder.copyTextureToBuffer(
      { texture }, { buffer, bytesPerRow, rowsPerImage: height }, [width, height, 1]);
    device.queue.submit([encoder.finish()]);
    const waiters = pending.splice(0);
    buffer.mapAsync(GPUMapMode.READ).then(() => {
      const mapped = new Uint8Array(buffer.getMappedRange());
      const pixels = new Uint8Array(width * height * 4);
      for (let y = 0; y < height; y++) {
        const from = y * bytesPerRow, to = y * width * 4;
        if (bgra) {
          // BGRA canvas format: swap R and B on the way out.
          for (let x = 0; x < width; x++) {
            const i = from + x * 4, o = to + x * 4;
            pixels[o] = mapped[i + 2];
            pixels[o + 1] = mapped[i + 1];
            pixels[o + 2] = mapped[i];
            pixels[o + 3] = mapped[i + 3];
          }
        } else {
          pixels.set(mapped.subarray(from, from + width * 4), to);
        }
      }
      buffer.unmap();
      buffer.destroy();
      stats.readbacks++;
      last = { format: texture.format, width, height, bytes: pixels.length };
      for (const waiter of waiters) waiter.resolve(pixels.slice());
    }, (error) => {
      buffer.destroy();
      stats.failures++;
      const failure = new Error(`MuTracer sidecar capture: readback failed (${error?.message ?? error}).`);
      for (const waiter of waiters) waiter.reject(failure);
    });
    return true;
  };

  return { request, readPresented, stats, get last() { return last; } };
}

// --- Boot -------------------------------------------------------------------

// Defined before start() so a caller never meets an undefined global: until
// the sidecar is up (or if it never comes up — no WebGPU, engine failure) a
// capture request rejects with a clear error instead of throwing TypeError.
let captureFrame = () => Promise.reject(new Error(
  'MuTracer sidecar capture is unavailable: the sidecar is not running (WebGPU required).'));
window.thermionSidecarCapture = () => captureFrame();

// Bake experiment (?bake=1): window.thermionBakeResult() resolves with the
// result object (README "Bake experiment") once the sidecar started the bake,
// so a caller may ask before the engine is up; without ?bake it rejects once
// the sidecar is up, like an unavailable capture.
let bakePromise = null;
let bakeStarted;
const bakeStartedPromise = new Promise((resolve) => { bakeStarted = resolve; });
window.thermionBakeResult = () => bakeStartedPromise.then(() => bakePromise
  ?? Promise.reject(new Error('No bake requested: add ?bake=1 to the URL.')));
// Set once the bake finished: { width, height, rgba: Uint8Array (sRGB-encoded
// atlas), linear: Float32Array (raw HDR mean), mips: [{ width, height, rgba }] }.
window.thermionBakeAtlas = null;
// The same bake as six one-face textures in face order (+Z, -Z, +Y, -Y, +X,
// -X): [{ width, height, rgba, mips: [{ width, height, rgba }] }], each mip
// chain built from that face's own pixels only. This is what Thermion uploads.
window.thermionBakeFaces = null;
// Harness probe for the rendered seam check (README, 2b): with ?bake=1 it
// resolves with { width, height, face: Int8Array } for the CURRENT camera at
// the canvas size (face index per pixel from MuTracer's id output, -1 = not
// the cube); the frame loop is frozen like during the bake. Without ?bake it
// rejects once the sidecar is up.
window.thermionBakeFaceMap = () => bakeStartedPromise.then(() => Promise.reject(new Error(
  'No bake requested: add ?bake=1 to the URL.')));

async function start() {
  const bridge = JSON.parse(window.thermionSidecarScene);
  const module = window.thermion_dart;
  const device = module?.thermionWebGPUDevice;
  if (!device) {
    fail('No Module["thermionWebGPUDevice"]: build the engine with ' +
      'THERMION_ENABLE_WEBGPU=ON and use Backend.WEBGPU (see README).');
  }
  const offscreenCanvas = document.querySelector(bridge.offscreenCanvasSelector);
  const presentCanvas = document.querySelector(bridge.presentCanvasSelector);
  if (!offscreenCanvas || !presentCanvas) fail('Sidecar canvases are missing.');
  // WebGPU validation errors are silent unless someone listens; surface them
  // in the console so a bad pass never looks like a black canvas.
  device.addEventListener('uncapturederror', (event) => {
    console.error(`[mutracer_sidecar] WebGPU: ${event.error?.message ?? event.error}`);
  });

  const { scene, camera, aovIds } = mirrorScene(bridge.scene);

  // Caller-owned device: MuTracer renders on Thermion's GPUDevice.
  const engine = new Engine({
    device,
    backend: 'webgpu',
    canvas: presentCanvas,
  });
  engine.scene = scene;
  engine.camera = camera;
  // BLAS preparation may use MuTracer's worker pool (the build script emits
  // the worker chunk next to the bundle); the scene is tiny either way.
  engine.on('error', (error) => fail(`MuTracer: ${error.message}`));

  setStatus('MuTracer: initializing on Thermion\u2019s GPUDevice\u2026');
  const info = await engine.init();
  if (info.backend !== 'webgpu') fail('MuTracer fell back to WebGL; expected WebGPU.');

  // Commit the static geometry exactly once. Nothing in `scene` changes after
  // this, so later update() calls only ever report the camera (which never
  // touches the BLAS) — the frame loop asserts exactly that.
  const committed = engine.update();
  if (!committed) fail('Scene mirror produced no changes to commit.');
  await engine.prepare(scene); // static BLAS, built once
  setStatus('MuTracer: BLAS built; compiling shaders\u2026');

  // Full image: fixed size, up to maxSamples, 4 bounces.
  const render = new Render(engine, {
    width: bridge.width,
    height: bridge.height,
    maxSamples,
    bounces: 4,
  });
  // Interactive preview, with MuTracer's RenderLoop preview defaults: a
  // canvas-relative Render at half resolution whose scale adapts to the frame
  // time (down to 1/8), 2 bounces, no bevel, one wavelength and two light
  // candidates, so a sample fits a frame even on a slow adapter. Shown while
  // the camera moves and until the full image has a sample for that view.
  const preview = new Render(engine, {
    resolutionScale: 0.5,
    maxSamples: PREVIEW_SAMPLES,
    timeBudgetMs: 80,
    adaptiveResolution: { targetFrameMs: 80, minScale: 0.125 },
    bounces: 2,
    bevel: false,
    dispersionWavelengths: 1,
    directLightCandidates: 2,
  });
  // display.present(render) falls back to the preview while `render` has no
  // presentable image for the current camera (after every restart).
  render.fallback = preview;
  engine.display.toneMapping = 'aces';
  engine.display.toneMappingExposure = 1;
  const compositor = makeCompositor(device, offscreenCanvas);
  engine.display.addPostProcess(compositor.postProcess);
  const viewportPresenter = makeViewportPresenter(device, presentCanvas);
  const { presentViewport } = viewportPresenter;
  // Screenshot readback of the presented frame (window.thermionSidecarCapture).
  const frameReader = makeFrameReader(device, presentCanvas);
  captureFrame = frameReader.request;

  // Per-frame channel state.
  const stats = {
    mode: 'raytrace',
    cameraRevision: -1, // last revision applied to the MuTracer camera
    restarts: 0, // accumulation resets (camera or mode changes; both renders)
    refineCalls: 0, // full-image refine() calls
    previewRefines: 0, // preview refine() calls
    previewFrames: 0, // raytrace frames that presented the preview
    finalFrames: 0, // raytrace frames that presented the full image
    changing: false, // camera moving (or inside the idle window after a move)
    viewportFrames: 0,
    raytraceFrames: 0,
    unexpectedCommits: 0, // update() reported changes without a camera edit
  };
  const currentMode = () =>
    window.thermionSidecarMode === 'viewport' ? 'viewport' : 'raytrace';
  let mode = currentMode();
  stats.mode = mode;
  let lastCameraChange = -Infinity; // performance.now() of the last camera edit
  // Exposed for headless checks (README, Verification); read-only.
  const debug = {
    snapshot: () => ({
      ...stats,
      captures: compositor.stats.captures,
      skippedFrames: compositor.stats.skippedFrames,
      samples: render.samples,
      converged: render.converged,
      maxSamples,
      preview: {
        samples: preview.samples,
        maxSamples: preview.maxSamples,
        resolutionScale: preview.resolutionScale,
        width: preview.width,
        height: preview.height,
      },
      cameraPosition: Array.from(camera.position),
      capture: compositor.info,
      // Screenshot readbacks (window.thermionSidecarCapture).
      screenshotRequests: frameReader.stats.requested,
      screenshotReadbacks: frameReader.stats.readbacks,
      screenshotFailures: frameReader.stats.failures,
      screenshot: frameReader.last,
    }),
  };
  window.thermionSidecarDebug = debug;

  // Bake experiment: while an offline converge runs, engine inputs must not
  // change (converge rejects on that), so the frame loop only passes
  // Thermion's raster frame through (see `baking` below).
  let baking = false;

  const frame = () => {
    const now = performance.now();
    // 0. Bake in progress: no camera sync, no update(), no refine; only the
    //    viewport pass-through keeps running.
    if (baking) {
      compositor.captureThermion();
      if (compositor.captured) presentViewport(compositor.captured);
      if (compositor.captured) frameReader.readPresented();
      stats.viewportFrames++;
      requestAnimationFrame(frame);
      return;
    }
    // 1. Per-frame camera sync. A new revision means the orbit camera moved:
    // apply it to the MuTracer camera and restart accumulation.
    const channel = window.thermionSidecarCamera;
    let cameraChanged = false;
    if (channel && channel.revision !== stats.cameraRevision) {
      stats.cameraRevision = channel.revision;
      camera.transform = cameraToWorld(channel.viewMatrix);
      cameraChanged = true;
      lastCameraChange = now;
    }

    // 2. Mode: Dart writes window.thermionSidecarMode on every toggle.
    mode = currentMode();
    const modeChanged = mode !== stats.mode;
    stats.mode = mode;

    // 3. Change check. A camera edit is expected to report a change; it
    //    never re-commits the scene, so anything else is a BLAS-once violation.
    if (engine.update() && !cameraChanged) stats.unexpectedCommits++;

    // 4. Reset the accumulation when the camera or the mode changed, so the
    //    path-traced image never mixes samples from different views. Both
    //    renders restart; neither is presentable for the new view until it has
    //    traced a sample for it (display.present() checks exactly that).
    if (cameraChanged || modeChanged) {
      render.restart();
      preview.restart();
      stats.restarts++;
    }

    // 5. Snapshot Thermion's freshly rendered swapchain texture (same frame,
    //    same queue); on a frame Filament skipped this keeps the previous
    //    snapshot, which is then the latest frame either mode can show.
    compositor.captureThermion();

    if (mode === 'viewport') {
      // Pass-through of the Filament raster frame: no refine(), no blend.
      const shown = !!compositor.captured;
      if (shown) presentViewport(compositor.captured);
      if (shown) frameReader.readPresented();
      stats.viewportFrames++;
      stats.changing = false;
      setStatus(`Viewport: Thermion\u2019s raster frame passed through unchanged (path tracing paused).`);
    } else {
      // MuTracer's interactive policy: changing ? preview : final.
      const changing = cameraChanged || now - lastCameraChange < IDLE_MS;
      stats.changing = changing;
      if (changing) {
        // Camera moving: the preview must show THIS view this frame. The
        // restart dropped it to 0 samples; the first refine() after a reset
        // may be a hidden timing probe and a slow sample is split into tiles,
        // so keep refining (capped) until a sample is complete. Inside the
        // idle window after a move (no new revision) let it converge a little.
        const wanted = cameraChanged ? 1 : preview.maxSamples;
        const cap = cameraChanged ? PREVIEW_REFINE_CAP : 1;
        for (let i = 0; i < cap && preview.samples < wanted; i++) {
          preview.refine();
          stats.previewRefines++;
        }
      } else {
        // Camera stable: the full image converges. The preview stays on
        // screen (fallback) only until the full image has its first sample.
        if (!render.converged) {
          render.refine();
          stats.refineCalls++;
        }
        if (render.samples === 0 && !preview.converged) {
          preview.refine();
          stats.previewRefines++;
        }
      }
      // Present EVERY raytrace frame: the full image, or the preview while the
      // full image has no complete sample for the current camera. If neither
      // has one (nothing visible was produced this frame) present() draws
      // nothing and the canvas keeps showing the previous image; it never
      // blanks and never freezes on a stale view while the preview has one.
      const presented = engine.display.present(render);
      if (presented === preview) stats.previewFrames++;
      else if (presented === render) stats.finalFrames++;
      // Screenshot readback of THIS frame (same texture present() drew into);
      // a pending request waits for a frame that actually presented.
      if (presented) frameReader.readPresented();
      stats.raytraceFrames++;
      setStatus(render.converged
        ? `MuTracer sidecar: ${render.samples} samples on Thermion's GPUDevice (shared, BLAS built once${stats.unexpectedCommits ? ' — WARNING: scene re-committed' : ''}). Blend ${blend}.`
        : changing
          ? `MuTracer sidecar: camera moving, preview ${preview.samples} spp at ${preview.width}x${preview.height} (full image resumes when the camera stops)\u2026`
          : `MuTracer sidecar: ${render.samples}/${maxSamples} samples\u2026`);
    }
    requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);

  if (bakeEnabled) {
    // Step 2 of the bake experiment, after the scene is committed (above).
    const cube = bridge.scene.meshes.find((m) => m.name === 'cube');
    const log = (line) => console.log(`[mutracer_bake] ${line}`);
    baking = true;
    bakePromise = runBake({
      engine,
      cube: { ...cube, aovId: aovIds.cube },
      size: bakeSize,
      samples: bakeSamples,
      denoiser: bakeDenoiser,
      setStatus,
      log,
      compareSize: bakeCompare
        ? { width: Math.round(bridge.width / 2), height: Math.round(bridge.height / 2) }
        : null,
    }).then((result) => {
      window.thermionBakeAtlas = result.atlas;
      window.thermionBakeFaces = result.faces;
      // Step 3b: the camera and path-traced image the Thermion frame of the
      // textured cube is compared with (Dart moves the camera; the harness
      // reads the image).
      window.thermionBakeHeldOut = { camera: result.heldOutCamera, image: result.heldOutImage };
      const summary = {
        width: result.width, height: result.height, size: result.size, samples: result.samples,
        denoiser: result.denoiser, mipLevels: result.atlas.mips.length,
        views: result.views.length, msTotal: result.msTotal, msPerView: result.msPerView,
        coveragePerFace: result.coveragePerFace, fillPasses: result.fillPasses,
        texelsStillEmpty: result.texelsStillEmpty, badTrianglePixels: result.badTrianglePixels,
        png: result.png, // Uint8Array PNG of the atlas (never downloaded automatically)
        heldOut: result.heldOut, baked: result.baked, bakedViewIndex: result.bakedViewIndex,
        bakedPerView: result.bakedPerView,
        refSamples: result.refSamples, axisVsCorner: result.axisVsCorner,
        heldOutConverged: result.heldOutConverged, bakedConverged: result.bakedConverged,
        heldOutLinear: result.heldOutLinear,
        seamCheck: result.seamCheck,
        pngBytes: result.png.length,
      };
      const { png, ...numbers } = summary;
      log(`RESULT ${JSON.stringify({ ...numbers, pngBytes: png.length })}`);
      console.log('[bake] ' + JSON.stringify(numbers)); // marker for the headless harness
      // The PNG stays in the result of window.thermionBakeResult(); nothing is
      // downloaded automatically.
      setStatus(`Bake done: ${result.views.length} views at ${result.size} px, ${result.samples} spp, ` +
        `${result.msTotal} ms. Self-check A (held-out view): mean |diff| ${result.heldOut.meanAbsDiff}, ` +
        `${result.heldOut.pctOver16}% over 16.`);
      return summary;
    }, (error) => {
      // Reported on the page and to thermionBakeResult() callers; the
      // interactive render simply resumes.
      const message = `Bake failed: ${String(error?.message ?? error)}`;
      setStatus(message);
      console.error(`[mutracer_bake] ${message}`);
      throw new Error(message);
    }).finally(() => {
      baking = false;
    });
    bakePromise.catch(() => {}); // already reported above
    // 2b probe: id output of the current camera (see the comment at the top).
    const cubeDesc = { ...bridge.scene.meshes.find((m) => m.name === 'cube'), aovId: aovIds.cube };
    window.thermionBakeFaceMap = async (samples = 1, withReference = false) => {
      baking = true; // no camera sync / refine / update while this converges
      try {
        return await faceMap({ engine, cube: cubeDesc, camera, width: bridge.width, height: bridge.height, samples,
          denoiser: withReference ? bakeDenoiser : null });
      } finally {
        baking = false;
      }
    };
    bakeStarted();
  } else {
    bakeStarted();
  }
}

const startFailed = (error) => {
  bakePromise = Promise.reject(error);
  bakePromise.catch(() => {});
  bakeStarted();
  fail(String(error?.message ?? error));
};
if (window.thermionSidecarScene) {
  start().catch(startFailed);
} else {
  window.addEventListener('thermion-sidecar-ready',
    () => start().catch(startFailed),
    { once: true });
}
