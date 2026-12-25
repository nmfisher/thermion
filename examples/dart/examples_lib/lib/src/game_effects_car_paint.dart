import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_interaction_shared.dart';
import 'game_effects_shared.dart';

/// A domed paint sample with rolled edges, twin fenders and a raised spine.
Geometry _automotiveSpeedform({int segX = 96, int segZ = 128}) {
  final vertCount = (segX + 1) * (segZ + 1);
  final vertices = Float32List(vertCount * 3);
  final normals = Float32List(vertCount * 3);
  final uvs = Float32List(vertCount * 2);
  final indices = <int>[];

  Vector3 eval(double u, double v) {
    final s = math.sin((u - 0.5) * math.pi);
    final t = math.sin((v - 0.5) * math.pi);
    final s2 = s * s;
    final t2 = t * t;
    final x = 0.64 * s * math.sqrt(1 - 0.45 * t2);
    final z = 1.28 * t * math.sqrt(1 - 0.45 * s2);
    final dome = math.sqrt((1 - s2 * s2 * s2) * (1 - t2 * t2));
    final cabin = 0.25 * math.exp(-4.5 * (t + 0.28) * (t + 0.28)) * (1 - s2);
    final fenders = 0.12 * math.exp(-32 * (s2 - 0.55) * (s2 - 0.55));
    final spine = 0.035 * math.exp(-24 * s2);
    final y = dome * (0.32 - 0.08 * t + cabin + fenders + spine);
    return Vector3(x, y, z);
  }

  const eps = 0.004;
  for (var j = 0; j <= segZ; j++) {
    final v = j / segZ;
    for (var i = 0; i <= segX; i++) {
      final u = i / segX;
      final p = eval(u, v);
      final pu = eval((u + eps).clamp(0.0, 1.0), v) -
          eval((u - eps).clamp(0.0, 1.0), v);
      final pv = eval(u, (v + eps).clamp(0.0, 1.0)) -
          eval(u, (v - eps).clamp(0.0, 1.0));
      final n = pv.cross(pu);
      if (n.length2 > 1e-18) {
        n.normalize();
      } else {
        n.setValues(0, 1, 0);
      }
      final idx = j * (segX + 1) + i;
      vertices[idx * 3] = p.x;
      vertices[idx * 3 + 1] = p.y;
      vertices[idx * 3 + 2] = p.z;
      normals[idx * 3] = n.x;
      normals[idx * 3 + 1] = n.y;
      normals[idx * 3 + 2] = n.z;
      uvs[idx * 2] = u;
      uvs[idx * 2 + 1] = v;
    }
  }

  for (var j = 0; j < segZ; j++) {
    for (var i = 0; i < segX; i++) {
      final tl = j * (segX + 1) + i;
      final tr = tl + 1;
      final bl = tl + (segX + 1);
      final br = bl + 1;
      indices.addAll([tl, bl, tr, tr, bl, br]);
    }
  }
  return Geometry(vertices, indices, normals: normals, uvs: uvs);
}

/// Three metallic finishes under the same studio lighting.
Future<void> setupCarPaint(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  final aspect = viewport.height > 0 ? viewport.width / viewport.height : 1.0;
  await camera.setLensProjection(
    near: 0.1,
    far: 50,
    aspect: aspect,
    focalLength: 58,
  );
  final focus = Vector3(0, 0.23, 0);
  effectCameraControls = EffectCameraControls(focus: focus);

  await viewer.loadIbl('$assetsDir/materials_studio_ibl.ktx', intensity: 23500);
  await setDarkSkybox(viewer);
  await viewer.setPostProcessing(true);
  await viewer.setAntiAliasing(true, true, false);
  await viewer.setShadowsEnabled(true);
  await viewer.view.setAmbientOcclusionOptions(
    const AmbientOcclusionOptions(enabled: true, radius: 0.42, intensity: 1.4),
  );
  await viewer.addDirectLight(
    DirectLight.sun(
      direction: Vector3(0.65, -0.9, 0.38),
      color: const LinearColor(1.0, 0.97, 0.93),
      intensity: 23000,
      castShadows: true,
    ),
  );

  final floorMat = await viewer.app.createUbershaderMaterial();
  await floorMat.setBaseColorFactor(0.007, 0.009, 0.014, 1.0);
  await floorMat.setRoughnessFactor(0.74);
  await floorMat.setMetallicFactor(0.85);
  final floor = await effectBox(viewer, Vector3(0, -0.08, 0),
      Vector3(40, 0.16, 40), floorMat.materialInstance);
  await floor.setReceiveShadows(true);

  final speedformGeom = _automotiveSpeedform();
  final paints = <MaterialInstance>[];
  final cars = <ThermionAsset>[];
  final paint = await viewer.app.createMaterial(
    await viewer.app.loadResource('$assetsDir/car_paint.filamat'),
  );
  for (var i = 0; i < 3; i++) {
    final mat = await paint.createInstance();
    await mat.setParameterFloat('preset', i.toDouble());
    await mat.setParameterFloat('flakeScale', 68.0);
    await mat.setParameterFloat('flakeStrength', 1.0);
    await mat.setParameterFloat('clearCoat', 1.0);
    paints.add(mat);

    final car = await viewer.createGeometry(
      speedformGeom,
      materialInstances: [mat],
    );
    await car.setCastShadows(true);
    await car.setReceiveShadows(true);
    cars.add(car);
  }

  Future<void> shared(String name, double v) async {
    for (final m in paints) {
      await m.setParameterFloat(name, v);
    }
  }

  effectSliders.addAll([
    EffectSlider(
      'Flake density',
      min: 32,
      max: 240,
      step: 1,
      initialValue: 68,
      setValue: (v) => shared('flakeScale', v),
    ),
    EffectSlider(
      'Flake sparkle',
      min: 0.0,
      max: 1.5,
      initialValue: 1.0,
      setValue: (v) => shared('flakeStrength', v),
    ),
    EffectSlider(
      'Clear coat',
      min: 0.0,
      max: 1.0,
      initialValue: 1.0,
      setValue: (v) => shared('clearCoat', v),
    ),
  ]);

  // Stack the swatches along the viewing direction on narrow screens.
  final portrait = aspect < 0.9;
  final layout = Matrix4.rotationY(portrait ? math.pi / 2 : 0);
  final distance =
      portrait ? math.max(12.0, 8.0 / aspect) : math.max(8.1, 13.6 / aspect);

  Future<void> animate(double t) async {
    final phase = t * math.pi / 4;
    final yaw = -0.28 + 0.25 * math.sin(phase);
    for (var i = 0; i < cars.length; i++) {
      await cars[i].setTransform(
        layout *
            Matrix4.translation(Vector3((i - 1) * 1.64, 0.005, 0)) *
            Matrix4.rotationY(yaw),
      );
    }
    if (!effectCameraUserControlled) {
      final radius = portrait ? 0.5 : 0.66;
      final angle = 0.12 * math.cos(phase);
      await camera.lookAt(
        focus +
            Vector3(math.sin(angle) * radius, portrait ? 0.87 : 0.75,
                    math.cos(angle) * radius) *
                distance,
        focus: focus,
      );
    }
  }

  await animate(0.0);
  effectAnimators.add(animate);
}
