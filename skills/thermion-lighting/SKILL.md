---
name: thermion-lighting
description: >
  Light a Thermion scene: direct lights (sun/directional, point, spot) plus
  image-based lighting and backgrounds. Covers DirectLight.sun/.point/.spot
  construction, addDirectLight/removeLight, moving lights, the LightManager
  (color, Kelvin color temperature, intensity units per light type, falloff,
  spot cone angles, sun radius and halo), IBL via loadIbl (intensity, rotation),
  skyboxes (loadSkybox, solid color, background images), and the standard
  IBL+skybox+sun combination. Use when a scene is black, too dark, needs a
  sun/lamp/highlight, or when setting up environment lighting or backgrounds.
  Triggers: light, lighting, sun, directional light, point light, spot light,
  ibl, image based lighting, environment map, skybox, ambient, intensity,
  lux, lumens, candela, color temperature, kelvin, falloff, highlight,
  background color, background image, hdri.
---

For lit surfaces start with an image-based light and one directional key.
The visible skybox and the lighting environment are separate resources.

```dart
await viewer.loadIbl('assets/default_env_ibl.ktx');
await viewer.loadSkybox('assets/default_env_skybox.ktx');
await viewer.addDirectLight(DirectLight.sun(direction: Vector3(0, -1, -1)));
```

## Direct lights

Build a `DirectLight` with a named constructor, add it with `addDirectLight`,
which returns the light's entity handle:

```dart
// Sun / directional — direction is a normalized vector, NOT a position.
final sunEntity = await viewer.addDirectLight(
  DirectLight.sun(
    direction: Vector3(-0.5, -1, -0.3),
    intensity: 100000,          // lux (default)
    castShadows: true,          // default true for sun
    colorTemperature: 6500,     // Kelvin; alternative to color:
    // color: LinearColor(1.0, 0.9, 0.8),
    sunAngularRadius: 0.545,    // degrees; bigger = softer shadows
  ),
);

// Point — has a world position and falloff.
await viewer.addDirectLight(DirectLight.point(
  position: Vector3(3.5, 2.5, 2.0),
  intensity: 90000,             // lumens
  falloffRadius: 8.0,           // world units
  color: LinearColor(1.0, 0.82, 0.55),
));

// Spot — position + direction + cone.
await viewer.addDirectLight(DirectLight.spot(
  position: Vector3(0, 4, 0),
  direction: Vector3(0, -1, 0),
  intensity: 100000,            // candela
  spotLightConeInner: pi / 8,   // radians
  spotLightConeOuter: pi / 4,   // radians
  falloffRadius: 10.0,
));
```

Removal:

```dart
await viewer.removeLight(lightEntity); // one light
await viewer.destroyLights();          // all direct lights
```

## Moving / mutating lights

Viewer-level (async):

```dart
await viewer.setLightPosition(lightEntity, 1.0, 2.0, 3.0);
await viewer.setLightDirection(lightEntity, Vector3(0, -1, 0));
```

Everything else goes through the light manager. Its setters are
**synchronous** (the exceptions — `setShadowCaster`, `setShadowOptions` — are
async and covered in the shadows skill):

```dart
final lm = viewer.app.lightManager;

lm.setColor(lightEntity, 1.0, 0.9, 0.8);          // linear [0, 1]
lm.setColorTemperature(lightEntity, 6500);         // Kelvin
lm.setIntensity(lightEntity, 120000);              // units per light type
lm.setIntensityCandela(lightEntity, 50000);        // spot: candela explicitly
lm.setIntensityWatts(lightEntity, 60, 0.8);        // watts + efficacy
lm.setFalloff(lightEntity, 8.0);                   // point/spot
lm.setSpotLightCone(lightEntity, pi / 8, pi / 4);  // radians
lm.setSunAngularRadius(lightEntity, 0.545);        // degrees
lm.setSunHaloSize(lightEntity, 10.0);
lm.setSunHaloFalloff(lightEntity, 80.0);

final pos = lm.getPosition(lightEntity);
final dir = lm.getDirection(lightEntity);
```

Intensity units by light type (Filament convention):

| Type | Unit | Default in `DirectLight` |
|---|---|---|
| Sun / directional | lux | 100000 |
| Point | lumens | 100000 |
| Spot | candela | 100000 |

## Light for shape and finish

- Lock camera exposure. With only the IBL visible, rotate it until a wide
  bright band describes the subject's curvature. Polished metal needs
  contrast in its reflections. A uniform white environment hides roughness.
- Add a grazing key from above and to the side. Keep its shadow direction
  consistent with the environment. Reduce ambient intensity if the shadow
  disappears. Keep a darker side for shape. Add a weaker fill or back rim
  only where the silhouette merges into the background.
- Check a gray diffuse sphere and a roughness sweep in the same lighting.
  Inspect saturated paint for clipping. Bloom can hide flat highlights.
- Restrict local light falloff to the useful volume. Start with one shadow
  caster. Compare a cheaper rig at the same exposure before shipping on mobile.

## IBL (image-based lighting)

An IBL is precomputed ambient/reflection lighting, usually generated from an
HDRI with Filament's `cmgen` (produces `_ibl.ktx` + `_skybox.ktx` pairs):

```dart
await viewer.loadIbl('assets/env_ibl.ktx', intensity: 30000); // default 30000
await viewer.loadIblFromTexture(texture, reflectionsTexture: reflections);

await viewer.rotateIbl(Matrix3.rotationY(pi / 4)); // rotate environment
await viewer.removeIbl();                          // destroy: true by default
```

Only **one** IBL is active at a time — `loadIbl` replaces the existing one.

## Skybox & backgrounds

```dart
await viewer.loadSkybox('assets/env_skybox.ktx');  // .ktx cubemap

// Solid color skybox instead:
final skybox = await viewer.setBackgroundColor(0.1, 0.2, 0.4, 1.0);
// ... mutable later:
await skybox.setColor(1.0, 0.0, 0.0, 1.0);

// Background image behind everything (even behind the skybox):
await viewer.setBackgroundImage('assets/bg.png', fillHeight: true);
await viewer.clearBackgroundImage();

final current = await viewer.getSkybox();
final removed = await viewer.removeSkybox(); // detaches; caller destroys it
```

Gotcha: `removeSkybox` detaches but does **not** destroy — you own the returned
`Skybox` (and its texture) after removal.

## Gotchas

- Very dark lit objects need a light or IBL. Unlit surfaces ignore them.
- Background images need the `image` helper enabled in the build.
- Sun `direction` points where the light travels (typically downward); it is a
  direction, not a location. Point/spot lights use `position`.
- `color` and `colorTemperature` are alternatives — set one, not both.
- `sunAngularRadius` is in **degrees**; `spotLightConeInner/Outer` are in
  **radians**.
- IBL is replaced (not stacked) by a subsequent `loadIbl`.
- Call synchronous `LightManager` setters directly. Await `setShadowCaster`,
  `setShadowOptions` and the viewer methods returning futures.

## References

- `references/dart-lighting.dart` — complete pure-Dart program: IBL + skybox +
  sun plus a three-point (key/fill/rim) setup of colored point lights.

## Docs

- https://thermion.dev/lighting/ — dedicated lighting page (direct lights,
  light manager, IBL, skybox/backgrounds)
- https://thermion.dev/viewer/ — lighting section of the viewer walkthrough
