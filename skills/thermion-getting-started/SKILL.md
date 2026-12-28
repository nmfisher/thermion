---
name: thermion-getting-started
description: >
  Set up and render a first 3D scene with Thermion, on Flutter or pure Dart.
  Covers creating a ThermionViewer (ViewerWidget, ThermionFlutterPlugin.createViewer,
  or headless FFIFilamentApp), loading a glTF model with image-based lighting and
  a skybox, adding a sun light, positioning the camera, enabling post-processing,
  and disposing the viewer. Use when starting a Thermion project, creating a
  viewer, wiring ThermionWidget, or setting up a headless/offscreen renderer.
  Triggers: thermion setup, first scene, create viewer, ThermionViewer,
  ViewerWidget, ThermionWidget, createViewer, FilamentApp, headless viewer,
  hello world 3d, thermion flutter, thermion dart.
---

Resolve the app's dependencies first. For the bundled Flutter examples use
`flutter pub add thermion_flutter material_ui`. For a standalone Dart package
use `dart pub add thermion_dart`. Match the SDK constraints of the selected
release. In the Thermion checkout use the local packages when testing changes.
Check `filamentVersion` in the resolved Dart package before building shaders.

There is **no `ThermionController`** class. The central object is a
`ThermionViewer` (one Scene + Camera + View). Low-level engine access is
`viewer.app`, a `FilamentApp`.

## Flutter — high level (`ViewerWidget`)

One widget does everything: creates a viewer, loads an asset, IBL + skybox,
a light, and orbit controls. Start here unless you need custom scene setup.

```dart
import 'package:material_ui/material_ui.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

ViewerWidget(
  assetPath: 'assets/cube.glb',          // glTF/GLB to load
  skyboxPath: 'assets/default_env_skybox.ktx',
  iblPath: 'assets/default_env_ibl.ktx',
  directLight: DirectLight.sun(direction: Vector3(0, -1, -1)),
  transformToUnitCube: true,             // normalize model scale to a unit cube
  initialCameraPosition: Vector3(0, 0, 6),
  manipulatorType: ManipulatorType.ORBIT, // or FREE_FLIGHT, NONE
  onViewerAvailable: (viewer) async {
    // Optional: grab the ThermionViewer for further scene control.
  },
  onAssetLoaded: (viewer, asset) async {
    // Optional: called once the glTF is in the scene.
  },
)
```

## Flutter with custom scene setup

Use `ThermionWidget.create` when the widget owns the viewer. It coordinates the
context bootstrap required by Linux OpenGL and disposes the returned viewer on
removal. Handle failures before the factory returns.

```dart
ThermionWidget.create(viewerFactory: () async {
  final viewer = await ThermionFlutterPlugin.createViewer();
  try {
    await viewer.setPostProcessing(true);
    await viewer.loadIbl('assets/default_env_ibl.ktx');
    final asset = await viewer.loadGltf('assets/cube.glb');
    await asset.transformToUnitCube();
    final camera = await viewer.getActiveCamera();
    await camera.lookAt(Vector3(3, 2, 4), focus: Vector3.zero());
    return viewer;
  } catch (_) {
    await viewer.dispose();
    rethrow;
  }
})
```

List files or directories under `flutter.assets` in pubspec.yaml, including
nested directories with external glTF buffers and textures. Use asset-bundle
paths for packaged files. Enable only the helper materials needed by the app.
For example, a native build using wireframes and selection outlines needs

```yaml
hooks:
  user_defines:
    thermion_dart:
      materials:
        wireframe: true
        silhouette: true
        edge_outline: true
```

Other helper keys include `image`, `grid`, `gizmo`, `translation_axis`,
`bone_overlay`, `normal_color`, `sharp_edge`, `capture_uv`, `linear_depth`
and `unlit_fixed_size`. For a web build select matching artifacts, for example
`dart run thermion_dart:download_web -o web --materials wireframe,silhouette,edge_outline`.
Rebuild after changing the helper set. On a slim build verify
`viewer.app.supports(ThermionFeature.gltf)` before loading a model.

## Pure Dart — headless (no Flutter, no window)

Used for CLI rendering, server-side rendering, and tests. Rendering goes to an
offscreen swapchain you capture to pixels — see the `thermion-headless-capture`
skill for capture details.

```dart
import 'dart:io' as io;
import 'package:thermion_dart/thermion_dart.dart';
// FFIFilamentApp is not exported from the public barrel — import from src,
// exactly as the canonical examples do:
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

await FFIFilamentApp.create(
  config: FFIFilamentConfig(
    loadResource: (uri) async {
      final file = uri.startsWith('file:')
          ? io.File.fromUri(Uri.parse(uri)) : io.File(uri);
      return file.readAsBytes();
    },
  ),
);
final app = FilamentApp.instance!;
final swapChain = await app.createHeadlessSwapChain(width, height);

final viewer = ThermionViewerFFI(app: app as FFIFilamentApp);
await viewer.initialized;
await app.renderManager.attach(viewer.view, swapChain); // give rendering a target
await viewer.setViewport(width, height);

// ...same scene setup as above: loadIbl / loadSkybox / loadGltf / lookAt...
```

This loader accepts plain paths and absolute file URIs. The `src/` import
depends on the installed version. Check it when upgrading.

## Ownership and diagnostics

- `ThermionWidget(viewer: viewer)` borrows an existing viewer. Stop callbacks,
  remove the widget, wait for pending work and dispose that viewer once from
  its owner. Avoid creating engines in `build`. Use `viewer.app` for every
  related resource, especially with multiple views or web engines.
- Set a camera outside the model and look toward its center. Coordinates are
  right-handed, +Y up, with a default viewing direction of −Z.
- For a dark lit model verify IBL, direct light, normals, exposure and scale.
  Set post-processing and AA explicitly. Check geometry with an unlit material
  before debugging PBR. Check a zero-sized viewport and near/far clipping too.
- Await asynchronous scene changes in order. Some setters such as
  `viewer.app.setTargetFramerate(60)` are synchronous.

## Distinguish build failures

- A missing FFI symbol such as `View_setBloomOptionsJobThread` during viewer
  creation points to a mismatch between Dart bindings and the loaded engine.
  Check the package lockfile, local overrides and the actual native library
  or web artifacts. Rebuild with the matching revision and restart the process.
  Recompiling the scene's shader cannot supply a missing engine entry point.
- A `materials.<key>: true` error means a helper was left out of the build.
  Enable that key in the consuming app and rebuild. A `.filamat` format error
  calls for a version-matched `matc` and a package containing the active API.
- With Flutter, prefix the Thermion import or hide `Texture` and `View` from
  the UI import if a type name is ambiguous.

## References

- `references/flutter-viewerwidget.dart` — minimal complete Flutter app using
  the high-level widget.
- `references/dart-headless-minimal.dart` — minimal pure-Dart program that sets
  up a headless renderer and captures one frame to PNG.

## Docs

- https://thermion.dev/quickstart/ — ViewerWidget walkthrough
- https://thermion.dev/viewer/ — ThermionViewer in Flutter
- https://thermion.dev/filament-api/ — dropping down to FilamentApp
