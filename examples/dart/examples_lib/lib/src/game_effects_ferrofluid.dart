import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_interaction_shared.dart';
import 'game_effects_shared.dart';

/// A suspended drop of ferrofluid driven by two orbiting magnetic probes.
Future<void> setupFerrofluid(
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
    focalLength: 36,
  );
  final focus = Vector3(0, 0.35, 0);
  await camera.lookAt(
      focus + Vector3(0, 1.75, 3.42) * math.max(1.0, 1.36 / aspect),
      focus: focus);
  effectCameraControls = EffectCameraControls(focus: focus);

  await viewer.loadIbl('$assetsDir/materials_studio_ibl.ktx', intensity: 32000);
  await setDarkSkybox(viewer);
  await enableVfxPost(viewer, bloomStrength: 0.08);
  await viewer.setAntiAliasing(true, true, false);
  await viewer.setShadowsEnabled(true);

  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(-0.48, -0.78, -0.40),
      color: const LinearColor(0.95, 0.98, 1.0),
      intensity: 19000,
      castShadows: true,
    ),
  );
  final coilLightA = await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(1.8, 0.8, 0.0),
      color: const LinearColor(0.018, 0.48, 1.0),
      intensity: 740000,
      falloffRadius: 6.5,
    ),
  );
  final coilLightB = await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(-1.8, 0.4, 0.0),
      color: const LinearColor(1.0, 0.26, 0.035),
      intensity: 660000,
      falloffRadius: 6.5,
    ),
  );

  final floorMat = await viewer.app.createUbershaderMaterial();
  await floorMat.setBaseColorFactor(0.005, 0.007, 0.012, 1.0);
  await floorMat.setMetallicFactor(0.90);
  await floorMat.setRoughnessFactor(0.64);
  final floor = await effectBox(viewer, Vector3(0, -0.94, 0),
      Vector3(48, 0.16, 48), floorMat.materialInstance);
  await floor.setReceiveShadows(true);

  final ferro = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: 'ferrofluid',
  );
  var viscosity = 0.35;
  await ferro.setParameterFloat('fieldStrength', 1.05);
  await ferro.setParameterFloat('spikeDensity', 5.2);

  final blob = await viewer.createGeometry(
    GeometryUtils.sphere(latitudeBands: 192, longitudeBands: 320),
    materialInstances: [ferro],
  );
  await blob.setTransform(
    Matrix4.translation(focus) * Matrix4.diagonal3(Vector3.all(0.82)),
  );
  await blob.setCastShadows(true);
  await blob.setReceiveShadows(true);

  final probeCyanMat = await viewer.app.createUbershaderMaterial();
  await probeCyanMat.setBaseColorFactor(0.15, 0.75, 1.0, 1.0);
  await probeCyanMat.materialInstance
      .setParameterFloat3('emissiveFactor', 0.01, 0.5, 1.0);
  await probeCyanMat.materialInstance
      .setParameterFloat('emissiveStrength', 2.0);
  final probeAmberMat = await viewer.app.createUbershaderMaterial();
  await probeAmberMat.setBaseColorFactor(1.0, 0.52, 0.14, 1.0);
  await probeAmberMat.materialInstance
      .setParameterFloat3('emissiveFactor', 1.0, 0.22, 0.01);
  await probeAmberMat.materialInstance
      .setParameterFloat('emissiveStrength', 2.0);

  final probeSphere =
      GeometryUtils.sphere(latitudeBands: 20, longitudeBands: 28);
  final probeA = await viewer.createGeometry(probeSphere,
      materialInstances: [probeCyanMat.materialInstance]);
  final probeB = await viewer.createGeometry(probeSphere,
      materialInstances: [probeAmberMat.materialInstance]);
  await probeA.setCastShadows(false);
  await probeB.setCastShadows(false);

  effectSliders.addAll([
    EffectSlider(
      'Magnetic field',
      min: 0.0,
      max: 1.6,
      initialValue: 1.05,
      setValue: (v) => ferro.setParameterFloat('fieldStrength', v),
    ),
    EffectSlider(
      'Spike frequency',
      min: 2.8,
      step: 0.4,
      max: 8.4,
      initialValue: 5.2,
      setValue: (v) => ferro.setParameterFloat('spikeDensity', v),
    ),
    EffectSlider(
      'Carrier viscosity',
      min: 0.0,
      max: 1.0,
      initialValue: 0.35,
      setValue: (v) async {
        viscosity = v;
      },
    ),
  ]);

  Future<void> animate(double t) async {
    final speed = 1.45 + (0.55 - 1.45) * viscosity.clamp(0.0, 1.0);
    final a1 = t * speed;
    final a2 = -t * speed * 0.78 + 2.1;
    final p1 = Vector3(math.cos(a1), 0.36 * math.sin(a1 * 1.3), math.sin(a1))
      ..normalize();
    final p2 =
        Vector3(math.cos(a2) * 0.85, -0.32 * math.cos(a2), math.sin(a2) * 0.85)
          ..normalize();

    await ferro.setParameterFloat3('poleA', p1.x, p1.y, p1.z);
    await ferro.setParameterFloat3('poleB', p2.x, p2.y, p2.z);
    p1
      ..scale(1.42)
      ..add(focus);
    p2
      ..scale(1.42)
      ..add(focus);
    await probeA.setTransform(
        Matrix4.translation(p1) * Matrix4.diagonal3(Vector3.all(0.075)));
    await probeB.setTransform(
        Matrix4.translation(p2) * Matrix4.diagonal3(Vector3.all(0.068)));
    viewer.app.lightManager.setPosition(coilLightA, p1.x, p1.y, p1.z);
    viewer.app.lightManager.setPosition(coilLightB, p2.x, p2.y, p2.z);
  }

  await animate(0.0);
  effectAnimators.add(animate);
}
