import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_interaction_shared.dart';
import 'game_effects_shared.dart';

/// Active optical camouflage with real screen-space background refraction,
/// hexagonal metamaterial phase-transition sweep, and periodic glitch ripples
/// against an illuminated sci-fi security backdrop.
Future<void> setupInvisibilityCloak(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  final aspect = viewport.height > 0 ? viewport.width / viewport.height : 1.0;
  await camera.setLensProjection(
    near: 0.1,
    far: 100,
    aspect: aspect,
    focalLength: 32,
  );
  final focus = Vector3(0, -0.22, 0);
  effectCameraControls = EffectCameraControls(focus: focus);
  await camera.lookAt(Vector3(1.05, 0.25, 2.68) * math.max(1.0, 0.82 / aspect),
      focus: focus);
  await viewer.loadIbl('$assetsDir/materials_studio_ibl.ktx', intensity: 11500);
  await setDarkSkybox(viewer);
  await enableVfxPost(viewer, bloomStrength: 0.075);
  await viewer.setAntiAliasing(true, true, false);
  await viewer.setShadowsEnabled(false);

  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(-0.45, -0.68, -0.58),
      color: const LinearColor(0.88, 0.94, 1.0),
      intensity: 19000,
    ),
  );

  // Straight light strips make the background distortion easy to see.
  final wallMat = await viewer.app.createUbershaderMaterial();
  await wallMat.setBaseColorFactor(0.005, 0.009, 0.019, 1.0);
  await wallMat.setMetallicFactor(0.85);
  await wallMat.setRoughnessFactor(0.95);
  await effectBox(viewer, Vector3(0, 0.1, -1.35), Vector3(16, 10, 0.12),
      wallMat.materialInstance);

  final stripeCyan = await viewer.app.createUbershaderMaterial();
  await stripeCyan.setBaseColorFactor(0.01, 0.1, 0.25, 1.0);
  await stripeCyan.materialInstance
      .setParameterFloat3('emissiveFactor', 0.025, 0.52, 1.0);
  await stripeCyan.materialInstance
      .setParameterFloat('emissiveStrength', 0.075);
  final stripeAmber = await viewer.app.createUbershaderMaterial();
  await stripeAmber.setBaseColorFactor(0.2, 0.07, 0.01, 1.0);
  await stripeAmber.materialInstance
      .setParameterFloat3('emissiveFactor', 1.0, 0.26, 0.018);
  await stripeAmber.materialInstance
      .setParameterFloat('emissiveStrength', 0.075);

  for (var i = -8; i <= 6; i++) {
    final y = i * 0.18;
    final mat =
        i % 4 != 0 ? stripeCyan.materialInstance : stripeAmber.materialInstance;
    await effectBox(
      viewer,
      Vector3(-0.35, y, -1.26),
      Vector3(14, 0.014, 0.03),
      mat,
    );
  }
  final asset =
      await viewer.loadGltf('$assetsDir/FlightHelmet/FlightHelmet.gltf');
  await asset.transformToUnitCube();
  final cloak = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: 'invisibility_cloak',
  );
  await asset.setMaterialInstanceForAll(cloak);
  Future<void> animate(double t) async {
    final disruption =
        0.28 + 0.72 * math.pow(0.5 + 0.5 * math.sin(t * 2.1), 4).toDouble();
    await cloak.setParameterFloat('time', t);
    await cloak.setParameterFloat('disruption', disruption);
  }

  await animate(0);
  effectAnimators.add(animate);
}
