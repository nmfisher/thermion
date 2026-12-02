---
name: thermion-getting-started
description: >
  Set up and render a first 3D scene with Thermion, on Flutter or pure Dart.
  Covers ViewerWidget, ThermionWidget.create, and headless FFIFilamentApp,
  loading a glTF model with image-based lighting and
  a skybox, adding a sun light, positioning the camera, enabling post-processing,
  and disposing the viewer. Use when starting a Thermion project, creating a
  viewer, wiring ThermionWidget, or setting up a headless/offscreen renderer.
  Triggers: thermion setup, first scene, create viewer, ThermionViewer,
  ViewerWidget, ThermionWidget, createViewer, FilamentApp, headless viewer,
  hello world 3d, thermion flutter, thermion dart.
---

A `ThermionViewer` ties together a scene, a camera, and a view. For
low-level engine operations, use its `viewer.app` (`FilamentApp`).

## Flutter — high level (`ViewerWidget`)

One widget does everything: creates a viewer, loads an asset, IBL + skybox,
a light, and orbit controls. Start here unless you need custom scene setup.

```dart
import 'package:flutter/material.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart';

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

## Flutter — custom scene setup

Use `ThermionWidget.create` to configure a viewer before its first frame.
It owns the viewer and handles the texture bootstrap required on Linux OpenGL:

```dart
import 'package:flutter/material.dart';
import 'package:thermion_flutter/thermion_flutter.dart';
import 'package:vector_math/vector_math_64.dart';

ThermionWidget.create(
  viewerFactory: () async {
    final viewer = await ThermionFlutterPlugin.createViewer();
    await viewer.loadIbl('assets/default_env_ibl.ktx');
    await viewer.loadSkybox('assets/default_env_skybox.ktx');
    final asset = await viewer.loadGltf('assets/cube.glb');
    await asset.transformToUnitCube();

    final camera = await viewer.getActiveCamera();
    await camera.lookAt(Vector3(0, 1, 10));
    await viewer.addDirectLight(
      DirectLight.sun(direction: Vector3(0, -1, -1)),
    );
    return viewer;
  },
)
```

Declare assets in `pubspec.yaml`:

```yaml
flutter:
  assets:
    - assets/
```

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
      // The default loader chokes on file:// — strip it and read from disk.
      final path = uri.replaceAll('file://', '');
      return io.File(path).readAsBytes();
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

The loader above accepts `file://` URIs and paths. The default native loader
accepts filesystem paths. Flutter uses its asset bundle for plain paths and
`asset://` URIs. Flutter's native plugin also accepts `file://`.

## Disposal

`ViewerWidget` and `ThermionWidget.create` dispose their viewers when
removed from the tree. If you supply an existing viewer with
`ThermionWidget(viewer: viewer)`, you own its disposal. Unmount the
rendering widget before awaiting `viewer.dispose()`.

## Gotchas

- Native Flutter viewers share an engine. Web Flutter viewers each get
  their own engine. Use `viewer.app` for operations on a specific viewer.
- **The default camera is at `(0, 0, 0)` looking down `-Z`** — a model loaded at
  the origin starts inside the camera. Always `lookAt` from a distance.
- Coordinates are right-handed, **+Y up, −Z into the screen**.
- Lit materials need a direct light or IBL.
- The first native build downloads prebuilt Filament binaries (cached after);
  `flutter clean` triggers a fresh download.

## References

- `references/flutter-viewerwidget.dart` — minimal complete Flutter app using
  the high-level widget.
- `references/dart-headless-minimal.dart` — minimal pure-Dart program that sets
  up a headless renderer and captures one frame to PNG.

## Docs

- https://thermion.dev/quickstart/ — ViewerWidget walkthrough
- https://thermion.dev/viewer/ — ThermionViewer in Flutter
- https://thermion.dev/build_configuration/#render-with-filamentapp — dropping down to FilamentApp
