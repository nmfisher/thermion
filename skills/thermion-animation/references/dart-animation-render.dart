// Pure-Dart headless example: render an animated glTF frame-by-frame to PNGs,
// using an absolute animationManager.update timestamp for each frame.
//
// Run with:  dart run dart-animation-render.dart [assets_dir] [frames]
// (defaults: assets_dir=examples/assets, frames=10)
//
// Adapted from examples/dart/cli_headless/bin/render_demo.dart in the thermion
// repository.

import 'dart:io' as io;

import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

Future<void> main(List<String> argv) async {
  final assetsDir = argv.isNotEmpty ? argv.first : 'examples/assets';
  final frameCount = argv.length > 1 ? int.parse(argv[1]) : 10;
  const fps = 30;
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
  await camera.lookAt(Vector3(4, 3, 4), focus: Vector3(0, 0, 0));

  await viewer.loadIbl(assetPath('default_env_ibl.ktx'));
  await viewer.addDirectLight(DirectLight.sun(direction: Vector3(0, -1, -1)));

  final root = await viewer.loadGltf(assetPath('cube_with_morph_targets.glb'));
  final asset = await root.getInstance(0);
  if (app.animationManager.getGltfAnimationCount(asset) == 0) {
    throw StateError('Expected a glTF animation clip');
  }
  await app.animationManager.addGltfAnimationComponent(asset);

  final clipNames = await asset.getGltfAnimationNames();
  print('Clips: $clipNames');
  final duration = await asset.getGltfAnimationDuration(0);
  print('Clip 0 duration: ${duration.toStringAsFixed(2)}s');

  // playGltfAnimation + update is the right tool for continuous playback.
  // (setGltfAnimationTime is also safe for morph clips — render-thread
  // dispatched — but is meant for scrubbing to an exact time.)
  await asset.playGltfAnimation(0, loop: true, speed: 1.0);

  // Offline capture uses an absolute clock. Zero is the unset start time.
  final outDir = io.Directory('anim_frames')..createSync(recursive: true);
  for (var i = 0; i < frameCount; i++) {
    final clockNanos = 1 + (i * 1e9 / fps).round();
    await app.animationManager.update(clockNanos);

    final result = await app.capture(
      swapChain,
      view: viewer.view,
      pixelDataFormat: PixelDataFormat.RGBA,
      pixelDataType: PixelDataType.FLOAT,
    );
    final png = await pixelBufferToPng(result.first.$2, width, height,
        hasAlpha: true, isFloat: true);
    await io.File('${outDir.path}/frame_${i.toString().padLeft(4, '0')}.png')
        .writeAsBytes(png);
  }
  print('Wrote $frameCount frames to ${outDir.path}');

  io.exit(0);
}
