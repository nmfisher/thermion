import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_shared.dart';
import 'game_effects_environment.dart';

/// Faceted ice with refracted fissures and frost at the base.
Future<void> setupCrystalIce(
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
    focalLength: 34,
  );
  final focus = Vector3(0, -.03, 0);
  effectCameraControls = EffectCameraControls(focus: focus);
  await viewer.loadIbl('$assetsDir/materials_studio_ibl.ktx', intensity: 19000);
  await setDarkSkybox(viewer);
  await enableVfxPost(viewer, bloomStrength: 0.09);
  await viewer.setAntiAliasing(true, true, false);
  await viewer.setShadowsEnabled(true);
  await viewer.view.setAmbientOcclusionOptions(const AmbientOcclusionOptions(
      enabled: true, radius: .45, intensity: 1.8));

  final crystal = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: 'crystal_ice',
  );
  await environmentSlider(crystal, 'frost', 'Base frost', .62, 0, 1);
  await environmentSlider(crystal, 'clarity', 'Clarity', .78, 0, 1);
  await crystal.setParameterFloat4('tint', 0.008, 0.135, 0.49, 1.0);
  final shardGeometry = crystalShard(radius: 0.34, length: 1.0);
  final shardTransforms = <Matrix4>[
    Matrix4.translation(Vector3(0, -1.15, 0)) *
        Matrix4.rotationY(0.32) *
        Matrix4.diagonal3(Vector3(1.1, 2.5, 1.1)),
    Matrix4.translation(Vector3(-0.21, -1.12, 0.04)) *
        Matrix4.rotationZ(0.43) *
        Matrix4.rotationY(-0.42) *
        Matrix4.diagonal3(Vector3(0.89, 1.98, 0.89)),
    Matrix4.translation(Vector3(0.24, -1.12, 0.08)) *
        Matrix4.rotationZ(-0.53) *
        Matrix4.rotationY(0.77) *
        Matrix4.diagonal3(Vector3(0.85, 1.78, 0.85)),
    Matrix4.translation(Vector3(-0.2, -1.14, 0.31)) *
        Matrix4.rotationX(0.52) *
        Matrix4.rotationZ(0.19) *
        Matrix4.diagonal3(Vector3(0.72, 1.52, 0.72)),
    Matrix4.translation(Vector3(0.24, -1.14, 0.34)) *
        Matrix4.rotationX(0.46) *
        Matrix4.rotationZ(-0.61) *
        Matrix4.diagonal3(Vector3(0.71, 1.19, 0.71)),
    Matrix4.translation(Vector3(-0.5, -1.09, 0.28)) *
        Matrix4.rotationZ(.94) *
        Matrix4.diagonal3(Vector3(.54, 1.2, .54)),
    Matrix4.translation(Vector3(.43, -1.13, -.21)) *
        Matrix4.rotationZ(-.86) *
        Matrix4.diagonal3(Vector3(.6, 1.45, .6)),
  ];
  for (final transform in shardTransforms) {
    final shard = await viewer.createGeometry(
      shardGeometry,
      materialInstances: [crystal],
    );
    await shard.setTransform(transform);
    await shard.setCastShadows(true);
  }

  final groundMaterial = await viewer.app.createUbershaderMaterial();
  await groundMaterial.setBaseColorFactor(0.005, 0.011, 0.023, 1.0);
  await groundMaterial.setMetallicFactor(0.56);
  await groundMaterial.setRoughnessFactor(0.74);
  final ground = await viewer.createGeometry(
    GeometryUtils.plane(width: 84, height: 84),
    materialInstances: [groundMaterial.materialInstance],
  );
  await ground.setTransform(Matrix4.translation(Vector3(0, -1.02, 0)));
  await ground.setReceiveShadows(true);
  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(-0.55, -0.68, -0.48),
      color: const LinearColor(0.88, 0.95, 1.0),
      intensity: 31000,
      castShadows: true,
    ),
  );
  await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(-1.8, 1.6, -2.2),
      color: const LinearColor(0.28, 0.72, 1.0),
      intensity: 155000,
      falloffRadius: 10.0,
    ),
  );
  await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(-.3, -.45, .14),
      color: const LinearColor(.04, .64, 1.0),
      intensity: 120000,
      falloffRadius: 2.0,
    ),
  );
  final radius = math.max(4.45, 4.95 / aspect);
  Future<void> animate(double t) async {
    await crystal.setParameterFloat('time', t);
    if (!effectCameraUserControlled) {
      final phase = t * math.pi / 3;
      final angle = .25 + .62 * math.sin(phase);
      await camera.lookAt(
        focus +
            Vector3(math.sin(angle), .44 + .09 * math.sin(phase),
                    math.cos(angle)) *
                radius,
        focus: focus,
      );
    }
  }

  await animate(0);
  effectAnimators.add(animate);
}
