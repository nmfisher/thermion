// Run inside a thermion_dart package with the compiled material and a KTX IBL.
// dart run dart-layered-paint.dart layered_paint.filamat materials_studio_ibl.ktx
import 'dart:io' as io;
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

Future<void> main(List<String> args) async {
  const size = 640;
  await FFIFilamentApp.create(
      config: FFIFilamentConfig(
    loadResource: (path) => io.File(path).readAsBytes(),
  ));
  final app = FilamentApp.instance! as FFIFilamentApp;
  final swap = await app.createHeadlessSwapChain(size, size);
  final viewer = ThermionViewerFFI(app: app);
  await viewer.initialized;
  await app.renderManager.attach(viewer.view, swap);
  await viewer.setViewport(size, size);
  final camera = await viewer.getActiveCamera();
  await camera.setLensProjection(
      near: 0.1, far: 20, aspect: 1, focalLength: 45);
  await camera.lookAt(Vector3(0, 0.6, 4.6), focus: Vector3.zero());
  await viewer.setPostProcessing(true);
  await viewer.loadIbl(args[1], intensity: 23500);
  await (await viewer.view.getScene()).setSkybox(
    await app.createColoredSkybox(r: 0.009, g: 0.012, b: 0.022, a: 1.0),
  );
  await viewer.addDirectLight(DirectLight.sun(
    direction: Vector3(0.65, -0.9, -0.38),
    intensity: 23000,
  ));

  final material =
      await app.createMaterial(await io.File(args[0]).readAsBytes());
  final paint = await material.createInstance();
  await paint.setParameterFloat3('pigment', 0.012, 0.075, 0.48);
  await paint.setParameterFloat('density', 45.0);
  final ball = await viewer.createGeometry(
    GeometryUtils.sphere(latitudeBands: 80, longitudeBands: 120),
    materialInstances: [paint],
  );

  // Same lights and camera. Change one uniform to inspect the flake contribution.
  for (final strength in [0.0, 1.0]) {
    await paint.setParameterFloat('strength', strength);
    final frame = await app.capture(swap,
        view: viewer.view,
        render: true,
        pixelDataFormat: PixelDataFormat.RGBA,
        pixelDataType: PixelDataType.FLOAT);
    final png = await pixelBufferToPng(frame.first.$2, size, size,
        hasAlpha: true, isFloat: true, linearToSrgb: true);
    await io.File('paint-${strength.toInt()}.png')
        .writeAsBytes(png, flush: true);
  }

  await viewer.destroyAsset(ball);
  await paint.destroy();
  await material.destroy();
  io.exit(0); // Standalone CLI only.
}
