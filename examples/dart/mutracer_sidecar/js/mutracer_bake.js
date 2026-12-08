// Cube bake experiment (step 2 of the bake spike; see README "Bake experiment").
//
// Path-traces the cube from 14 directions around it (6 local axes + 8 local
// corners) with an offscreen, fixed-size MuTracer Render that also outputs
// the 'id' (object / instance / material / triangle) and 'position' (world
// xyz + coverage) buffers. Every cube pixel is mapped to a texel of a
// 384x256 atlas (3x2 tiles of 128 px, one per cube face) by interpolating the
// cube's atlas UVs with the pixel's barycentric weights on its triangle; the
// linear HDR color is summed per texel and averaged over all views. Empty
// texels are filled from covered neighbours, the atlas is tone-mapped
// (x / (1 + x)) to RGBA8 and encoded as a PNG.
//
// SELF-CHECK A compares, for cube pixels of a 15th held-out view (and for the
// baked views as a baseline), the tone-mapped atlas texel with the
// tone-mapped beauty pixel: mean absolute RGB difference (0-255) and the
// percentage of pixels whose mean absolute difference exceeds 16.
//
// Nothing here touches the default (no ?bake) code path. All exports are
// pure JS except runBake(), which only uses the engine it is given.
import { Render, Camera } from '@meimu/mutracer';

export const ATLAS_WIDTH = 384;
export const ATLAS_HEIGHT = 256;
export const TILE = 128;
const VIEW_SIZE = 128;
const REF_SAMPLES_FACTOR = 4; // self-check A reference renders: samples * this
const VIEW_DISTANCE = 6;
const VIEW_FOV = 40;
const BACKGROUND_ID = 0xFFFFFFFF;

const normalize = (v) => {
  const l = Math.hypot(v[0], v[1], v[2]) || 1;
  return [v[0] / l, v[1] / l, v[2] / l];
};

/** The 14 bake directions in the cube's local space: 6 axes, then 8 corners. */
export function bakeDirections() {
  const dirs = [];
  for (const axis of [[1, 0, 0], [0, 1, 0], [0, 0, 1]]) {
    for (const s of [1, -1]) dirs.push([axis[0] * s, axis[1] * s, axis[2] * s]);
  }
  for (const x of [1, -1]) for (const y of [1, -1]) for (const z of [1, -1]) {
    dirs.push(normalize([x, y, z]));
  }
  return dirs;
}

export const HELD_OUT_DIRECTION = normalize([1, 0.35, 0.6]);

// Column-major 4x4 (Matrix4.storage layout), as published by Dart.
function transformPoint(m, v) {
  return [
    m[0] * v[0] + m[4] * v[1] + m[8] * v[2] + m[12],
    m[1] * v[0] + m[5] * v[1] + m[9] * v[2] + m[13],
    m[2] * v[0] + m[6] * v[1] + m[10] * v[2] + m[14],
  ];
}

function transformDirection(m, v) {
  return normalize([
    m[0] * v[0] + m[4] * v[1] + m[8] * v[2],
    m[1] * v[0] + m[5] * v[1] + m[9] * v[2],
    m[2] * v[0] + m[6] * v[1] + m[10] * v[2],
  ]);
}

/** Camera at centre + worldDirection * VIEW_DISTANCE, looking at the centre. */
export function makeViewCamera(centre, worldDirection) {
  const camera = new Camera({ projection: 'perspective', fov: VIEW_FOV, near: 0.1, far: 100 });
  camera.position = [
    centre[0] + worldDirection[0] * VIEW_DISTANCE,
    centre[1] + worldDirection[1] * VIEW_DISTANCE,
    centre[2] + worldDirection[2] * VIEW_DISTANCE,
  ];
  // The default up vector [0, 1, 0] is parallel to the view direction of the
  // two vertical views; use the cube's local Z axis there instead.
  const up = Math.abs(worldDirection[1]) > 0.99 ? [0, 0, 1] : [0, 1, 0];
  camera.lookAt(centre, up);
  return camera;
}

/**
 * The cube's geometry in world space: world-space corners and atlas UVs of
 * each of its triangles, derived from the arrays Dart publishes.
 */
export function cubeTriangles(cube) {
  const { positions, uvs, indices, transform } = cube;
  const triangles = [];
  for (let t = 0; t < indices.length / 3; t++) {
    const i = [indices[3 * t], indices[3 * t + 1], indices[3 * t + 2]];
    triangles.push({
      p: i.map((k) => transformPoint(transform, positions.slice(3 * k, 3 * k + 3))),
      uv: i.map((k) => uvs.slice(2 * k, 2 * k + 2)),
    });
  }
  return triangles;
}

/**
 * Maps one pixel of a bake view to its atlas texel, or returns null when the
 * pixel is not on the cube. `id` is the Uint32 RGBA id buffer, `position` the
 * Float32 RGBA world-position buffer, both top row first.
 */
export function pixelToTexel(pixel, width, id, position, cubeAovId, triangles, out) {
  const o = pixel * 4;
  if (id[o] === BACKGROUND_ID || id[o] !== cubeAovId) return null;
  const t = id[o + 3]; // channel 3: source triangle index
  if (t >= triangles.length) { out.triangle = t; out.texel = -1; return out; } // wrong channel order?
  const tri = triangles[t];
  // Barycentric weights of the world position on the triangle (2x2 solve).
  const [P0, P1, P2] = tri.p;
  const e1 = [P1[0] - P0[0], P1[1] - P0[1], P1[2] - P0[2]];
  const e2 = [P2[0] - P0[0], P2[1] - P0[1], P2[2] - P0[2]];
  const w = [position[o] - P0[0], position[o + 1] - P0[1], position[o + 2] - P0[2]];
  const d00 = e1[0] * e1[0] + e1[1] * e1[1] + e1[2] * e1[2];
  const d01 = e1[0] * e2[0] + e1[1] * e2[1] + e1[2] * e2[2];
  const d11 = e2[0] * e2[0] + e2[1] * e2[1] + e2[2] * e2[2];
  const d20 = w[0] * e1[0] + w[1] * e1[1] + w[2] * e1[2];
  const d21 = w[0] * e2[0] + w[1] * e2[1] + w[2] * e2[2];
  const denom = d00 * d11 - d01 * d01;
  if (!(Math.abs(denom) > 1e-12 * Math.max(d00 * d11, 1e-12))) return null; // degenerate
  const w1 = (d11 * d20 - d01 * d21) / denom;
  const w2 = (d00 * d21 - d01 * d20) / denom;
  const w0 = 1 - w1 - w2;
  const [u0, u1, u2] = [tri.uv[0][0], tri.uv[1][0], tri.uv[2][0]];
  const [v0, v1, v2] = [tri.uv[0][1], tri.uv[1][1], tri.uv[2][1]];
  const u = w0 * u0 + w1 * u1 + w2 * u2;
  const v = w0 * v0 + w1 * v1 + w2 * v2;
  const tx = Math.min(ATLAS_WIDTH - 1, Math.max(0, Math.floor(u * ATLAS_WIDTH)));
  const ty = Math.min(ATLAS_HEIGHT - 1, Math.max(0, Math.floor(v * ATLAS_HEIGHT)));
  out.triangle = t;
  out.texel = ty * ATLAS_WIDTH + tx;
  return out;
}

export const toneMap = (x) => x / (1 + x); // linear HDR -> [0, 1)

function toByte(x) {
  return Math.max(0, Math.min(255, Math.round(toneMap(x) * 255)));
}

/** Fills empty texels of each tile from covered 4-neighbours until none is empty. */
function fillEmpty(sum, count) {
  const level = new Int32Array(sum.length / 3).fill(-1);
  for (let i = 0; i < level.length; i++) if (count[i] > 0) level[i] = 0;
  const value = (i) => [sum[3 * i] / count[i], sum[3 * i + 1] / count[i], sum[3 * i + 2] / count[i]];
  const tileOf = (i) => [Math.floor((i % ATLAS_WIDTH) / TILE), Math.floor(Math.floor(i / ATLAS_WIDTH) / TILE)];
  let pass = 0;
  for (;;) {
    const next = [];
    for (let i = 0; i < level.length; i++) {
      if (level[i] >= 0) continue;
      const x = i % ATLAS_WIDTH, y = Math.floor(i / ATLAS_WIDTH);
      const [tc, tr] = tileOf(i);
      const acc = [0, 0, 0];
      let n = 0;
      for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= ATLAS_WIDTH || ny >= ATLAS_HEIGHT) continue;
        const [nc, nr] = tileOf(ny * ATLAS_WIDTH + nx);
        if (nc !== tc || nr !== tr) continue; // never bleed across tiles
        const j = ny * ATLAS_WIDTH + nx;
        if (level[j] !== pass) continue; // only texels covered/filled so far
        const v = value(j);
        acc[0] += v[0]; acc[1] += v[1]; acc[2] += v[2]; n++;
      }
      if (n > 0) next.push([i, acc.map((c) => c / n)]);
    }
    if (next.length === 0) break;
    for (const [i, rgb] of next) {
      sum[3 * i] = rgb[0]; sum[3 * i + 1] = rgb[1]; sum[3 * i + 2] = rgb[2];
      count[i] = 1; level[i] = pass + 1;
    }
    pass++;
  }
  return { passes: pass, remaining: level.filter((l) => l < 0).length };
}

/** Coverage (%) of each face tile (count > 0), before any filling. */
function coveragePerFace(count) {
  const out = [];
  for (let f = 0; f < 6; f++) {
    const col = f % 3, row = Math.floor(f / 3);
    let covered = 0;
    for (let y = 0; y < TILE; y++) for (let x = 0; x < TILE; x++) {
      if (count[(row * TILE + y) * ATLAS_WIDTH + col * TILE + x] > 0) covered++;
    }
    out.push(+(100 * covered / (TILE * TILE)).toFixed(1));
  }
  return out;
}

function toneMapAtlas(sum) {
  const rgba = new Uint8Array(sum.length / 3 * 4);
  for (let i = 0; i < sum.length / 3; i++) {
    rgba[4 * i] = toByte(sum[3 * i]);
    rgba[4 * i + 1] = toByte(sum[3 * i + 1]);
    rgba[4 * i + 2] = toByte(sum[3 * i + 2]);
    rgba[4 * i + 3] = 255;
  }
  return rgba;
}

/**
 * SELF-CHECK A. For every cube pixel of the view: the tone-mapped atlas texel
 * against the tone-mapped beauty pixel. The per-pixel difference is the mean
 * absolute difference of the three channels (0-255); a pixel "differs by more
 * than 16" when that mean exceeds 16.
 */
function compareView(hdr, texels, atlasRgba) {
  let total = 0, over16 = 0, n = 0, signed = 0;
  for (let p = 0; p < texels.length; p++) {
    const texel = texels[p];
    if (texel < 0) continue;
    let d = 0, s = 0;
    for (let c = 0; c < 3; c++) {
      const delta = atlasRgba[4 * texel + c] - toByte(hdr[4 * p + c]);
      d += Math.abs(delta);
      s += delta;
    }
    d /= 3;
    s /= 3;
    total += d;
    signed += s; // atlas - beauty: a view-dependent surface shows a bias
    if (d > 16) over16++;
    n++;
  }
  return {
    pixels: n,
    meanAbsDiff: n ? +(total / n).toFixed(2) : null,
    pctOver16: n ? +(100 * over16 / n).toFixed(1) : null,
    meanSignedDiff: n ? +(signed / n).toFixed(2) : null,
  };
}

/**
 * Mean linear radiance of the atlas texels and of the beauty pixels over the
 * same cube pixels. The tone curve x / (1 + x) is concave, so a noisy
 * reference pixel is darker after tone mapping than a smooth atlas texel of
 * the same linear radiance; the linear ratio tells the two apart (1 = no
 * systematic error).
 */
function linearMeans(hdr, texels, atlasLinear) {
  let a = 0, b = 0, n = 0;
  for (let p = 0; p < texels.length; p++) {
    const texel = texels[p];
    if (texel < 0) continue;
    for (let c = 0; c < 3; c++) { a += atlasLinear[3 * texel + c]; b += hdr[4 * p + c]; }
    n += 3;
  }
  const atlas = a / n, beauty = b / n;
  return { atlas: +atlas.toFixed(4), beauty: +beauty.toFixed(4), ratio: +(atlas / beauty).toFixed(3) };
}

// --- PNG ----------------------------------------------------------------------

const crcTable = new Int32Array(256);
for (let n = 0; n < 256; n++) {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
  crcTable[n] = c;
}
function crc32(bytes) {
  let crc = 0xFFFFFFFF;
  for (let i = 0; i < bytes.length; i++) crc = crcTable[(crc ^ bytes[i]) & 0xFF] ^ (crc >>> 8);
  return (crc ^ 0xFFFFFFFF) >>> 0;
}

async function zlibDeflate(bytes) {
  const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream('deflate'));
  return new Uint8Array(await new Response(stream).arrayBuffer());
}

/** Minimal PNG encoder: 8-bit RGBA, no filtering, zlib (IDAT) via CompressionStream. */
export async function encodePng(width, height, rgba) {
  const chunk = (type, data) => {
    const out = new Uint8Array(12 + data.length);
    const view = new DataView(out.buffer);
    view.setUint32(0, data.length, false);
    out.set(type, 4);
    out.set(data, 8);
    view.setUint32(8 + data.length, crc32(out.subarray(4, 8 + data.length)), false);
    return out;
  };
  const ihdr = new Uint8Array(13);
  const ihdrView = new DataView(ihdr.buffer);
  ihdrView.setUint32(0, width, false);
  ihdrView.setUint32(4, height, false);
  ihdr[8] = 8; ihdr[9] = 6; // 8-bit, RGBA
  const raw = new Uint8Array(height * (1 + width * 4));
  for (let y = 0; y < height; y++) {
    raw[y * (1 + width * 4)] = 0; // filter: none
    raw.set(rgba.subarray(y * width * 4, (y + 1) * width * 4), y * (1 + width * 4) + 1);
  }
  const idat = await zlibDeflate(raw);
  const signature = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);
  const parts = [signature, chunk(new Uint8Array([73, 72, 68, 82]), ihdr),
    chunk(new Uint8Array([73, 68, 65, 84]), idat), chunk(new Uint8Array([73, 69, 78, 68]), new Uint8Array(0))];
  return concat(parts);
}

function concat(parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
}

// --- The experiment -------------------------------------------------------------

/**
 * Runs the whole bake on `engine` (scene already committed and prepared).
 * Returns the result object (see README). The caller must not touch the
 * engine inputs (camera, update(), refine) while this runs: converge rejects
 * when engine inputs change.
 */
export async function runBake({ engine, cube, samples, setStatus = () => {}, log = () => {}, compareSize = null }) {
  const centre = transformPoint(cube.transform, [0, 0, 0]);
  const triangles = cubeTriangles(cube);
  const bake = new Render(engine, {
    width: VIEW_SIZE,
    height: VIEW_SIZE,
    aovs: ['id', 'position'],
    aovSamples: samples,
  });
  const sum = new Float32Array(ATLAS_WIDTH * ATLAS_HEIGHT * 3);
  const count = new Uint32Array(ATLAS_WIDTH * ATLAS_HEIGHT);
  const scratch = {};
  // Per texel, split by view group (axis views 0-5 / corner views 6-13): the
  // mean linear radiance each group deposits on the same texels tells how
  // view-dependent the surface is (a diffuse surface: both means agree).
  const groupSum = [new Float32Array(sum.length), new Float32Array(sum.length)];
  const groupCount = [new Uint32Array(count.length), new Uint32Array(count.length)];
  const views = [];
  const directions = [...bakeDirections(), HELD_OUT_DIRECTION];
  let bakedView = null; // first view that saw the cube: baseline for self-check A
  const refSamples = samples * REF_SAMPLES_FACTOR;
  const bakedViews = []; // all 14, for the per-view breakdown of self-check A
  let badTrianglePixels = 0; // cube pixels whose triangle channel is out of range (must stay 0)
  const msTotal0 = performance.now();

  const traceView = async (index, direction, baked, sampleCount = samples) => {
    const worldDirection = transformDirection(cube.transform, direction);
    const camera = makeViewCamera(centre, worldDirection);
    const t0 = performance.now();
    await bake.converge({ samples: sampleCount, camera });
    const ms = performance.now() - t0;
    const hdr = await bake.readPixels('hdr');
    const id = await bake.readPixels('id');
    const position = await bake.readPixels('position');
    const { width, height } = hdr;
    const texels = new Int32Array(width * height).fill(-1);
    let cubePixels = 0, badTriangle = 0;
    for (let p = 0; p < width * height; p++) {
      const hit = pixelToTexel(p, width, id.data, position.data, cube.aovId, triangles, scratch);
      if (!hit) continue;
      if (hit.texel < 0) { badTriangle++; continue; }
      texels[p] = hit.texel;
      cubePixels++;
      if (baked) {
        sum[3 * hit.texel] += hdr.data[4 * p];
        sum[3 * hit.texel + 1] += hdr.data[4 * p + 1];
        sum[3 * hit.texel + 2] += hdr.data[4 * p + 2];
        count[hit.texel]++;
        const g = index < 6 ? 0 : 1;
        groupSum[g][3 * hit.texel] += hdr.data[4 * p];
        groupSum[g][3 * hit.texel + 1] += hdr.data[4 * p + 1];
        groupSum[g][3 * hit.texel + 2] += hdr.data[4 * p + 2];
        groupCount[g][hit.texel]++;
      }
    }
    badTrianglePixels += badTriangle;
    // Channel-order check (brief 2c): channel 0 must be the object id (only the
    // cube's and the ground's aovIds, or the background) and channel 3 the
    // triangle index (< 12 for every cube pixel; badTriangle counts the rest).
    const objectIds = new Set();
    for (let p = 0; p < width * height; p++) objectIds.add(id.data[4 * p]);
    const record = {
      index, direction: direction.map((d) => +d.toFixed(3)), ms: +ms.toFixed(0), cubePixels, badTriangle,
      objectIds: [...objectIds].map((v) => (v === BACKGROUND_ID ? 'background' : v)),
    };
    return { record, hdr, texels };

  };

  try {
    for (let i = 0; i < 14; i++) {
      setStatus(`Bake: view ${i + 1}/14 (local ${bakeDirections()[i].join('/')})\u2026`);
      const { record, hdr, texels } = await traceView(i, directions[i], true);
      if (record.cubePixels === 0) {
        record.skipped = 'no cube pixel';
        log(`[bake] view ${i} hit no cube pixel; skipped`);
      }
      views.push(record);
      if (record.cubePixels > 0 && !bakedView) bakedView = { hdr, texels, index: i };
      bakedViews.push({ hdr, texels, index: i });
      log(`[bake] view ${i} ${JSON.stringify(record)}`);
    }
    const coverage = coveragePerFace(count);
    // Per face: mean linear radiance the axis views and the corner views each
    // deposited on the texels both groups covered (luminance, RGB mean).
    const axisVsCorner = [];
    for (let f = 0; f < 6; f++) {
      const col = f % 3, row = Math.floor(f / 3);
      let a = 0, c = 0, n = 0;
      for (let y = 0; y < TILE; y++) for (let x = 0; x < TILE; x++) {
        const t = (row * TILE + y) * ATLAS_WIDTH + col * TILE + x;
        if (!groupCount[0][t] || !groupCount[1][t]) continue;
        a += (groupSum[0][3 * t] + groupSum[0][3 * t + 1] + groupSum[0][3 * t + 2]) / (3 * groupCount[0][t]);
        c += (groupSum[1][3 * t] + groupSum[1][3 * t + 1] + groupSum[1][3 * t + 2]) / (3 * groupCount[1][t]);
        n++;
      }
      axisVsCorner.push({ face: f, texels: n, axis: +(a / n).toFixed(4), corner: +(c / n).toFixed(4), ratio: +(c / a).toFixed(3) });
    }
    const fill = fillEmpty(sum, count);
    const atlasRgba = toneMapAtlas(sum);
    const linear = Float32Array.from(sum);
    const png = await encodePng(ATLAS_WIDTH, ATLAS_HEIGHT, atlasRgba);

    setStatus('Bake: self-check A (held-out view)\u2026');
    const held = await traceView(14, HELD_OUT_DIRECTION, false);
    // The same two views again with REF_SAMPLES x the samples: a less noisy
    // reference separates the tone curve's noise bias from a real mismatch.
    setStatus(`Bake: self-check A reference (${refSamples} spp)\u2026`);
    const heldRef = await traceView(14, HELD_OUT_DIRECTION, false, refSamples);
    const bakedRef = bakedView
      ? await traceView(bakedView.index, directions[bakedView.index], false, refSamples)
      : null;
    // Step 3b: the held-out view again, at the aspect of the Thermion canvas
    // (compareSize = half its size) and refSamples spp, as a tone-mapped RGBA8
    // image plus a cube mask. Thermion's raster frame of the textured cube is
    // captured from the same camera (heldOutCamera) and compared with it.
    let heldOutImage = null;
    let heldOutCamera = null;
    if (compareSize) {
      setStatus(`Bake: held-out comparison image (${compareSize.width}x${compareSize.height}, ${refSamples} spp)\u2026`);
      const cmp = new Render(engine, {
        width: compareSize.width, height: compareSize.height, aovs: ['id'], aovSamples: refSamples,
      });
      try {
        const worldDirection = transformDirection(cube.transform, HELD_OUT_DIRECTION);
        const camera = makeViewCamera(centre, worldDirection);
        await cmp.converge({ samples: refSamples, camera });
        const hdr = await cmp.readPixels('hdr');
        const id = await cmp.readPixels('id');
        const { width, height } = hdr;
        const rgba = new Uint8Array(width * height * 4);
        const mask = new Uint8Array(width * height);
        for (let p = 0; p < width * height; p++) {
          for (let c = 0; c < 3; c++) rgba[4 * p + c] = toByte(hdr.data[4 * p + c]);
          rgba[4 * p + 3] = 255;
          mask[p] = id.data[4 * p] === cube.aovId ? 1 : 0;
        }
        heldOutImage = { width, height, samples: refSamples, rgba, mask };
        heldOutCamera = { position: Array.from(camera.position), target: centre, fov: VIEW_FOV, up: [0, 1, 0] };
      } finally {
        cmp.dispose();
      }
    }

    const result = {
      width: ATLAS_WIDTH,
      height: ATLAS_HEIGHT,
      samples,
      views,
      msPerView: views.map((v) => v.ms),
      msTotal: +(performance.now() - msTotal0).toFixed(0),
      coveragePerFace: coverage,
      fillPasses: fill.passes,
      texelsStillEmpty: fill.remaining,
      axisVsCorner,
      badTrianglePixels,
      heldOut: compareView(held.hdr.data, held.texels, atlasRgba),
      baked: bakedView ? compareView(bakedView.hdr.data, bakedView.texels, atlasRgba) : null,
      bakedViewIndex: bakedView ? bakedView.index : null,
      // Same comparison for every baked view (no extra render): the signed
      // mean (atlas - beauty) per view shows the view dependence directly.
      bakedPerView: bakedViews.map((v) => ({ index: v.index, ...compareView(v.hdr.data, v.texels, atlasRgba) })),
      refSamples,
      // Versus the less noisy reference renders (same views, refSamples spp).
      heldOutConverged: {
        ...compareView(heldRef.hdr.data, heldRef.texels, atlasRgba),
        ...linearMeans(heldRef.hdr.data, heldRef.texels, linear),
      },
      bakedConverged: bakedRef ? {
        ...compareView(bakedRef.hdr.data, bakedRef.texels, atlasRgba),
        ...linearMeans(bakedRef.hdr.data, bakedRef.texels, linear),
      } : null,
      heldOutLinear: linearMeans(held.hdr.data, held.texels, linear),
      heldOutView: held.record,
      png,
      atlas: { rgba: atlasRgba, linear },
      heldOutImage,
      heldOutCamera,
    };
    return result;
  } finally {
    bake.dispose();
  }
}

