---
name: thermion-performance
description: >
  Profile and optimize Thermion and Filament rendering in Flutter and Dart.
  Use for low FPS, jank, GPU time, battery, thermal throttling, frame pacing,
  slow shader startup, draw calls, texture memory, dynamic resolution, LOD,
  shadows, anti-aliasing and device quality settings across mobile, desktop,
  WebGL and WebGPU. Includes a Dart frame timing sampler.
---

## Define a repeatable pass

1. Read the resolved Thermion version and device backend (`viewer.app.backend`).
   Check `viewer.app.supports(ThermionFeature.gltf)` before depending on a slim
   engine. This checks a build feature. Test GPU capabilities on the target.
2. Record device, OS/browser, build mode, physical render size, refresh rate,
   frame cap and power mode. Use a profile or release build on hardware.
   Pick a frame budget with the user’s target in mind. 30, 60, 90 and 120 fps
   allow 33.33, 16.67, 11.11 and 8.33 ms per presented frame.
3. Loop the same near/far camera path, animated subjects and worst overlapping
   effects. Separate cold startup, first visible frame and first use of each
   material from warmed steady state. Repeat after several minutes under load.
   Include a real low-end target when available. List untested targets.
4. Keep exposure, lights, motion and render size fixed for each A/B pair.
   Change one variable. Compare p50 and p95 times, missed presentation deadlines,
   memory and screenshots at the same timestamps. Check the moving result too.

## Measure the right work

Copy [frame-samples.dart](references/frame-samples.dart) into a package with
`thermion_dart`. Import it, then run the following alongside continuous rendering.
The finite collection loop samples history independently of scene updates.

```dart
final samples = GpuSamples();
await samples.begin(viewer.app);
for (var i = 0; i < 200; i++) {
  await Future<void>.delayed(const Duration(milliseconds: 50));
  await samples.poll(viewer.app);
}
print(samples.report());
```

`getFrameInfoHistory` is short, newest first and delayed. The helper deduplicates
frame IDs, skips pending or unsupported null values and converts nanoseconds to
milliseconds. Some frames may be missed. Compare sample counts. Stop polling
before disposing the engine. An empty result needs a platform GPU profiler.

Filament GPU time includes its rendering into a Flutter texture. Separately
measure Flutter build/raster work, platform composition, frame intervals and
input latency. CPU and GPU stages overlap. Adding them does not predict FPS.
A Stopwatch around `await app.capture(...)` includes synchronization and
readback. Keep PNG encoding, screenshots, console logging and forced flushes
outside the benchmark. Profile at normal settings again with sampling disabled.

## Isolate the bottleneck

| A/B experiment | If it helps | Next change to test |
|---|---|---|
| Render at 75% on both axes with identical framing | Pixel shading or bandwidth pressure | Reduce overdraw or pass resolution. 56% of pixels remain. |
| Substitute simple opaque surfaces at fixed mesh count | Shader work, texture traffic or blending | Remove one noise octave, refraction pass or transparent layer at a time. |
| Disable shadow casting, then restore one light | Shadow pass cost | Restrict casters and distance, then tune resolution and cascades. |
| Freeze Dart-driven updates, keeping the same draws | Host work or queue pressure | Coalesce writes, cache handles and reduce rebuilds. |
| Keep coverage similar while reducing objects, then triangles | Submission or vertex cost | Compare batching with mesh LOD separately. |
| Repeat a camera cut after warm-up | First-use pipeline or streaming stalls | Stage uploads and prewarm the actual visible variants. |

## Set quality deliberately

These are starting experiments. Choose by measurements, even within one device
family. Keep silhouette, composition, readable contrast and stable motion first.

| Budget | Keep | Add only with measured headroom |
|---|---|---|
| Constrained mobile or integrated GPU | Mipmapped PBR, compact IBL, one key, FXAA, baked AO, masked foliage | One short-range PCF shadow, single-layer normals |
| Balanced | Local detail near camera, one shadowed key, limited bloom | Two cascades, modest AO radius, selective coat |
| High | Higher output resolution, richer reflection environment | Soft shadows, temporal AA after ghosting tests, bounded volume passes |

- Start with `await viewer.setPostProcessing(true)` for tone mapping and
  `await viewer.setAntiAliasing(false, true, false)` for FXAA. MSAA primarily
  helps polygon edges. Filter procedural detail in the shader. Multi-threaded
  Windows rejects MSAA in the viewer wrapper. Check TAA on hair, disocclusion,
  deforming vertices, thin lines and camera cuts.
- When pixel-bound, test dynamic resolution on a supported backend. Preserve
  aspect and leave UI at native resolution. Verify the observed output and GPU
  timing. An options getter alone cannot demonstrate that scaling occurred.

```dart
final original = await viewer.view.getDynamicResolutionOptions();
await viewer.view.setDynamicResolutionOptions(const DynamicResolutionOptions(
  enabled: true, homogeneousScaling: true,
  minScaleX: 0.75, minScaleY: 0.75, maxScaleX: 1, maxScaleY: 1,
  quality: QualityLevel.MEDIUM,
));
// After the trial, restore the caller's settings.
await viewer.view.setDynamicResolutionOptions(original);
```

- Set `await viewer.app.setDisplayInfo(refreshRate: hz)` from the display.
  `viewer.app.setTargetFramerate(30)` is a synchronous continuous-render cap.
  Values ≤0 remove it. Viewers sharing an engine share pacing. A cap cannot
  guarantee throughput. Use `await viewer.setRendering(false)` for an idle view
  and re-enable rendering for motion, interactions and pending picks.
- If adapting quality automatically, lower one setting after sustained missed
  deadlines. Raise it only after a longer stable window with spare time. Leave
  a margin and a cooldown. Avoid competing feedback loops with dynamic resolution.

## Draw many copies of one mesh

For independently animated characters use glTF instances. For hundreds of
rigid repeated props consider an explicit `InstanceBuffer`. With a configured
`RenderableBuilder builder` and `List<Matrix4> transforms` for one spatial group,
attach the buffer before building the renderable.

```dart
final count = transforms.length;
if (count < 1 || count > app.getMaxAutomaticInstances()) {
  throw ArgumentError('Split the group into supported instance counts');
}
final buffer = await app.renderableManager.createInstanceBuffer(
    count, localTransforms: transforms);
builder.instances(count, buffer: buffer);
```

- Each local matrix is relative to the renderable. All copies share **one**
  culling box. Enclose every pose and split large groups by visibility.
- Use the object vertex domain. Only set `instanced: true` in the material if
  reading `getInstanceIndex()`. The engine applies transforms automatically.
- Update a contiguous dirty range with `await buffer.setLocalTransforms(changes,
  offset: first)`. Keep it within the allocated count. Destroy the renderable
  before `await buffer.destroy()`. Query limits on each engine.

## Spend memory and work where they show

- A 2048² RGBA8 image is 16 MiB at level zero, roughly 21.3 MiB with a full
  mip chain. RGBA32F is four times larger. Budget six faces for cubemaps,
  plus depth, MSAA, shadow maps, post targets and temporary decoded images.
  PNG file size says little about GPU residency. Check actual transcode formats
  on each target. Prefer supported KTX2 assets, correctly tagged color space
  and mips. Reserve anisotropic filtering for visibly oblique surfaces.
- Use `initialInstances` for repeated glTF loads. Shared source data does not
  promise a single draw. For repeated compatible geometry and materials check
  `viewer.app.getMaxAutomaticInstances()` and test the engine-wide
  `viewer.app.setAutomaticInstancingEnabled(true)` in a controlled run. Check primitives, material splits and shadow passes
  in a frame capture. Cull by spatial groups. Merge static objects only where
  they share material and visibility. Select LOD by projected size with separate
  enter/exit thresholds. Verify bounds at the largest animated pose.
- Avoid rebuilding vertex buffers for standard swaps or selection. Request
  barycentrics for wireframes only. Stop invisible simulations and timers when
  appropriate. Keep elapsed time consistent on resume. Share materials and
  immutable textures per engine. Track instance ownership on scene unload.
- Compile `.filamat` offline for each shipping API and platform. The WebGL and
  WebGPU paths need different backend code. For custom materials schedule
  `material.compile()` before first use if profiling shows a stall. Restrict
  `variants` to known needs where practical. Compilation needs engine progress
  via frames, flush or readback. Avoid blocking the only source of progress.
  Keep a simple compatible material ready if an optional path is unavailable.
- Measure repeated scene load/unload for growing memory, stale listeners and
  outstanding callbacks. Include resize, background/resume, high-DPI picking,
  scrolling Flutter overlays and browser tab visibility in acceptance tests.

Report the baseline and candidate together, including the visual tradeoff and
any unsupported measurements. Recommend a default and an explicit fallback.
Never infer sustained mobile performance from desktop shader compilation.
