import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

Geometry _geode() {
  final vertices = <double>[],
      normals = <double>[],
      uv = <double>[],
      anchors = <double>[];
  final indices = <int>[];
  // An irregular stone matrix hides the roots of the angled prisms.
  // Negative height in the UV distinguishes stone from crystal.
  final random = math.Random(17);
  const segments = 28;
  const rings = [
    (0.0, .155),
    (.46, .125),
    (.79, .06),
    (1.09, -.08),
    (.86, -.26),
    (0.0, -.36)
  ];
  for (var j = 0; j < rings.length; j++) {
    final (radius, height) = rings[j];
    for (var i = 0; i < segments; i++) {
      final angle = (i + j * .5) * 2 * math.pi / segments;
      final r = radius * (.9 + .2 * random.nextDouble());
      final x = r * math.cos(angle), z = r * math.sin(angle);
      final y = height + r * (random.nextDouble() - .5) * .16;
      vertices.addAll([x, y, z]);
      normals.addAll([0, 1, 0]);
      uv.addAll([-1, 0]);
      anchors.addAll([x, y, z, 0]);
      if (j == 0) continue;
      final a = j * segments + i, b = j * segments + (i + 1) % segments;
      if (j > 1) indices.addAll([a - segments, b - segments, a]);
      if (j < rings.length - 1) indices.addAll([a, b - segments, b]);
    }
  }

  final prism = crystalShard(radius: 1, length: 1, shoulder: .76);
  void branch(Vector3 origin, double angle, double tilt, double height,
      double radius, double delay) {
    final basis = Matrix4.rotationY(angle) * Matrix4.rotationZ(tilt);
    final transform = Matrix4.translation(origin) *
        basis *
        Matrix4.diagonal3(Vector3(radius, height, radius));
    final start = vertices.length ~/ 3;
    for (var i = 0; i < prism.vertices.length; i += 3) {
      final point = Vector3.array(prism.vertices, i);
      final n = Vector3.array(prism.normals, i);
      final world = transform.transform3(point.clone());
      final normal = basis
          .rotate3(Vector3(n.x / radius, n.y / height, n.z / radius))
        ..normalize();
      vertices.addAll([world.x, world.y, world.z]);
      normals.addAll([normal.x, normal.y, normal.z]);
      anchors.addAll([origin.x, origin.y, origin.z, delay]);
      // The source shard has flat faces. The two bottom corners of each
      // face identify its longitudinal edges, including the tapered cap.
      final corner = (i ~/ 3) % 7;
      uv.addAll([
        point.y,
        const [0.0, 1.0, 1.0, 0.0, .5, 0.0, 1.0][corner]
      ]);
    }
    indices.addAll(prism.indices.map((i) => start + i));
  }

  branch(Vector3.zero(), .3, .08, 2.23, .32, -.46);
  for (var i = 0; i < 12; i++) {
    final angle = i * 2.39996;
    final tilt = .23 + .075 * i;
    final height = 1.91 - .104 * i;
    final direction = Vector3(-math.cos(angle), 0, math.sin(angle));
    final base = direction * (.14 + i * .021);
    final delay = .02 + i * .086;
    branch(base, angle, tilt, height, .22 - i * .008, delay);
    // Daughter crystals emerge only after the parent reaches the join.
    final join = base +
        (direction * math.sin(tilt) + Vector3(0, math.cos(tilt), 0)) *
            (height * .44);
    branch(join, angle + .36, tilt + .45, height * .49, .096, delay + .87);
    branch(join, angle - .49, tilt + .31, height * .35, .071, delay + 1.05);
  }
  return Geometry(Float32List.fromList(vertices), indices,
      normals: Float32List.fromList(normals),
      uvs: Float32List.fromList(uv),
      attribute0: Float32List.fromList(anchors));
}

Future<void> setupCrystalGrowth(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(2.2, 1.95, 3.7), Vector3(0, .92, 0),
      lens: 31, bloom: .2);
  await setDarkSkybox(viewer);
  final growth = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'crystal_growth');
  await environmentSlider(growth, 'speed', 'Growth speed', 1, .2, 2.2);
  await environmentSlider(growth, 'tint', 'Emerald tint', .03, 0, 1);
  await viewer.createGeometry(_geode(), materialInstances: [growth]);
  effectAnimators.add((t) => growth.setParameterFloat('time', t));
}

Future<void> setupHealingCircle(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(.65, 3.15, 3.55), Vector3(0, .34, 0),
      lens: 32, bloom: .26);
  final circle = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'healing_circle');
  final motes = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'healing_motes');
  await environmentSlider(circle, 'strength', 'Circle brightness', 1, 0, 2);
  await environmentSlider(motes, 'strength', 'Rising sparks', 1, 0, 2.5);
  await viewer.createGeometry(
      subdividedPlane(width: 36, depth: 36, subdivisionsX: 1, subdivisionsZ: 1),
      materialInstances: [circle]);
  await viewer
      .createGeometry(dummyBillboardQuads(185), materialInstances: [motes]);
  effectAnimators.add((t) async {
    await circle.setParameterFloat('time', t);
    await motes.setParameterFloat('time', t);
  });
}
