import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_interaction_shared.dart';
import 'game_effects_shared.dart';

/// A wax knot with varying tube radius.
Geometry _trefoilKnot({int tubularSegments = 240, int radialSegments = 48}) {
  Vector3 curve(double t) {
    final x = math.sin(t) + 2.0 * math.sin(2.0 * t);
    final y = math.cos(t) - 2.0 * math.cos(2.0 * t);
    final z = -math.sin(3.0 * t) * 1.15;
    return Vector3(x, y, z) * 0.185;
  }

  final vertCount = (tubularSegments + 1) * (radialSegments + 1);
  final vertices = Float32List(vertCount * 3);
  final normals = Float32List(vertCount * 3);
  final uvs = Float32List(vertCount * 2);
  final indices = <int>[];

  for (var i = 0; i <= tubularSegments; i++) {
    final u = i / tubularSegments;
    final t = u * math.pi * 2.0;
    final p0 = curve(t);
    final p1 = curve(t + 0.005);
    final tangent = (p1 - p0)..normalize();
    final up = Vector3(0, 0, 1);
    var normal = tangent.cross(up);
    if (normal.length2 < 1e-5) normal = tangent.cross(Vector3(1, 0, 0));
    normal.normalize();
    final binormal = tangent.cross(normal)..normalize();
    final tubeR = 0.125 + 0.022 * math.sin(t * 3.0);

    for (var j = 0; j <= radialSegments; j++) {
      final v = j / radialSegments;
      final phi = v * math.pi * 2.0;
      final dir = normal * math.cos(phi) + binormal * math.sin(phi);
      final pos = p0 + dir * tubeR;
      final idx = i * (radialSegments + 1) + j;
      vertices[idx * 3] = pos.x;
      vertices[idx * 3 + 1] = pos.y;
      vertices[idx * 3 + 2] = pos.z;
      normals[idx * 3] = dir.x;
      normals[idx * 3 + 1] = dir.y;
      normals[idx * 3 + 2] = dir.z;
      uvs[idx * 2] = u;
      uvs[idx * 2 + 1] = v;
    }
  }

  for (var i = 0; i < tubularSegments; i++) {
    for (var j = 0; j < radialSegments; j++) {
      final a = i * (radialSegments + 1) + j;
      final b = a + (radialSegments + 1);
      indices.addAll([a, a + 1, b, a + 1, b + 1, b]);
    }
  }
  return Geometry(vertices, indices, normals: normals, uvs: uvs);
}

/// Jade, wax and amber under a moving backlight.
Future<void> setupSubsurface(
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
    focalLength: 50,
  );
  final focus = Vector3(0, 1.08, 0);
  await camera.lookAt(
      focus + Vector3(0.055, 0.33, 0.94) * math.max(5.7, 11.75 / aspect),
      focus: focus);
  effectCameraControls = EffectCameraControls(focus: focus);

  await viewer.loadIbl('$assetsDir/materials_studio_ibl.ktx', intensity: 13500);
  await setDarkSkybox(viewer);
  await enableVfxPost(viewer, bloomStrength: 0.07);
  await viewer.setAntiAliasing(true, true, false);
  await viewer.setShadowsEnabled(true);

  await viewer.view.setAmbientOcclusionOptions(const AmbientOcclusionOptions(
      enabled: true, radius: .45, intensity: 1.6));
  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(-0.35, -0.75, -0.55),
      color: const LinearColor(0.92, 0.95, 1.0),
      intensity: 22000,
      castShadows: true,
    ),
  );

  final backLight = await viewer.addDirectLight(
    DirectLight.point(
      position: Vector3(0.0, 1.35, -0.95),
      color: const LinearColor(1.0, 0.94, 0.84),
      intensity: 360000,
      falloffRadius: 11.0,
    ),
  );

  final plinthMat = await viewer.app.createUbershaderMaterial();
  await plinthMat.setBaseColorFactor(0.007, 0.010, 0.016, 1.0);
  await plinthMat.setMetallicFactor(0.72);
  await plinthMat.setRoughnessFactor(0.82);

  final floor = await effectBox(viewer, Vector3(0, -0.1, 0),
      Vector3(80, 0.2, 80), plinthMat.materialInstance);
  await floor.setReceiveShadows(true);

  final instances = <MaterialInstance>[];
  final material = await viewer.app.createMaterial(
      await viewer.app.loadResource('$assetsDir/subsurface_jade.filamat'));
  Future<MaterialInstance> makeMat(double preset) async {
    final m = await material.createInstance();
    await m.setParameterFloat('preset', preset);
    await m.setParameterFloat('thicknessScale', 0.72);
    await m.setParameterFloat('scatterStrength', 1.0);
    await m.setParameterFloat('roughness', 0.14);
    instances.add(m);
    return m;
  }

  for (final x in [-1.77, 0.0, 1.77]) {
    final p = await effectBox(
      viewer,
      Vector3(x, 0.16, 0),
      Vector3(1.42, 0.32, 1.42),
      plinthMat.materialInstance,
    );
    await p.setReceiveShadows(true);
  }

  // The helmet stand extends 0.44 model units below its origin.
  final jadeMat = await makeMat(0.0);
  final helmet =
      await viewer.loadGltf('$assetsDir/FlightHelmet/FlightHelmet.gltf');
  await helmet.setMaterialInstanceForAll(jadeMat);
  await helmet.setTransform(
    Matrix4.translation(Vector3(-1.77, 0.32 + 0.44 * 2.2, 0)) *
        Matrix4.rotationY(0.58) *
        Matrix4.diagonal3(Vector3.all(2.2)),
  );

  final waxMat = await makeMat(1.0);
  final knot = await viewer.createGeometry(
    _trefoilKnot(),
    materialInstances: [waxMat],
  );
  await knot.setCastShadows(true);
  await knot.setReceiveShadows(true);

  final amberMat = await makeMat(2.0);
  final amber = await viewer.createGeometry(
    GeometryUtils.sphere(latitudeBands: 64, longitudeBands: 96),
    materialInstances: [amberMat],
  );
  await amber.setTransform(
    Matrix4.translation(Vector3(1.77, 1.04, 0)) *
        Matrix4.rotationZ(-0.10) *
        Matrix4.diagonal3(Vector3(0.52, 0.72, 0.42)),
  );
  await amber.setCastShadows(true);
  await amber.setReceiveShadows(true);

  Future<void> shared(String name, double v) async {
    for (final m in instances) {
      await m.setParameterFloat(name, v);
    }
  }

  effectSliders.addAll([
    EffectSlider(
      'Optical thickness',
      min: 0.15,
      max: 1.5,
      initialValue: 0.72,
      setValue: (v) => shared('thicknessScale', v),
    ),
    EffectSlider(
      'Scatter intensity',
      min: 0.0,
      max: 1.5,
      initialValue: 1.0,
      setValue: (v) => shared('scatterStrength', v),
    ),
    EffectSlider(
      'Surface roughness',
      min: 0.04,
      max: 0.65,
      initialValue: 0.14,
      setValue: (v) => shared('roughness', v),
    ),
  ]);

  Future<void> animate(double t) async {
    // Sweep the backlight behind the three sculptures.
    final lx = 1.9 * math.sin(t * math.pi * 2 / 6.0);
    final ly = 1.15 + 0.18 * math.cos(t * math.pi * 2 / 3.0);
    const lz = -0.72;
    viewer.app.lightManager.setPosition(backLight, lx, ly, lz);
    await knot.setTransform(
      Matrix4.translation(Vector3(0.0, 1.02, 0)) *
          Matrix4.rotationY(t * math.pi * 2 / 6.0) *
          Matrix4.diagonal3(Vector3.all(1.04)),
    );
  }

  await animate(0.0);
  effectAnimators.add(animate);
}
