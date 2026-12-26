---
name: thermion-animation
description: >
  Animate Thermion scenes in Flutter or pure Dart. Use for glTF clip playback,
  blending, speed, reverse, scrubbing, morph targets, bone posing, turntables,
  camera choreography, procedural motion, animated shader uniforms and
  deterministic frame export. Diagnose frozen clips, doubled speed, jerky
  motion, drifting loops, overwritten poses or overlapping frame work.
---

## Give each timeline one clock

| Path | Advance time |
|---|---|
| Continuous viewer, including Flutter | Thermion's RenderManager advances animation on rendered frames. Start the clip once. |
| Explicit `app.render(frameTimeInNanos: t)` | Rendering advances animation with that timestamp. |
| Isolated `app.capture(..., render: true)` loop | Call `await app.animationManager.update(t)` once before capture for playing clips. |
| Exact pose or reverse scrub | Stop the active clip, call `setGltfAnimationTime(index, seconds)`, then draw. |

Keep offline work isolated from a continuously ticking engine. AnimationManager
is shared across its views. Mixing process time, synthetic timestamps and a
Flutter timer can jump a clip or underflow native elapsed time. A paused or
hidden surface may stop drawing while an external clock keeps running.

## Character playback

Use the glTF feature. Address a specific instance. Index-based controls handle
duplicate and unnamed clips. Check count before duration, name or playback.

```dart
final root = await viewer.loadGltf('assets/cube_with_morph_targets.glb');
final actor = await root.getInstance(0);
final manager = viewer.app.animationManager;
final count = manager.getGltfAnimationCount(actor);
if (count > 0) {
  await manager.addGltfAnimationComponent(actor);
  final duration = await actor.getGltfAnimationDuration(0);
  if (duration > 0) await actor.playGltfAnimation(0, loop: true);
}
```

- For unique names use `await actor.getGltfAnimationNames()` and
  `await actor.playGltfAnimationByName('Walk', loop: true)` after checking the name.
- On a transition call `await actor.playGltfAnimation(1, loop: true, replaceActive: true, crossfade: 0.2)`
  only if that clip exists. A positive fade requires replacement. Change on state
  transitions. Restarting on every build pins the actor near the first pose.
- Match foot contact phase between walk and run. Keep world displacement on
  one owner. Driving a parent forward while also playing authored root travel
  causes sliding. Check toe contact at half speed and across the loop boundary.
- The current native player evaluates `(startOffset + elapsedSeconds) * speed`.
  For positive speed `s` resume at clip time `u` with `startOffset: u / s`.
  Apply speed once. The native update in this revision stores `reverse` without
  using it to sample the clip. For reverse playback explicitly scrub decreasing
  seconds while the render clock itself continues forward.
- To pose, `await actor.stopGltfAnimation(0)` if playing, then
  `await actor.setGltfAnimationTime(0, seconds)`. Scrubbing dispatches to the
  render thread. Another active animation may overwrite that pose next frame.

[Flutter player](references/flutter-animation-player.dart) uses `ThermionWidget.create`,
guards asynchronous UI changes and lets the widget dispose the viewer. Install
`thermion_flutter` and `material_ui` and declare the two assets in the file header.

## Deterministic animation and capture

Use [the frame exporter](references/dart-animation-render.dart) with `thermion_dart`,
`cube_with_morph_targets.glb` and `default_env_ibl.ktx`. In a package containing the
copied file run `dart run dart-animation-render.dart path/to/assets 75` for a
2.5-second clip at 30 fps. The first timestamp must be positive because zero is
the native unset sentinel. Derive time from the index to avoid rounding drift.

```dart
for (var i = 0; i < frameCount; i++) {
  final nanos = 1 + (i * 1e9 / fps).round();
  await app.animationManager.update(nanos);
  // Apply any procedural controls for i / fps seconds, then capture once.
  await app.capture(swapChain, view: viewer.view, render: true);
}
```

Use frames `0…N-1` for a loop. Compare frame N with frame 0 in a test only.
Temporal AA, auto-changing exposure and noise can preserve history. Use a fixed
camera, stable seed, identical warm-up and non-temporal AA for frame comparisons.

## Procedural motion and shader animation

Use `dart:math` for the following orbit. Keep the subject on a stable pivot,
leave headroom for the extremes and aim at a fixed point. For live interaction
use a Flutter Ticker's elapsed duration or a monotonic Stopwatch. Pause or rebase
on backgrounding if returning should preserve the pose. Skip a busy callback
and sample the latest time on the next tick. Drain pending writes on teardown.

```dart
final phase = 2 * pi * ((seconds / 6.0) % 1.0);
await camera.lookAt(Vector3(4 * sin(phase), 1.2, 4 * cos(phase)),
    focus: Vector3.zero());
```

- For a rotating product save `final base = await asset.getLocalTransform()` once,
  then use `await asset.setTransform(Matrix4.rotationY(phase) * base)` for a
  turn about the parent origin. Use a centered pivot to prevent orbiting.
- For a one-shot reveal let `u` be progress clamped to [0,1] and use
  `u*u*(3-2*u)` for zero endpoint velocity. For repeating pulses use
  `0.5 - 0.5*cos(phase)`. Match position **and velocity** at the seam.
- For waves or wind, declare `{ type : float, name : phase }` and send
  `await instance.setParameterFloat('phase', phase)`. In the shader use
  `sin(spatialPhase + materialParams.phase)`. Use integer harmonics or wrap
  each independent phase separately. This bounds precision loss. Pin grass
  roots with a vertex mask and expand culling bounds for maximum displacement.
- Share one instance for synchronized motion. Encode a stable per-vertex or
  per-object offset for variety instead of issuing hundreds of Dart writes.
  Avoid rebuilding meshes, textures or materials each tick.

## Morph targets and bones

```dart
for (final set in await actor.getMorphTargetSets()) {
  if (set.targets.any((t) => t.name == 'Open')) {
    await set.setWeight('Open', 0.7);
  }
}
```

Use `setWeightAt(index, weight)` for unnamed targets. `setAllWeights` requires
one value per target in mesh order. For tracks use `setMorphAnimationData` with
`targetMeshNames` and clear with `clearMorphAnimationData(entity)`. Stop conflicting
clip channels before manual edits. Test the most extreme pose for clipped bounds.

Inspect `getBoneNames()` and `getBones()` per skin. Reset with `await actor.resetBones()`
before `await actor.addBoneAnimation(data, fadeInInSecs: 0.2, fadeOutInSecs: 0.2, loop: true)`.
Use `BoneAnimationData` with positive `frameLengthInMs` and matching bone order.
The current asset implementation accepts `Space.Bone` and `Space.ParentWorldRotation`.
For `setBoneTransform` identify the skinned renderable with `entity:` and the
correct `skinIndex`. A non-renderable root cannot receive a skin matrix.
