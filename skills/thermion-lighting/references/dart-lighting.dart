// Pure-Dart headless example: IBL + skybox + sun, plus a three-point
// (key/fill/rim) setup of colored point lights.
//
// Run with:  dart run dart-lighting.dart [assets_dir]
// (default assets_dir=examples/assets)
//
// Adapted from examples/dart/examples_lib (lighting_setup) and
// examples/dart/cli_headless (point-light rig) in the thermion repository.

import 'dart:io' as io;

import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

Future<void> main(List<String> argv) async {
  final assetsDir = argv.isNotEmpty ? argv.first : 'examples/assets';
  const width = 512, height = 512;
  String assetPath(String rel) => '$assetsDir/$rel';

  await FFIFilamentApp.create(
    config: FFIFilamentConfig(
      loadResource: (path) => io.File(path).readAsBytes(),
    ),
  );
  final app = FilamentApp.instance!;
  final swapChain = await app.createHeadlessSwapChain(width, height);
  final viewer = ThermionViewerFFI(app: app as FFIFilamentApp);
  await viewer.initialized;
  await app.renderManager.attach(viewer.view, swapChain);
  await viewer.setViewport(width, height);

  final camera = await viewer.getActiveCamera();
  await camera.setLensProjection(
      near: 0.1, far: 100.0, aspect: 1.0, focalLength: 28.0);
  await camera.lookAt(Vector3(0.0, 0.5, 3.4), focus: Vector3(0, 0, 0));

  // A curved dielectric makes the direction and size of each highlight visible.
  await camera.setExposure(5.6, 1 / 125, 100);
  await viewer.setPostProcessing(true);
  await viewer.setAntiAliasing(false, true, false);
  final ceramic = await app.createUbershaderMaterial();
  await ceramic.setMetallicFactor(0);
  await ceramic.setRoughnessFactor(0.32);
  await ceramic.setBaseColorFactor(0.56, 0.56, 0.56, 1);
  await viewer.createGeometry(
    GeometryUtils.sphere(latitudeBands: 64, longitudeBands: 96),
    materialInstances: [ceramic.materialInstance],
  );

  // Environment: IBL (ambient/reflection lighting) + visible skybox from the
  // same HDRI.
  await viewer.loadIbl(assetPath('default_env_ibl.ktx'), intensity: 800);
  await viewer.loadSkybox(assetPath('default_env_skybox.ktx'));

  // A directional sun.
  await viewer.addDirectLight(
      DirectLight.sun(intensity: 500, direction: Vector3(0, -1, 0)));

  // Three-point rig: warm key, cool fill, white rim. Intensity for point
  // lights is luminous flux in lumens; falloffRadius is world units.
  await viewer.addDirectLight(DirectLight.point(
    position: Vector3(2.4, 1.8, 2.1),
    color: LinearColor(1.0, 0.53, 0.22),
    intensity: 240000,
    falloffRadius: 8.0,
  ));
  await viewer.addDirectLight(DirectLight.point(
    position: Vector3(-2.2, 0.4, 2.0),
    color: LinearColor(0.18, 0.48, 1.0),
    intensity: 130000,
    falloffRadius: 8.0,
  ));
  await viewer.addDirectLight(DirectLight.point(
    position: Vector3(-1.4, 1.6, -1.5),
    color: LinearColor(1.0, 1.0, 1.0),
    intensity: 190000,
    falloffRadius: 8.0,
  ));

  // Capture a frame.
  final result = await app.capture(
    swapChain,
    view: viewer.view,
    pixelDataFormat: PixelDataFormat.RGBA,
    pixelDataType: PixelDataType.FLOAT,
  );
  final png = await pixelBufferToPng(result.first.$2, width, height,
      hasAlpha: true, isFloat: true);
  await io.File('lighting.png').writeAsBytes(png);
  print('Wrote lighting.png');

  io.exit(0);
}
