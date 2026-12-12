---
name: thermion-post-processing
description: >
  Enable and configure post-processing in Thermion: the post-processing toggle,
  anti-aliasing (MSAA, FXAA, TAA), bloom, color grading with tone mappers
  (ACES, filmic, AgX, pbrNeutral) plus exposure/white balance/contrast/
  saturation/vibrance, fog, and ambient occlusion (SAO/GTAO). Use for tone
  mapping, glow, jagged edges, washed-out or flat colors, color correction,
  atmosphere/fog, or contact darkening in crevices. Triggers: post processing,
  postprocessing, anti aliasing, antialiasing, fxaa, msaa, taa, jagged edges,
  bloom, glow, tone mapping, tone mapper, aces, agx, filmic, color grading,
  color correction, exposure, white balance, contrast, saturation, vibrance,
  lut, fog, haze, ambient occlusion, sao, gtao.
---

Post-processing is enabled by default on a standard view and on
`ViewerWidget`. Use the toggle when configuring a pass explicitly:

```dart
await viewer.setPostProcessing(true);
```

## Anti-aliasing

```dart
await viewer.setAntiAliasing(false, true, false); // msaa, fxaa, taa
```

Set MSAA sample count or tune TAA on the view. The options are retained
when you toggle the corresponding technique with `setAntiAliasing`.

```dart
// MSAA example:
await viewer.view.setMultiSampleAntiAliasingOptions(
  const MultiSampleAntiAliasingOptions(sampleCount: 4),
);
await viewer.setAntiAliasing(true, false, false);

// TAA example:
await viewer.view.setTemporalAntiAliasingOptions(
  const TemporalAntiAliasingOptions(feedback: 0.12, sharpness: 0.1),
);
await viewer.setAntiAliasing(false, false, true);
```

## Bloom

```dart
await viewer.setBloom(true, 0.5); // enabled, strength
```

## Color grading & tone mapping

Grading is caller-owned: build with a builder chain, dispose the builder (and
tone mapper) after `build()`, and keep the grading attached for the view's
lifetime — or `setColorGrading(null)` + dispose when replacing it.

```dart
// Tone-mapped grading (ACES):
final builder = await viewer.view.createColorGradingBuilder();
final toneMapper = await ToneMapper.aces(viewer.app);
final grading = await builder
    .toneMapper(toneMapper)
    .quality(QualityLevel.HIGH)
    .exposure(1.2)
    .whiteBalance(0.3, 0.05) // temperature shift, tint
    .contrast(1.1)
    .saturation(1.1)
    .vibrance(1.2)
    .build();
await builder.dispose();
await toneMapper.dispose(); // grading holds a copy
await viewer.view.setColorGrading(grading);
```

Available tone mappers: `ToneMapper.aces`, `.acesLegacy`, `.filmic`,
`.pbrNeutral`, `.agx(app, look:)`, `.generic(...)`, `.displayRange`. If you
skip `toneMapper(...)`, the builder defaults to ACES (legacy).

Builder also supports `.nightAdaptation()`, `.channelMixer()`,
`.shadowsMidtonesHighlights()`, `.slopeOffsetPower()`, `.curves()`,
`.luminanceScaling()`, `.gamutMapping()`, `.dimensions()`/`.format()` for LUT
configuration.

## Fog

```dart
await viewer.view.setFogOptions(FogOptions(
  enabled: true,
  density: 0.1,
  distance: 0.0,
  cutOffDistance: double.infinity,
  maximumOpacity: 1.0,
  linearColor: Vector3(0.8, 0.85, 0.9),
  height: 0.0,
  heightFalloff: 1.0,
  fogColorFromIbl: false, // tint fog from the skybox instead of linearColor
));
```

## Ambient occlusion

```dart
await viewer.view.setAmbientOcclusionOptions(
  AmbientOcclusionOptions(enabled: true, radius: 0.3, intensity: 1.0),
);
```

(SAO/GTAO variants and full field list live on `AmbientOcclusionOptions` /
`View.setAmbientOcclusionOptions`.)

## Gotchas

- Keep post-processing enabled for bloom, grading, FXAA, and TAA.
- Builder and tone mapper are **disposable**: dispose both after `build()`;
  the built `ColorGrading` is yours to detach (`setColorGrading(null)`) and
  dispose when replacing.
- `setAntiAliasing` is a three-flag tuple `(msaa, fxaa, taa)`.
- Grading quality: use `QualityLevel.HIGH` for stills, lower for mobile.
- Fog with `fogColorFromIbl: true` ignores `linearColor`.

## References

- `references/dart-post-processing.dart` — complete pure-Dart program with
  FXAA, bloom, ACES tone-mapped warm grading, and fog.

## Docs

- https://google.github.io/filament/Filament.html — Filament's rendering model
