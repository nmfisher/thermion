---
name: thermion-loading-gltf
description: >
  Load, inspect, instance, and clean up glTF/GLB models in Thermion. Covers
  loadGltf and loadGltfFromBuffer parameters (addToScene, initialInstances,
  releaseSourceData, requiredGeometryCapabilities, resourceUri), the ThermionAsset API
  (entity, child-entity queries, bounding boxes, transformToUnitCube,
  createInstance/getInstance for GPU instancing), scene add/remove, visibility
  layers, and destroyAsset/destroyAssets. Use when loading 3d models, spawning
  copies or instances, traversing an asset's entities, or freeing assets.
  Triggers: load gltf, load glb, load model, ThermionAsset, instances,
  gpu instancing, child entities, bounding box, unit cube, visibility layer,
  destroy asset, free asset, assimp, obj.
---

Everything in a Thermion scene is an **entity**; a loaded glTF becomes a
`ThermionAsset` whose root `entity` owns a subtree of child entities (meshes,
bones, lights). This skill covers loading that asset, querying it, instancing
it, and destroying it.

## Loading

```dart
final asset = await viewer.loadGltf('assets/scene.glb');
```

Key parameters:

```dart
final asset = await viewer.loadGltf(
  'assets/scene.gltf',
  addToScene: true,          // add renderables to the scene immediately
  initialInstances: 4,       // pre-allocate N GPU instances (>= 1)
  releaseSourceData: false,  // true: no further createInstance calls possible
  requiredGeometryCapabilities: const {},  // e.g. {SceneAssetGeometryCapability.barycentrics}:
                                           //   unwelded vertices with barycentrics, enabling
                                           //   wireframe swaps and flat shading.
  resourceUri: null,         // for .gltf: where relative resources live
                             //      (defaults to the .gltf file's own URI)
);
```

Flutter resolves plain paths and `asset://` through its asset bundle.
Native Flutter also accepts `file://`. Pure Dart uses filesystem paths by
default and follows your resource loader's URI support when you supply one.
For a `.gltf` with external buffers or textures, relative resources resolve
against the model's directory by default. Pass `resourceUri` to override it.

From an in-memory buffer:

```dart
final asset = await viewer.loadGltfFromBuffer(bytes);
```

For native OBJ or FBX imports, parse the model with
[`assimp_dart`](https://pub.dev/packages/assimp_dart) and upload the returned
mesh data with `viewer.createGeometry()`. See the repository's
`examples/dart/examples_lib/lib/src/load_via_assimp_io.dart` for the bridge.

## Querying the asset

```dart
final ThermionEntity root = asset.entity;

final names = await asset.getChildEntityNames();   // e.g. meshes by name
final child = await asset.getChildEntity('Wheel'); // lookup by name (nullable)
final children = await asset.getChildEntities();   // all child entities
final hasIt = await asset.containsChild(someEntity);

final Aabb3 bounds = await asset.getBoundingBox();
await asset.transformToUnitCube();                 // normalize to a 1x1x1 cube at the origin
```

`asset.transformToUnitCube()` uses child bounds if the root has no renderable
component. To normalize using known object-space bounds, call the transform
manager directly:

```dart
viewer.app.transformManager.transformToUnitCube(
  asset.entity, Aabb3.minMax(Vector3(-1, -1, -1), Vector3(1, 1, 1)),
);
```

## GPU instancing

Efficient copies of the same asset, driven by the GPU:

```dart
final asset = await viewer.loadGltf('assets/rock.glb', initialInstances: 100);
for (var i = 0; i < 100; i++) {
  final instance = await asset.getInstance(i);
  await instance.setTransform(Matrix4.translation(Vector3(i * 2.0, 0, 0)));
}
```

- `initialInstances` at load time is more efficient than creating instances
  later.
- Dynamic creation (only while `releaseSourceData` is false):
  `await asset.createInstance()`, then `asset.getInstanceCount()` /
  `asset.getInstances()`.
- With exactly one instance, the parent asset and its instance are
  interchangeable.

## Scene membership & visibility

```dart
await viewer.removeFromScene(asset); // hide but keep valid
await viewer.addToScene(asset);      // show again

// Layers: put entities on a non-default layer, then toggle that layer.
await asset.setVisibilityLayer(childEntity, VisibilityLayers.LAYER_1);
await viewer.setLayerVisibility(VisibilityLayers.LAYER_1, false);
```

## Cleanup

```dart
await viewer.destroyAsset(asset);  // destroys asset + instances
                                  // (NOT manually created material instances —
                                  // destroy those yourself)
await viewer.destroyAssets();      // destroys assets owned by this viewer
```

Discard entity handles from the destroyed assets and their instances. Lights
and cameras have separate cleanup APIs.

## Gotchas

- Default camera sits at the origin — a model at the origin is inside it.
  `camera.lookAt(Vector3(3, 3, 3))` after loading.
- `releaseSourceData: true` (at load or via `asset.releaseSourceData()`) frees
  the CPU-side glTF copy but permanently disables `createInstance`.
- Request `SceneAssetGeometryCapability.barycentrics` for wireframe and
  flat shading. It expands shared vertices to individual triangle corners.

## References

- `references/dart-instancing.dart` — complete pure-Dart program loading one
  cube as four GPU instances.
- `references/flutter-load-destroy.dart` — Flutter load/unload lifecycle with
  correct teardown order.

## Docs

- https://thermion.dev/viewer/#load-and-display-a-model — loading, entity queries, instancing, cleanup
