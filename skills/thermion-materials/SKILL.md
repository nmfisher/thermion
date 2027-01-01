---
name: thermion-materials
description: >
  Build, debug and tune Thermion surfaces in Dart or Flutter with Filament
  materials, matc, filamat, glTF PBR, custom shaders, texture uploads, alpha,
  emissive, flat shading and wireframe. Use for realistic paint, wet surfaces,
  water, ice, wax, ferrofluid, cloaking, clouds, flickering detail, missing
  parameters, black materials or shader performance on desktop, mobile and web.
---

## Choose the surface

1. Keep a glTF material for authored textures and UV transforms. To edit one primitive use
   `await asset.getMaterialInstanceAt(entity: meshEntity, index: 0)`. The root may be empty.
2. Use `createUbershaderMaterial` for standard PBR. Use `createUnlitMaterialInstance()`
   for graphics that ignore lighting. Choose texture flags, alpha mode and double-sidedness
   at creation. Keep the glTF feature enabled for the ubershader. Separate clear coat
   from the transmission/volume/sheen/IOR family in the bundled provider.
3. Use a custom `.mat` for special response, deformation or procedural detail.
   Read [the effect recipes](references/shader-recipes.md) for eight implementations,
   cheaper versions and tests. Start with [layered_paint.mat](references/layered_paint.mat)
   and [its Dart renderer](references/dart-layered-paint.dart) for a complete A/B test.

Use the same lens, exposure and IBL while iterating. Include a broad bright reflection
and a dark region in the environment so roughness is legible. Check a curved surface,
a flat patch and the final asset in motion. A skybox alone supplies no indirect light.

## Standard PBR

```dart
final mat = await viewer.app.createUbershaderMaterial();
await mat.setBaseColorFactor(0.85, 0.5, 0.2, 1.0);
await mat.setMetallicFactor(1.0);
await mat.setRoughnessFactor(0.25);
final saved = await asset.getMaterialInstancesAsMap();
await asset.setMaterialInstanceAt(mat.materialInstance,
    entity: meshEntity, primitiveIndex: 0);
// When restoring, keep the saved instances alive until this completes.
await asset.setMaterialInstancesFromMap(saved);
```

Factors use linear values. Convert display swatches once. Use metallic near 0 for
dielectrics, near 1 for exposed metals. Reserve intermediate values for mixtures.
A rough metal still reflects. For transparency choose `AlphaMode.BLEND` at creation,
test draw order from both sides and prefer opaque or masked surfaces where possible.

`createUbershaderMaterialInstance` returns a raw instance. Use `metallicFactor`,
`roughnessFactor` and `baseColorFactor` on the matching gltfio material. Emission
has two parameters in the lit ubershader: a float3 `emissiveFactor` and a separate
scalar `emissiveStrength`. The typed wrapper maps them correctly:

```dart
await mat.setEmissiveFactor(0.8, 0.12, 0.02);       // colour only
await mat.setEmissiveFactor(0.8, 0.12, 0.02, 2.0);  // + strength
await mat.setEmissiveStrength(2.0);                  // strength alone
```

On the raw instance, keep the types exact. A float4 written to `emissiveFactor`
is not rejected by Filament and corrupts the neighbouring uniform:

```dart
final mi = mat.materialInstance;
await mi.setParameterFloat3('emissiveFactor', 0.8, 0.12, 0.02);
await mi.setParameterFloat('emissiveStrength', 2.0);
```

Emission brightens the surface. Use a real light for illumination of neighbors.
Check exposure and bloom threshold separately if a halo is missing.
If Filament logs unset samplers, identify the material and its selected variant
before assigning anything. A default glTF material can report unused coat maps.
Check expected textures and UV streams on the actual draw. Avoid writing dummy
values to arbitrary parameter names to silence a warning.

## Upload a color texture

For a decoded opaque RGB image with UV0 on the mesh, this path uploads level zero.
`createTexture` alone only allocates storage.

```dart
final app = viewer.app;
final albedo = await LinearImage.decodeToTexture(pngBytes, app: app);
final sampler = await app.createTextureSampler();
final textured = await app.createUbershaderMaterial(
    hasBaseColorTexture: true, baseColorUV: 0);
await textured.setBaseColorFactor(1, 1, 1, 1);
await textured.setBaseColorTexture(albedo, sampler);
await asset.setMaterialInstanceForAll(textured.materialInstance);
```

- The helper owns the temporary image. Its default RGB32F is expensive. For production
  choose a supported compact format or prefiltered KTX2. Keep normal and packed
  occlusion/roughness/metallic maps linear: pass `srgb: false` to
  `LinearImage.decodeToTexture` (or `FilamentApp.decodeImage`) so the decoder
  does not apply the sRGB-to-linear curve.
- For compact 8-bit uploads match `requireAlpha: true`, `TextureFormat.RGBA8`
  (linear) or `TextureFormat.SRGB8_A8` (sRGB), `PixelDataFormat.RGBA` and
  `PixelDataType.UBYTE`.
- For RGBA floats match `requireAlpha: true`, `TextureFormat.RGBA32F`,
  `PixelDataFormat.RGBA` and `PixelDataType.FLOAT`. Match the decoder's channel count.
- For a mip-capable format pass `levels: max(width, height).bitLength` for a full chain,
  call `await albedo.generateMipmaps()` and select `TextureMinFilter.LINEAR_MIPMAP_LINEAR`.
  With manual allocation include `TEXTURE_USAGE_GEN_MIPMAPPABLE`, sample and upload
  flags. Missing mip usage can panic on WebGL. The sampler defaults to clamp.
- Restore or destroy users first. Destroy owned instances, then `await albedo.destroy()`
  and `await sampler.dispose()`. Keep shared textures alive until the last user releases them.

## Compile and bind custom materials

Read `filamentVersion` from the resolved `thermion_dart` package. Use that release's
`matc`. Compare `matc --version` with `viewer.app.materialVersion` for the format
number. Matching numbers alone do not guarantee the backend or required variants.
Recompile on upgrades. In the Thermion checkout run `make materials` at the root
for `examples/assets`. Compile this standalone skill separately.

Copy both paint files to a package with `thermion_dart`, put the matching compiler
on PATH, and supply a Filament KTX IBL such as `examples/assets/materials_studio_ibl.ktx`.
Use the WebGPU-capable tool build for the following command. Select only the APIs
you ship if using a smaller tool build.

```sh
matc -p all -a opengl -a metal -a vulkan -a webgpu -o layered_paint.filamat layered_paint.mat
dart run dart-layered-paint.dart layered_paint.filamat materials_studio_ibl.ktx
```

Compare `paint-0.png` and `paint-1.png`. The small specks change while the broad
lacquer highlight stays continuous. In Flutter declare the compiled file under
`flutter.assets` in pubspec.yaml and load it via the viewer's resource loader.

```dart
final app = viewer.app;
final material = await app.createMaterial(
    await app.loadResource('assets/layered_paint.filamat'));
final paint = await material.createInstance();
await paint.setParameterFloat3('pigment', 0.012, 0.075, 0.48);
await paint.setParameterFloat('density', 45);
await paint.setParameterFloat('strength', 1);
final ball = await viewer.createGeometry(
    GeometryUtils.sphere(), materialInstances: [paint]);
```

- `await material.hasParameter(name)` checks presence only. Match case, scalar/vector
  width and type to `parameters`. Inspect `await paint.getRequiredAttributes()` before
  swapping. Lit normal maps need a valid tangent frame and the selected UVs.
- Share one Material per definition per engine, one instance per distinct parameter
  set. Editing a shared instance changes every user. Avoid per-frame compilation.
  `variantFilter` strips variants. Retain skinning, shadow and light paths you use.
- `compileMaterialSource` and `compileMaterialPackage` require `runtime_materials: true`
  under `hooks.user_defines.thermion_dart`. This increases binary size. The web
  runtime compiler targets WebGL. Precompile WebGPU packages offline.
- On teardown stop updates, `await viewer.destroyAsset(ball)`, `await paint.destroy()`,
  then `await material.destroy()`. Leave asset-owned original materials to their owner.

## Geometry-dependent effects

For [the wireframe and PBR example](references/dart-materials.dart), enable
`hooks.user_defines.thermion_dart.materials.wireframe: true` in the native app pubspec.
On web include `wireframe` in the engine's helper material set.

```dart
final mesh = await viewer.loadGltf('assets/part.glb',
    requiredGeometryCapabilities: const {SceneAssetGeometryCapability.barycentrics});
final wire = await viewer.app.createWireframeMaterialInstance();
await wire.setEdgeColor(0.3, 0.9, 0.3, 1.0);
await wire.setFaceColor(0.05, 0.15, 0.05, 1.0);
await wire.setEdgeWidth(1.0);
await mesh.setMaterialInstanceForAll(wire.materialInstance);
```

For `setFlatShading(true)` request `SceneAssetGeometryCapability.uniqueTriangleCorners`
and check `asset.supportsFlatShading`. Splitting indexed vertices can be expensive.
Ordinary PBR swaps and silhouette highlights do not require barycentrics.
