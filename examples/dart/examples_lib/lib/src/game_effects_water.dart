import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

/// The sky and the five-wave Gerstner surface share a low sun. Horizontal
/// compression drives whitecaps and the crests transmit blue-green light.
Future<void> setupWater(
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
  final focus = Vector3(0, .92, 0);
  effectCameraControls = EffectCameraControls(focus: focus);
  await camera.lookAt(Vector3(0, 1.95, 5.0), focus: focus);

  await viewer.setAntiAliasing(false, true, false);
  await viewer.view.setDithering(true);
  await enableVfxPost(viewer, bloomStrength: 0.10);

  final water = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: "water",
  );
  final sky = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: "ocean_sky",
  );
  for (final material in [sky, water]) {
    await material.setParameterFloat4("skyColor", 0.22, 0.33, 0.48, 1.0);
    await material.setParameterFloat3("sunDirection", 0.20, -0.079, 1.0);
    await material.setParameterFloat("time", 1.7);
  }
  final dome = await viewer.createGeometry(
    GeometryUtils.sphere(latitudeBands: 24, longitudeBands: 48),
    materialInstances: [sky],
  );
  await dome.setTransform(Matrix4.diagonal3(Vector3.all(80)));
  await dome.setCastShadows(false);
  await dome.setReceiveShadows(false);

  await water.setParameterFloat4("deepColor", 0.001, 0.009, 0.026, 1.0);
  await water.setParameterFloat4("foamColor", 0.94, 0.98, 1.0, 1.0);
  await environmentSlider(water, 'waveHeight', 'Wave height', .27, 0, .38);
  await water.setParameterFloat("waveFrequency", 1.12);
  await water.setParameterFloat("waveSpeed", 1.6);
  await environmentSlider(water, 'foamAmount', 'Whitecaps', .8, 0, 1.5);
  await water.setParameterFloat("specularPower", 630.0);
  await water.setParameterFloat("specularIntensity", 4.0);
  await environmentSlider(water, 'detailStrength', 'Wind ripples', .76, 0, 1.4);
  await water.setParameterFloat("sssStrength", 0.9);

  final surface = await viewer.createGeometry(
    subdividedPlane(
        width: 24.0, depth: 24.0, subdivisionsX: 240, subdivisionsZ: 240),
    materialInstances: [water],
  );
  await surface.setTransform(Matrix4.translation(Vector3(0, 0, 0)));

  effectAnimators.add((t) async {
    await water.setParameterFloat("time", t);
    await sky.setParameterFloat("time", t);
  });
}
