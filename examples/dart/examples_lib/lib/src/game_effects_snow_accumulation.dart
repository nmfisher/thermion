import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_shared.dart';

/// Wind-driven powder and frost accumulate on the exposed ledges of a helmet.
Future<void> setupSnowAccumulation(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  await camera.setLensProjection(
    near: 0.1,
    far: 100,
    aspect: viewport.width / viewport.height,
    focalLength: 32,
  );
  await camera.lookAt(Vector3(1.65, 0.95, 2.15), focus: Vector3(0, 0.02, 0));
  // Leave headroom for the glints on the sunlit side of the snow.
  await viewer.loadIbl('$assetsDir/default_env_ibl.ktx', intensity: 2400);
  await setDarkSkybox(viewer);
  await enableVfxPost(viewer, bloomStrength: 0.08);
  await viewer.setAntiAliasing(false, true, false);
  await viewer.setShadowsEnabled(true);

  final asset =
      await viewer.loadGltf('$assetsDir/FlightHelmet/FlightHelmet.gltf');
  await asset.transformToUnitCube();
  final snow = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: 'snow_accumulation',
  );
  await snow.setParameterFloat('time', 2.6);
  await snow.setParameterFloat('accumulation', 0.72);
  await asset.setMaterialInstanceForAll(snow);
  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(0.55, -0.68, -0.45),
      color: const LinearColor(1.0, 0.91, 0.78),
      intensity: 10500,
      castShadows: true,
    ),
  );
  await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(1.5, 1.2, -1.5),
      color: const LinearColor(0.30, 0.62, 1.0),
      intensity: 135000,
      falloffRadius: 5.0,
    ),
  );
  effectAnimators.add((t) async {
    // Full bare-helmet -> deep winter snowdrift progression over a 5s cycle.
    final phase = (t + 0.9) % 5.0;
    final amount = phase < 3.6
        ? (0.04 + (phase / 3.6) * 0.94)
        : (0.98 - ((phase - 3.6) / 1.4) * 0.94);
    await snow.setParameterFloat('time', t);
    await snow.setParameterFloat('accumulation', amount);
  });
}
