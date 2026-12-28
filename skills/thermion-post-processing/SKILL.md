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

Set the view state explicitly. Enable post-processing for tone mapping,
grading, bloom and post AA. Start with a neutral baseline and add one pass
at a time. Compare identical poses and exposure. `FilamentApp.createView()`
starts with `BlendMode.transparent` and bloom, shadows, stencil, dithering
and all three AA flags disabled.

```dart
await viewer.setPostProcessing(true);
```

## Anti-aliasing

```dart
await viewer.setAntiAliasing(msaa, fxaa, taa);
// e.g. FXAA only — the common lightweight choice:
await viewer.setAntiAliasing(false, true, false);
```

Use FXAA as a lightweight baseline. MSAA treats coverage on polygon edges
and increases render-target cost. The multithreaded Windows viewer rejects
MSAA. TAA needs coherent frame history. Test thin details, foliage, camera
cuts and trails behind animated objects. Filter noisy shader detail with
mips or derivatives before adding samples. For stills use a deterministic
warm-up or disable temporal accumulation.

## Bloom

`setBloom` is deprecated. It resets other bloom options. With thresholding
enabled, only sufficiently bright HDR pixels contribute after exposure.
Inspect exposure and emissive intensity before increasing strength. To soften
the entire image try disabling the threshold at low strength. To change one
setting preserve the rest with `copyWith`.

```dart
await viewer.setBloomOptions(BloomOptions(
  enabled: true,
  strength: 0.1,
  threshold: false, // bloom from content below the 1.0 level (a soft "develop" lift)
  blendMode: BloomBlendMode.add,
));
final current = await viewer.getBloomOptions();
await viewer.setBloomOptions(current.copyWith(strength: 0.2)); // tweak, keep the rest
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

- Tune the light and exposure before grading. Keep a neutral reference in
  frame and check for clipped highlights and crushed dark colors. Excessive
  bloom obscures material roughness and silhouettes.
- AO can double-darken baked crevices. Match its radius to scene scale,
  check grazing silhouettes for halos and compare GPU time with AO disabled.
- Builder and tone mapper are **disposable**: dispose both after `build()`;
  the built `ColorGrading` is yours to detach (`setColorGrading(null)`) and
  dispose when replacing.
- `setAntiAliasing` is a three-flag tuple `(msaa, fxaa, taa)`.
- `setBloom` only sets `enabled`/`strength` and resets the rest (threshold on
  at 1.0 after exposure); use `setBloomOptions`/`getBloomOptions` when the
  other fields matter.
- Grading quality: use `QualityLevel.HIGH` for stills, lower for mobile.
- Fog with `fogColorFromIbl: true` ignores `linearColor`.
- Sampling an offscreen `RenderTarget`'s hardware `DEPTH32F` attachment only
  receives scene depth with `setPostProcessing(false)`, `BlendMode.opaque`,
  and MSAA disabled (`1x`). Under `BlendMode.transparent` (the `createView`
  default) or MSAA, Filament blits only color to the target and leaves the
  external depth attachment zeroed—render linear depth to a separate `R32F`
  color pass when MSAA or translucent compositing is needed.

## References

- `references/dart-post-processing.dart` — complete pure-Dart program with
  FXAA, bloom, ACES tone-mapped warm grading, and fog.

## Docs

- https://thermion.dev/materials/ and the bundled reference; Filament's docs
  cover the underlying model: https://google.github.io/filament/Filament.html
