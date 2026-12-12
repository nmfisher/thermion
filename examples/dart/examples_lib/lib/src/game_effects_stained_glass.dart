import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

Future<void> setupStainedGlass(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(1.4, 3.4, 9.2), Vector3(0, 1.94, 1.8),
      lens: 24, bloom: .14);
  final glass = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'stained_glass');
  await environmentSlider(glass, 'light', 'Sunlight', 1, 0, 2.5);
  await environmentSlider(glass, 'palette', 'Glass tint', 0, 0, 1);
  final wall = await viewer.createGeometry(
      GeometryUtils.plane(width: 34, height: 18),
      materialInstances: [glass]);
  await wall.setTransform(
      Matrix4.translation(Vector3(0, 9, 0)) * Matrix4.rotationX(math.pi / 2));
  final floor = await viewer.createGeometry(
      GeometryUtils.plane(width: 34, height: 32),
      materialInstances: [glass]);
  await floor.setTransform(Matrix4.translation(Vector3(0, 0, 16)));
  effectAnimators.add((t) => glass.setParameterFloat('time', t));
}
