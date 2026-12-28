import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

/// A single indexed mesh for the ground, tapered ribbons and wildflowers.
/// UV.y identifies the anchored ground (-1) or the fraction up a blade.
Geometry _meadow() {
  final rng = math.Random(71);
  final positions = <double>[], uv = <double>[];
  final indices = <int>[];
  double hill(double x, double z) =>
      .19 * math.sin(x * .96 + z * .48) +
      .23 * math.sin(z * .79) -
      .045 * z +
      .14 * math.cos(.8 * x - z);

  void point(double x, double y, double z, double seed, double h) {
    positions.addAll([x, y, z]);
    uv.addAll([seed, h]);
  }

  const n = 96;
  for (var j = 0; j <= n; j++) {
    for (var i = 0; i <= n; i++) {
      final x = (i / n - .5) * 26, z = (j / n - .5) * 26;
      point(x, hill(x, z), z, 0, -1);
      if (i < n && j < n) {
        final a = j * (n + 1) + i, b = a + n + 1;
        indices.addAll([a, b, a + 1, a + 1, b, b + 1]);
      }
    }
  }
  for (var i = 0; i < 36000; i++) {
    final span = i < 23000 ? 5.0 : 12.0;
    final x = (2 * rng.nextDouble() - 1) * span;
    final z = (2 * rng.nextDouble() - 1) * span;
    final y = hill(x, z) - .012;
    final seed = rng.nextDouble(), angle = rng.nextDouble() * 2 * math.pi;
    final dx = math.cos(angle), dz = math.sin(angle);
    final flower = rng.nextDouble() < .009;
    final height = flower ? .52 : .19 + .25 * rng.nextDouble();
    final width = (.012 + .017 * seed) * (span > 5 ? 1.6 : 1);
    final start = positions.length ~/ 3;
    for (final h in [0.0, .48, .80]) {
      final w = width * (1 - h * h);
      for (final side in [-w, w]) {
        point(x + side * dx + .14 * dz * h * h, y + height * h,
            z + side * dz - .14 * dx * h * h, seed, h);
      }
    }
    final tx = x + .14 * dz, tz = z - .14 * dx;
    point(tx, y + height, tz, seed, 1);
    for (final a in [start, start + 2]) {
      indices.addAll([a, a + 1, a + 2, a + 1, a + 3, a + 2]);
    }
    indices.addAll([start + 4, start + 5, start + 6]);
    if (flower) {
      final center = positions.length ~/ 3;
      // Whole units tag the centre and petals. Their fractional seed keeps
      // the flower in phase with the tip of its stem.
      point(tx, y + height, tz, 2 + seed, 1);
      for (var j = 0; j < 10; j++) {
        final a = angle + j * math.pi / 5;
        final r = j.isEven ? .056 : .036;
        point(tx + r * math.cos(a), y + height + .025 + .022 * math.sin(a),
            tz + r * math.sin(a), 4 + seed, 1);
        indices.addAll([center, center + j + 1, center + (j + 1) % 10 + 1]);
      }
    }
  }
  return Geometry(Float32List.fromList(positions), indices,
      uvs: Float32List.fromList(uv),
      createDummyColors: false,
      createDummyUvs1: false);
}

Future<void> setupWindblownGrass(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(0, 1.05, 4), Vector3(0, .40, 0),
      lens: 26);
  await cloudLayer(viewer, assetsDir,
      coverage: .51, sunHeight: .65, samples: 18);
  final grass = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'windblown_grass');
  await environmentSlider(grass, 'wind', 'Wind strength', .9, 0, 1.6);
  await environmentSlider(grass, 'autumn', 'Autumn colour', .04, 0, .8);
  await viewer.createGeometry(_meadow(), materialInstances: [grass]);
  effectAnimators.add((t) => grass.setParameterFloat('time', t));
}
