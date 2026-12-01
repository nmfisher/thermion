---
name: thermion-animation
description: >
  Play and control 3D animation in Thermion: glTF animation clips (play, stop,
  loop, crossfade, speed, reverse, scrubbing), manual morph target / blend
  shape weights, and bone/skeletal animation (bone inspection, BoneAnimationData,
  bone transforms). Covers render-scheduled animation playback and manual
  animationManager.update timestamps for offline capture. Use when playing,
  pausing, blending, scrubbing, or hand-driving character animation.
  Triggers: animation, animations, play
  animation, gltf animation, animation clip, morph target, blend shape, morph
  weights, bone, skeleton, skeletal animation, skinning, crossfade, animation
  speed, loop, scrub, animation manager, reset pose.
---

Thermion supports three kinds of animation, all reached through the
`ThermionAsset` returned by `loadGltf`:

1. **glTF animations** — clips baked into the file,
2. **morph targets** — manually driving blend-shape weights,
3. **bone animation** — hand-built per-bone frame data.

## glTF animation clips

```dart
final asset = await viewer.loadGltf('assets/character.glb');

// Attach an animation component if the asset might not have one:
await asset.addAnimationComponent();

final names = await asset.getGltfAnimationNames(); // e.g. ["Walk", "Run"]
final duration = await asset.getGltfAnimationDuration(0); // seconds

await asset.playGltfAnimation(
  0,
  loop: true,
  crossfade: 0.2,       // seconds to blend in from the current pose
  replaceActive: true,  // stop other clips (default)
  speed: 1.0,           // playback rate multiplier
  startOffset: 0.0,     // begin at this time within the clip
  reverse: false,
);
// or by name:
await asset.playGltfAnimationByName('Walk', loop: true);

await asset.stopGltfAnimation(0);
await asset.stopGltfAnimationByName('Walk');
```

## Frame timing

Flutter's render scheduler advances animations automatically. Native
`app.render()` also advances animations. Keep playback on the render
scheduler's clock when using these paths.

For an offline loop that calls `capture()` directly, advance animations
before each capture with an increasing timestamp in nanoseconds. Use a
fixed interval for deterministic output:

```dart
final dtNanos = (1e9 / fps).round();
var clockNanos = 0;
for (var i = 0; i < frameCount; i++) {
  clockNanos += dtNanos;               // advance by one frame's worth
  await app.animationManager.update(clockNanos); // must increase each call
  // Capture the frame with app.capture().
}
```

Start with a positive timestamp so the first update establishes the start
time. Leave `dtNanos` tied to the output frame rate. The animation system
applies the clip's `speed` and `startOffset` when sampling the pose.

## Scrubbing

`setGltfAnimationTime(index, seconds)` jumps to a specific time. It is
dispatched on the render thread and is safe for morph-target animations.
For continuous playback, use `playGltfAnimation` with `speed`, `startOffset`,
or `reverse` and follow the frame timing above.

## Morph targets (blend shapes)

```dart
// Discover every renderable entity with morph targets. Each set exposes the
// exact target order as well as optional glTF names.
final morphs = (await asset.getMorphTargetSets()).single;
// e.g. MorphTarget(index: 0, name: "Open")

await morphs.setWeight("Open", 1.0); // leaves other targets unchanged
await morphs.setWeightAt(1, 0.5);    // works for unnamed targets

// Full-pose updates require exactly one value per target, in target order.
await morphs.setAllWeights(List.filled(morphs.targets.length, 0.0));
```

Keyframed morph animation: build a `MorphAnimationData` and
`await asset.setMorphAnimationData(data, targetMeshNames: [...])`;
clear with `asset.clearMorphAnimationData(entity)`. Active animations overwrite
manual weights on their next tick; clear the custom animation before taking
persistent manual control. When custom animations overlap, the most recently
added animation has priority. Manual weight setters take effect on the next
rendered frame, and keyframed weights advance with the animation clock.

## Bones / skeletal

```dart
final bones = await asset.getBones();          // List<ThermionEntity>
final boneNames = await asset.getBoneNames();  // aligned List<String>
final count = await asset.getBoneCount();

// Hand-animate: reset to rest pose FIRST, then enqueue animation data.
await asset.resetBones();
await asset.addBoneAnimation(boneAnimationData,
    fadeInInSecs: 0.2, fadeOutInSecs: 0.2, loop: true);

// Or pose a bone directly:
await asset.setBoneTransform(boneIndex, Matrix4.compose(...));
```

`BoneAnimationData(bones, frameData, frameLengthInMs:, space:)` — the `Space`
enum selects how frame rotations are interpreted: `Space.Bone` (default,
rotation around each bone's rest-position local axes),
`Space.ParentWorldRotation` (BVH-style), plus `Space.World` / `Space.Model`.
`resetToRestPose(asset)` is the manager-level equivalent of `resetBones`.

## Gotchas

- Don't call animation methods while the app is backgrounded (render thread
  paused) — see the "Animations when backgrounded" note at
  https://thermion.dev/viewer/#animations-when-backgrounded.
- `resetBones()` before `addBoneAnimation`, or results are unpredictable.

## References

- `references/flutter-animation-player.dart` — Flutter app listing an asset's
  clips by name with play/stop/crossfade controls.
- `references/dart-animation-render.dart` — pure-Dart render loop with the
  accumulated-clock update pattern, capturing animated frames to PNGs.

## Docs

- https://thermion.dev/viewer/#play-a-gltf-animation — animations, morph targets, bones
