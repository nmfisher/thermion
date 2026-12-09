// Cube bake experiment (see README "Bake experiment - status").
//
// Path-traces the cube from 14 directions around it (6 local axes + 8 local
// corners) with an offscreen, fixed-size MuTracer Render that also outputs
// the 'id' (object / instance / material / triangle) and 'position' (world
// xyz + coverage) buffers and runs MuTracer's built-in denoiser. Every cube
// pixel is mapped to the atlas (3x2 tiles of `size` px, one per cube face) by
// interpolating the cube's atlas UVs with the pixel's barycentric weights on
// its triangle, and splatted bilinearly into the 4 nearest texels. Pixels on a
// silhouette or a face boundary of a view (a mix of two surfaces) are left
// out (erodeMask: the 3x3 neighbourhood must be one triangle); the ring they
// leave is filled from the covered interior, so no rim of the surroundings is
// baked into a face's edge texels. Two colours are accumulated per texel: the raw linear HDR (statistics) and the
// DENOISED display-linear colour MuTracer's display tone-maps to; the atlas
// shown in Thermion is the latter with the display's sRGB encoding, so
// viewport and raytrace mode show the same colours. Empty texels are filled
// from covered neighbours. The result is exported as SIX one-face textures
// (window.thermionBakeFaces: face order +Z, -Z, +Y, -Y, +X, -X), each with a
// box-filtered mip chain built from that face's own pixels only, so that no
// sampler or mip level can mix one face's colour into another at a cube edge
// (the 3x2 atlas is kept for humans, with a PNG that is never downloaded).
//
// SELF-CHECK A compares, for cube pixels of a 15th held-out view (and for the
// baked views as a baseline), the atlas texel with the display-encoded beauty
// pixel: mean absolute RGB difference (0-255) and the percentage of pixels
// whose mean absolute difference exceeds 16.
//
// Nothing here touches the default (no ?bake) code path.
import { Render, Camera } from '@meimu/mutracer';

const REF_SAMPLES_FACTOR = 4; // self-check A reference renders: samples * this
const CORNER_DISTANCE = 6; // world units, cube centre to camera (corner views)
const AXIS_FILL = 0.95; // an axis view frames its face on this fraction of the view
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

/** Uniform scale of the cube's transform (length of its first axis). */
function transformScale(m) {
  return Math.hypot(m[0], m[1], m[2]);
}

/**
 * Distance (cube centre to camera, world units) at which an axis view frames
 * its face on AXIS_FILL of the view: the face is `scale` units in front of the
 * centre, half its edge is `scale`, and the half-view at distance D is
 * D * tan(fov / 2).
 */
export function axisDistance(scale, fov = VIEW_FOV, fill = AXIS_FILL) {
  const faceDistance = scale / (fill * Math.tan((fov * Math.PI / 180) / 2));
  return faceDistance + scale;
}

/** Camera at centre + worldDirection * distance, looking at the centre. */
export function makeViewCamera(centre, worldDirection, distance) {
  const camera = new Camera({ projection: 'perspective', fov: VIEW_FOV, near: 0.1, far: 100 });
  camera.position = [
    centre[0] + worldDirection[0] * distance,
    centre[1] + worldDirection[1] * distance,
    centre[2] + worldDirection[2] * distance,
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
      face: t >> 1, // two triangles per face, in face order
      p: i.map((k) => transformPoint(transform, positions.slice(3 * k, 3 * k + 3))),
      uv: i.map((k) => uvs.slice(2 * k, 2 * k + 2)),
    });
  }
  return triangles;
}

/**
 * Maps one pixel of a bake view to its atlas UV, or returns null when the
 * pixel is not on the cube. `id` is the Uint32 RGBA id buffer, `position` the
 * Float32 RGBA world-position buffer, both top row first. `out.uv` is set.
 */
export function pixelToUv(pixel, id, position, cubeAovId, triangles, out) {
  const o = pixel * 4;
  if (id[o] === BACKGROUND_ID || id[o] !== cubeAovId) return null;
  const t = id[o + 3]; // channel 3: source triangle index
  if (t >= triangles.length) { out.bad = true; return out; } // wrong channel order?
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
  out.face = tri.face;
  out.uv = [
    w0 * tri.uv[0][0] + w1 * tri.uv[1][0] + w2 * tri.uv[2][0],
    w0 * tri.uv[0][1] + w1 * tri.uv[1][1] + w2 * tri.uv[2][1],
  ];
  return out;
}

/**
 * Erodes the id buffer's per-triangle mask by one pixel: a pixel is kept
 * only when it and its 8 in-bounds neighbours carry the same object and
 * triangle id (both 0xFFFFFFFF at the background). Pixels on a silhouette or
 * a face boundary of a bake view are a MIX of the two surfaces (jittered
 * samples partially cover the neighbour; the denoiser bleeds across), and
 * splatting them bakes a rim of the surroundings into the face's edge texels
 * — the "patches along the edges". The ring left empty is filled from the
 * covered interior (fillEmpty).
 */
export function erodeMask(id, width, height) {
  const keep = new Uint8Array(width * height);
  for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
    const p = y * width + x, o = 4 * p;
    const object = id[o], triangle = id[o + 3];
    let ok = 1;
    for (let dy = -1; dy <= 1 && ok; dy++) for (let dx = -1; dx <= 1; dx++) {
      const nx = x + dx, ny = y + dy;
      if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
      const q = 4 * (ny * width + nx);
      if (id[q] !== object || id[q + 3] !== triangle) { ok = 0; break; }
    }
    keep[p] = ok;
  }
  return keep;
}

/** sRGB OETF: the encoding MuTracer's display applies to its tone-mapped image. */
export function srgbEncode(x) {
  const c = Math.max(0, Math.min(1, x));
  return c <= 0.0031308 ? 12.92 * c : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
}

const toByte = (x) => Math.max(0, Math.min(255, Math.round(255 * x)));

/**
 * A per-texel colour accumulator: sum + count per texel, `n` channels.
 */
function accumulator(texels, channels) {
  // count is fractional: the bilinear splat adds its weights.
  return { sum: new Float32Array(texels * channels), count: new Float32Array(texels), channels };
}

/** Bilinear splat into the 4 nearest texels, kept inside the pixel's tile. */
function splat(acc, u, v, face, width, height, tile, rgb) {
  const col = face % 3, row = Math.floor(face / 3);
  const x0 = col * tile, y0 = row * tile; // tile bounds in texels
  const fx = u * width, fy = v * height;
  const ix = Math.floor(fx), iy = Math.floor(fy);
  const tx = fx - ix, ty = fy - iy;
  for (const [dx, dy, w] of [[0, 0, (1 - tx) * (1 - ty)], [1, 0, tx * (1 - ty)], [0, 1, (1 - tx) * ty], [1, 1, tx * ty]]) {
    if (w <= 0) continue;
    const x = Math.min(x0 + tile - 1, Math.max(x0, ix + dx));
    const y = Math.min(y0 + tile - 1, Math.max(y0, iy + dy));
    const i = y * width + x;
    for (let c = 0; c < acc.channels; c++) acc.sum[acc.channels * i + c] += w * rgb[c];
    acc.count[i] += w;
  }
}

/** Fills empty texels of each tile from covered 4-neighbours until none is empty. */
function fillEmpty(accs, width, height, tile) {
  const count = accs[0].count;
  const level = new Int32Array(count.length).fill(-1);
  for (let i = 0; i < level.length; i++) if (count[i] > 0) level[i] = 0;
  const tileOf = (i) => [Math.floor((i % width) / tile), Math.floor(Math.floor(i / width) / tile)];
  let pass = 0;
  for (;;) {
    const next = [];
    for (let i = 0; i < level.length; i++) {
      if (level[i] >= 0) continue;
      const x = i % width, y = Math.floor(i / width);
      const [tc, tr] = tileOf(i);
      let n = 0;
      for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= width || ny >= height) continue;
        const j = ny * width + nx;
        const [nc, nr] = tileOf(j);
        if (nc !== tc || nr !== tr || level[j] !== pass) continue; // same tile, covered so far
        for (const acc of accs) {
          for (let c = 0; c < acc.channels; c++) acc.sum[acc.channels * i + c] += acc.sum[acc.channels * j + c] / acc.count[j];
        }
        n++;
      }
      if (n > 0) next.push([i, n]);
    }
    if (next.length === 0) break;
    for (const [i, n] of next) {
      for (const acc of accs) {
        for (let c = 0; c < acc.channels; c++) acc.sum[acc.channels * i + c] /= n;
        acc.count[i] = 1;
      }
      level[i] = pass + 1;
    }
    pass++;
  }
  return { passes: pass, remaining: level.filter((l) => l < 0).length };
}

/** Coverage (%) of each face tile (count > 0), before any filling. */
function coveragePerFace(count, width, tile) {
  const out = [];
  for (let f = 0; f < 6; f++) {
    const col = f % 3, row = Math.floor(f / 3);
    let covered = 0;
    for (let y = 0; y < tile; y++) for (let x = 0; x < tile; x++) {
      if (count[(row * tile + y) * width + col * tile + x] > 0) covered++;
    }
    out.push(+(100 * covered / (tile * tile)).toFixed(1));
  }
  return out;
}

/** RGBA8 of an accumulator: mean colour per texel through `encode`. */
function toRgba(acc, encode) {
  const rgba = new Uint8Array(acc.count.length * 4);
  for (let i = 0; i < acc.count.length; i++) {
    for (let c = 0; c < 3; c++) rgba[4 * i + c] = toByte(encode(acc.sum[acc.channels * i + c] / acc.count[i]));
    rgba[4 * i + 3] = 255;
  }
  return rgba;
}

/** Box-filtered mip chain (level 0 first) down to 1x1. */
export function buildMips(width, height, rgba) {
  const levels = [{ width, height, rgba }];
  let w = width, h = height, src = rgba;
  while (w > 1 || h > 1) {
    const nw = Math.max(1, w >> 1), nh = Math.max(1, h >> 1);
    const dst = new Uint8Array(nw * nh * 4);
    for (let y = 0; y < nh; y++) for (let x = 0; x < nw; x++) {
      const acc = [0, 0, 0];
      let n = 0;
      for (const [dx, dy] of [[0, 0], [1, 0], [0, 1], [1, 1]]) {
        const sx = 2 * x + dx, sy = 2 * y + dy;
        if (sx >= w || sy >= h) continue;
        const o = (sy * w + sx) * 4;
        for (let c = 0; c < 3; c++) acc[c] += src[o + c];
        n++;
      }
      const o = (y * nw + x) * 4;
      for (let c = 0; c < 3; c++) dst[o + c] = Math.round(acc[c] / n);
      dst[o + 3] = 255;
    }
    levels.push({ width: nw, height: nh, rgba: dst });
    src = dst; w = nw; h = nh;
  }
  return levels;
}

/**
 * The atlas tiles as six one-face images in face order (+Z, -Z, +Y, -Y, +X,
 * -X), each with its own box-filtered mip chain (level 0 first) built from
 * that face's pixels only. This is what Thermion uploads: one texture per
 * cube face, clamped to its own edges.
 */
export function splitFaces(atlasRgba, width, height, tile) {
  const faces = [];
  for (let f = 0; f < 6; f++) {
    const col = f % 3, row = Math.floor(f / 3);
    const rgba = new Uint8Array(tile * tile * 4);
    for (let y = 0; y < tile; y++) {
      const src = ((row * tile + y) * width + col * tile) * 4;
      rgba.set(atlasRgba.subarray(src, src + tile * 4), y * tile * 4);
    }
    faces.push({ face: f, width: tile, height: tile, rgba, mips: buildMips(tile, tile, rgba) });
  }
  return faces;
}

// --- Seam check (2a): do the uploaded textures mix faces at a cube edge? ----

/**
 * Bilinear sample (RGB, 0-255) of one mip level at UV (u right, v down; texel
 * centres at (i + 0.5) / size). `bounds` = [x0, y0, x1, y1] in texels, the
 * rectangle the sampler clamps to: a face texture clamps to itself, the old
 * shared atlas clamps to the whole image only (so it mixes the neighbour
 * tile at a tile border), exactly as Thermion's sampler did.
 */
function sampleBilinear(level, u, v, bounds) {
  const { width, height, rgba } = level;
  const x = u * width - 0.5, y = v * height - 0.5;
  const x0 = Math.floor(x), y0 = Math.floor(y);
  const fx = x - x0, fy = y - y0;
  const cx = (i) => Math.min(bounds[2], Math.max(bounds[0], i));
  const cy = (j) => Math.min(bounds[3], Math.max(bounds[1], j));
  const out = [0, 0, 0];
  const taps = [[x0, y0, (1 - fx) * (1 - fy)], [x0 + 1, y0, fx * (1 - fy)], [x0, y0 + 1, (1 - fx) * fy], [x0 + 1, y0 + 1, fx * fy]];
  for (const [i, j, w] of taps) {
    const o = (cy(j) * width + cx(i)) * 4;
    for (let c = 0; c < 3; c++) out[c] += w * rgba[o + c];
  }
  return out;
}

/**
 * Trilinear sample of a mip chain at UV and LOD (level 0 first). With an
 * integer `lod` this is the bilinear sample of that level.
 */
function sampleTrilinear(mips, u, v, lod, boundsOf) {
  const top = mips.length - 1;
  const l0 = Math.min(top, Math.max(0, Math.floor(lod)));
  const l1 = Math.min(top, l0 + 1);
  const f = lod - l0;
  const a = sampleBilinear(mips[l0], u, v, boundsOf(mips[l0]));
  if (f === 0 || l1 === l0) return a;
  const b = sampleBilinear(mips[l1], u, v, boundsOf(mips[l1]));
  return a.map((x, c) => x * (1 - f) + b[c] * f);
}

const meanAbs = (a, b) => (Math.abs(a[0] - b[0]) + Math.abs(a[1] - b[1]) + Math.abs(a[2] - b[2])) / 3;

/**
 * Harness probe for the rendered seam check (2b): an offscreen render of the
 * CURRENT camera at `width` x `height` (canvas size) with the `id` output:
 * face index per pixel (object channel == the cube's aovId, triangle channel
 * -> face = t / 2). With `denoiser` ('jnlm' | 'oidn') the same render also
 * returns its denoised, display-encoded image (`rgba`, RGBA8), a clean
 * reference for the frame under test. Returns { width, height, samples, face:
 * Int8Array (-1 = not the cube), rgba? }. The caller must keep the engine
 * inputs still while this converges.
 */
export async function faceMap({ engine, cube, camera, width, height, samples = 1, denoiser = null }) {
  const triangles = cubeTriangles(cube);
  const settings = { width, height, aovs: ['id'], aovSamples: samples };
  if (denoiser) settings.denoiser = { type: denoiser };
  const render = new Render(engine, settings);
  try {
    await render.converge({ samples, camera });
    const id = await render.readPixels('id');
    const face = new Int8Array(width * height).fill(-1);
    for (let p = 0; p < width * height; p++) {
      if (id.data[4 * p] !== cube.aovId) continue;
      const t = id.data[4 * p + 3];
      if (t < triangles.length) face[p] = t >> 1;
    }
    let rgba = null;
    if (denoiser) {
      const display = await render.readPixels('denoised'); // display-linear, denoised
      rgba = new Uint8Array(width * height * 4);
      for (let p = 0; p < width * height; p++) {
        for (let c = 0; c < 3; c++) rgba[4 * p + c] = toByte(srgbEncode(display.data[4 * p + c]));
        rgba[4 * p + 3] = 255;
      }
    }
    return { width, height, samples, face, rgba };
  } finally {
    render.dispose();
  }
}

/**
 * SEAM CHECK (2a), on the data that gets uploaded. For every face, along its
 * four UV edges (u = 0, u = 1, v = 0, v = 1; `samples` points each) and at
 * mip levels `levels`, the colour a CLAMP_TO_EDGE trilinear sampler returns
 * at the edge is compared with the colour sampled `insetTexels` texels of
 * that level further inside the same face on the same line (capped at the
 * face centre). The same numbers are computed for the old shared atlas with
 * a sampler that does NOT clamp per tile (it mixes the neighbour tile; its
 * mip chain is the box filter over the whole atlas), i.e. the before/after
 * of "patches along the cube edges". Mean absolute RGB difference, 0-255.
 * `gradient` is the same difference between 4 and 8 texels inside (no edge
 * involved): at coarse levels 4 texels is a long way across a lit face, so
 * the face's own colour change is reported next to the edge number.
 */
export function seamCheck(faces, atlas, { samples = 64, levels = [0, 2, 5], insetTexels = 4 } = {}) {
  const whole = (level) => [0, 0, level.width - 1, level.height - 1];
  const edges = [
    { name: 'u=0', at: (t, o) => [0, t, o, t] },
    { name: 'u=1', at: (t, o) => [1, t, 1 - o, t] },
    { name: 'v=0', at: (t, o) => [t, 0, t, o] },
    { name: 'v=1', at: (t, o) => [t, 1, t, 1 - o] },
  ];
  // `tileSizeOf(level)` = [width, height] of one face's tile at that level
  // (the whole image for a face texture, 1/3 x 1/2 of it for the atlas).
  const run = (mips, tileSizeOf, toImage, boundsOf, face) => {
    const out = [];
    for (const level of levels) {
      if (level >= mips.length) continue;
      const [w, h] = tileSizeOf(mips[level]);
      // 4 texels of this level, capped at the face centre (coarse levels of a
      // small face are only a few texels wide).
      const o = Math.min(insetTexels / w, 0.5), ov = Math.min(insetTexels / h, 0.5);
      // `gradient` = the same measurement between 4 and 8 texels inside (no
      // edge involved): what a face's own colour change over that distance
      // costs, so the two numbers can be read side by side.
      const o8 = Math.min(2 * insetTexels / w, 0.5), ov8 = Math.min(2 * insetTexels / h, 0.5);
      let total = 0, max = 0, n = 0, grad = 0;
      for (const edge of edges) {
        for (let k = 0; k < samples; k++) {
          const t = samples > 1 ? k / (samples - 1) : 0.5;
          const [u, v, ui, vi] = edge.at(t, edge.name.startsWith('u') ? o : ov);
          const a = sampleTrilinear(mips, ...toImage(u, v), level, boundsOf);
          const b = sampleTrilinear(mips, ...toImage(ui, vi), level, boundsOf);
          const d = meanAbs(a, b);
          total += d; max = Math.max(max, d); n++;
          const [, , u8, v8] = edge.at(t, edge.name.startsWith('u') ? o8 : ov8);
          grad += meanAbs(b, sampleTrilinear(mips, ...toImage(u8, v8), level, boundsOf));
        }
      }
      out.push({ face, level, meanAbsDiff: +(total / n).toFixed(2), maxAbsDiff: +max.toFixed(1), gradient: +(grad / n).toFixed(2) });
    }
    return out;
  };
  const perFace = [], atlasPerFace = [];
  for (let f = 0; f < 6; f++) {
    perFace.push(...run(faces[f].mips, (l) => [l.width, l.height], (u, v) => [u, v], whole, f));
    const col = f % 3, row = Math.floor(f / 3);
    atlasPerFace.push(...run(atlas.mips, (l) => [l.width / 3, l.height / 2],
      (u, v) => [(col + u) / 3, (row + v) / 2], whole, f));
  }
  // Per level, the mean over all faces and edges (levels the chain does not
  // have are left out).
  const perLevel = (entries) => levels.filter((level) => entries.some((e) => e.level === level)).map((level) => {
    const of = entries.filter((e) => e.level === level);
    return {
      level,
      meanAbsDiff: +(of.reduce((s, e) => s + e.meanAbsDiff, 0) / of.length).toFixed(2),
      maxAbsDiff: Math.max(...of.map((e) => e.maxAbsDiff)),
      gradient: +(of.reduce((s, e) => s + e.gradient, 0) / of.length).toFixed(2),
    };
  });
  return { samples, levels, insetTexels, perFace, atlasPerFace, perLevel: perLevel(perFace), atlasPerLevel: perLevel(atlasPerFace) };
}

/**
 * SELF-CHECK A. For every cube pixel of the view: the atlas texel (RGBA8)
 * against the display-encoded beauty pixel (`display`: display-linear RGBA).
 * The per-pixel difference is the mean absolute difference of the three
 * channels (0-255); a pixel "differs by more than 16" when that mean exceeds 16.
 */
function compareView(texels, atlasRgba, display) {
  let total = 0, over16 = 0, n = 0, signed = 0;
  for (let p = 0; p < texels.length; p++) {
    const texel = texels[p];
    if (texel < 0) continue;
    let d = 0, s = 0;
    for (let c = 0; c < 3; c++) {
      const delta = atlasRgba[4 * texel + c] - toByte(srgbEncode(display[4 * p + c]));
      d += Math.abs(delta);
      s += delta;
    }
    d /= 3;
    s /= 3;
    total += d;
    signed += s; // atlas - beauty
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
 * same cube pixels (ratio 1 = no systematic error).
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

function concat(parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let o = 0;
  for (const p of parts) { out.set(p, o); o += p.length; }
  return out;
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
  return concat([signature, chunk(new Uint8Array([73, 72, 68, 82]), ihdr),
    chunk(new Uint8Array([73, 68, 65, 84]), idat), chunk(new Uint8Array([73, 69, 78, 68]), new Uint8Array(0))]);
}

// --- The experiment -------------------------------------------------------------

/**
 * Runs the whole bake on `engine` (scene already committed and prepared).
 * Returns the result object (see README). The caller must not touch the
 * engine inputs (camera, update(), refine) while this runs: converge rejects
 * when engine inputs change.
 *
 *   size        view size in px; the atlas is 3x2 tiles of `size` px
 *   samples     samples per view
 *   denoiser    'jnlm' | 'oidn' | 'none' (MuTracer's built-in denoisers)
 */
export async function runBake({
  engine, cube, size = 256, samples = 64, denoiser = 'jnlm',
  setStatus = () => {}, log = () => {}, compareSize = null,
}) {
  const width = 3 * size, height = 2 * size, tile = size;
  const centre = transformPoint(cube.transform, [0, 0, 0]);
  const scale = transformScale(cube.transform);
  const triangles = cubeTriangles(cube);
  const settings = {
    width: size, height: size, aovs: ['id', 'position'], aovSamples: samples,
  };
  if (denoiser && denoiser !== 'none') settings.denoiser = { type: denoiser };
  const bake = new Render(engine, settings);
  // Two colours per texel: raw linear HDR (statistics) and the denoised
  // display-linear colour the display shows (texture).
  const linear = accumulator(width * height, 3);
  const display = accumulator(width * height, 3);
  const refSamples = samples * REF_SAMPLES_FACTOR;
  const scratch = {};
  // Per texel, split by view group (axis views 0-5 / corner views 6-13): the
  // mean linear radiance each group deposits on the same texels tells how
  // view-dependent the surface is (a diffuse surface: both means agree).
  const groupSum = [new Float32Array(linear.sum.length), new Float32Array(linear.sum.length)];
  const groupCount = [new Uint32Array(width * height), new Uint32Array(width * height)];
  const views = [];
  const bakedViews = [];
  const directions = [...bakeDirections(), HELD_OUT_DIRECTION];
  const distanceFor = (index) => (index < 6 ? axisDistance(scale) : CORNER_DISTANCE);
  let badTrianglePixels = 0; // cube pixels whose triangle channel is out of range (must stay 0)
  const msTotal0 = performance.now();

  const traceView = async (index, direction, baked, sampleCount = samples) => {
    const worldDirection = transformDirection(cube.transform, direction);
    const camera = makeViewCamera(centre, worldDirection, distanceFor(index));
    const t0 = performance.now();
    await bake.converge({ samples: sampleCount, camera });
    const ms = performance.now() - t0;
    const hdr = await bake.readPixels('hdr');
    const viewDisplay = await bake.readPixels('denoised'); // display-linear, denoised
    const id = await bake.readPixels('id');
    const position = await bake.readPixels('position');
    const { width: vw, height: vh } = hdr;
    const texels = new Int32Array(vw * vh).fill(-1);
    // Baked views splat only pixels whose 3x3 neighbourhood is one triangle
    // (see erodeMask); the self-check views keep every cube pixel.
    const keep = baked ? erodeMask(id.data, vw, vh) : null;
    let cubePixels = 0, badTriangle = 0, eroded = 0;
    for (let p = 0; p < vw * vh; p++) {
      const hit = pixelToUv(p, id.data, position.data, cube.aovId, triangles, scratch);
      if (!hit) continue;
      if (hit.bad) { badTriangle++; continue; }
      if (keep && !keep[p]) { eroded++; continue; }
      texels[p] = Math.floor(hit.uv[1] * height) * width + Math.floor(hit.uv[0] * width);
      cubePixels++;
      if (baked) {
        splat(linear, hit.uv[0], hit.uv[1], hit.face, width, height, tile, [hdr.data[4 * p], hdr.data[4 * p + 1], hdr.data[4 * p + 2]]);
        splat(display, hit.uv[0], hit.uv[1], hit.face, width, height, tile, [viewDisplay.data[4 * p], viewDisplay.data[4 * p + 1], viewDisplay.data[4 * p + 2]]);
        const g = index < 6 ? 0 : 1;
        const i = texels[p];
        groupSum[g][3 * i] += hdr.data[4 * p];
        groupSum[g][3 * i + 1] += hdr.data[4 * p + 1];
        groupSum[g][3 * i + 2] += hdr.data[4 * p + 2];
        groupCount[g][i]++;
      }
    }
    // Channel-order check: channel 0 must be the object id (only the cube's
    // and the ground's aovIds, or the background) and channel 3 the triangle
    // index (< 12 for every cube pixel; badTriangle counts the rest).
    const objectIds = new Set();
    for (let p = 0; p < vw * vh; p++) objectIds.add(id.data[4 * p]);
    badTrianglePixels += badTriangle;
    const record = {
      index, direction: direction.map((d) => +d.toFixed(3)), distance: +distanceFor(index).toFixed(3),
      ms: +ms.toFixed(0), cubePixels, badTriangle, erodedEdgePixels: eroded,
      objectIds: [...objectIds].map((v) => (v === BACKGROUND_ID ? 'background' : v)),
    };
    return { record, hdr, display: viewDisplay, texels, camera };
  };

  try {
    for (let i = 0; i < 14; i++) {
      setStatus(`Bake: view ${i + 1}/14 (${size}px, ${samples} spp, denoised)\u2026`);
      const { record, hdr, display: viewDisplay, texels } = await traceView(i, directions[i], true);
      if (record.cubePixels === 0) {
        record.skipped = 'no cube pixel';
        log(`[bake] view ${i} hit no cube pixel; skipped`);
      }
      views.push(record);
      if (record.cubePixels > 0) bakedViews.push({ hdr, display: viewDisplay, texels, index: i });
      log(`[bake] view ${i} ${JSON.stringify(record)}`);
    }
    const coverage = coveragePerFace(linear.count, width, tile);
    // Per face: mean linear radiance the axis views and the corner views each
    // deposited on the texels both groups covered.
    const axisVsCorner = [];
    for (let f = 0; f < 6; f++) {
      const col = f % 3, row = Math.floor(f / 3);
      let a = 0, c = 0, n = 0;
      for (let y = 0; y < tile; y++) for (let x = 0; x < tile; x++) {
        const t = (row * tile + y) * width + col * tile + x;
        if (!groupCount[0][t] || !groupCount[1][t]) continue;
        a += (groupSum[0][3 * t] + groupSum[0][3 * t + 1] + groupSum[0][3 * t + 2]) / (3 * groupCount[0][t]);
        c += (groupSum[1][3 * t] + groupSum[1][3 * t + 1] + groupSum[1][3 * t + 2]) / (3 * groupCount[1][t]);
        n++;
      }
      axisVsCorner.push({ face: f, texels: n, axis: +(a / n).toFixed(4), corner: +(c / n).toFixed(4), ratio: +(c / a).toFixed(3) });
    }
    const fill = fillEmpty([linear, display], width, height, tile);
    const atlasRgba = toRgba(display, srgbEncode);
    const atlasLinear = Float32Array.from(linear.sum);
    for (let i = 0; i < linear.count.length; i++) {
      for (let c = 0; c < 3; c++) atlasLinear[3 * i + c] /= linear.count[i];
    }
    const mips = buildMips(width, height, atlasRgba);
    const faces = splitFaces(atlasRgba, width, height, tile);
    // Seam check (2a) on the uploaded data: faces (clamped per face) vs the
    // shared atlas (no per-tile clamp), see seamCheck().
    const seams = seamCheck(faces, { mips });
    const png = await encodePng(width, height, atlasRgba);

    setStatus('Bake: self-check A (held-out view)\u2026');
    const held = await traceView(14, HELD_OUT_DIRECTION, false);
    const heldRef = await traceView(14, HELD_OUT_DIRECTION, false, refSamples);
    const bakedRef = bakedViews.length
      ? await traceView(bakedViews[0].index, directions[bakedViews[0].index], false, refSamples)
      : null;

    // Step 3b comparison image (?bakecompare=1 only): the held-out view at
    // the aspect of the Thermion canvas, display-encoded, plus a cube mask.
    let heldOutImage = null;
    let heldOutCamera = null;
    if (compareSize) {
      setStatus(`Bake: held-out comparison image (${compareSize.width}x${compareSize.height})\u2026`);
      // Denoiser like the bake views: without it readPixels('denoised') falls
      // back to the raw HDR samples and the comparison image is not what the
      // display shows (that was the case in runs 1-2).
      const cmp = new Render(engine, {
        width: compareSize.width, height: compareSize.height, aovs: ['id'], aovSamples: refSamples,
        ...(denoiser && denoiser !== 'none' ? { denoiser: { type: denoiser } } : {}),
      });
      try {
        const worldDirection = transformDirection(cube.transform, HELD_OUT_DIRECTION);
        const camera = makeViewCamera(centre, worldDirection, CORNER_DISTANCE);
        await cmp.converge({ samples: refSamples, camera });
        const hdr = await cmp.readPixels('hdr');
        const cmpDisplay = await cmp.readPixels('denoised');
        const id = await cmp.readPixels('id');
        const { width: cw, height: ch } = hdr;
        const rgba = new Uint8Array(cw * ch * 4);
        const linearRgba = new Uint8Array(cw * ch * 4);
        const mask = new Uint8Array(cw * ch);
        for (let p = 0; p < cw * ch; p++) {
          for (let c = 0; c < 3; c++) {
            rgba[4 * p + c] = toByte(srgbEncode(cmpDisplay.data[4 * p + c]));
            linearRgba[4 * p + c] = toByte(cmpDisplay.data[4 * p + c]);
          }
          rgba[4 * p + 3] = linearRgba[4 * p + 3] = 255;
          mask[p] = id.data[4 * p] === cube.aovId ? 1 : 0;
        }
        heldOutImage = { width: cw, height: ch, samples: refSamples, rgba, mask, toneMapped: linearRgba };
        heldOutCamera = { position: Array.from(camera.position), target: centre, fov: VIEW_FOV, up: [0, 1, 0] };
      } finally {
        cmp.dispose();
      }
    }

    const result = {
      width, height, size, samples, denoiser, views,
      msPerView: views.map((v) => v.ms),
      msTotal: +(performance.now() - msTotal0).toFixed(0),
      coveragePerFace: coverage,
      fillPasses: fill.passes,
      texelsStillEmpty: fill.remaining,
      badTrianglePixels,
      axisVsCorner,
      heldOut: compareView(held.texels, atlasRgba, held.display.data),
      baked: bakedViews.length ? compareView(bakedViews[0].texels, atlasRgba, bakedViews[0].display.data) : null,
      bakedViewIndex: bakedViews.length ? bakedViews[0].index : null,
      // Same comparison for every baked view (no extra render): the signed
      // mean (atlas - beauty) per view shows the view dependence directly.
      bakedPerView: bakedViews.map((v) => ({ index: v.index, ...compareView(v.texels, atlasRgba, v.display.data) })),
      refSamples,
      // Versus the less noisy reference renders (same views, refSamples spp).
      heldOutConverged: { ...compareView(heldRef.texels, atlasRgba, heldRef.display.data), ...linearMeans(heldRef.hdr.data, heldRef.texels, atlasLinear) },
      bakedConverged: bakedRef ? { ...compareView(bakedRef.texels, atlasRgba, bakedRef.display.data), ...linearMeans(bakedRef.hdr.data, bakedRef.texels, atlasLinear) } : null,
      heldOutLinear: linearMeans(held.hdr.data, held.texels, atlasLinear),
      png,
      // Six one-face textures (what Thermion uploads) and, for humans only,
      // the 3x2 composite with its shared (seam-prone) mip chain.
      faces,
      seamCheck: seams,
      atlas: { rgba: atlasRgba, linear: atlasLinear, mips },
      heldOutImage,
      heldOutCamera,
    };
    return result;
  } finally {
    bake.dispose();
  }
}
