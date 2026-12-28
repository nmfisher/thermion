import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_shared.dart';

/// Swells bend into the shallows. The foam and damp sand follow the same
/// moving waterline, so no scene-depth texture is needed.
Future<void> setupShoreWaves(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  await camera.setLensProjection(
    near: 0.1,
    far: 100.0,
    aspect: viewport.width / viewport.height,
    focalLength: 28.0,
  );
  await camera.lookAt(Vector3(3.15, 5.7, -3.5), focus: Vector3(0, 0, 0.5));

  await setDarkSkybox(viewer);
  await viewer.setAntiAliasing(false, true, false);
  await viewer.view.setDithering(true);
  await enableVfxPost(viewer, bloomStrength: 0.08);

  // Both grids extend along the coast to fill the oblique widescreen view.
  final sand = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: "sand",
  );
  // Unlit opaque colors are strongly lifted by the headless exposure path;
  // keep the source dark so the rendered beach remains warm tan, not white.
  await sand.setParameterFloat4("sandColor", 0.165, 0.096, 0.045, 1.0);
  await sand.setParameterFloat("time", 2.0);
  final beach = await viewer.createGeometry(
    subdividedPlane(
        width: 30.0, depth: 16.0, subdivisionsX: 144, subdivisionsZ: 96),
    materialInstances: [sand],
  );
  await beach.setTransform(Matrix4.translation(Vector3(0, -0.05, 8.2)));

  final water = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: "shore_waves",
  );
  await water.setParameterFloat4("deepColor", 0.001, 0.018, 0.049, 1.0);
  await water.setParameterFloat4("shallowColor", 0.008, 0.134, 0.121, 1.0);
  await water.setParameterFloat4("skyColor", 0.18, 0.30, 0.45, 1.0);
  await water.setParameterFloat4("foamColor", 0.62, 0.75, 0.82, 1.0);
  await water.setParameterFloat3("sunDirection", 0.62, -0.60, -0.47);
  await water.setParameterFloat("time", 2.0);
  await water.setParameterFloat("waveHeight", 0.24);
  await water.setParameterFloat("waveFrequency", 1.35);
  await water.setParameterFloat("waveSpeed", 1.5);
  await water.setParameterFloat("foamAmount", 1.0);
  await water.setParameterFloat("detailStrength", 0.78);

  final surface = await viewer.createGeometry(
    subdividedPlane(
        width: 30.0, depth: 18.0, subdivisionsX: 250, subdivisionsZ: 180),
    materialInstances: [water],
  );
  await surface.setTransform(Matrix4.identity());

  effectAnimators.add((t) async {
    await water.setParameterFloat("time", t);
    // The sand's swash line is phase-locked to the water's breaker pulse.
    await sand.setParameterFloat("time", t);
  });
}
