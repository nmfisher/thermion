import 'dart:math' as math;
import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_interaction_shared.dart';
import 'game_effects_shared.dart';

Future<void> setupCelShading(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(1.15, .51, 2.6), Vector3(0, .03, 0),
      lens: 31, bloom: .015);
  await (await viewer.view.getScene()).setSkybox(
      await viewer.app.createColoredSkybox(r: .59, g: .18, b: .035, a: 1));
  final toon = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'cel_shading');
  await environmentSlider(toon, 'ink', 'Ink outlines', 1, 0, 1.6);
  await environmentSlider(toon, 'dots', 'Halftone', .91, 0, 1);
  await environmentSlider(toon, 'palette', 'Warm palette', 0, 0, 1);
  final model =
      await viewer.loadGltf('$assetsDir/FlightHelmet/FlightHelmet.gltf');
  await model.transformToUnitCube();
  await model.setMaterialInstanceForAll(toon);
  effectAnimators.add((t) => toon.setParameterFloat('time', t));
}

Future<void> setupSonarPulse(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(4.7, 5.3, 6.5), Vector3(0, .38, 0),
      lens: 24, bloom: .25);
  final scan = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'sonar_pulse');
  await environmentSlider(scan, 'speed', 'Pulse speed', 1.36, .5, 3.5);
  await environmentSlider(scan, 'echo', 'Echo decay', .72, .15, 2.8);
  await viewer.createGeometry(
      subdividedPlane(width: 28, depth: 28, subdivisionsX: 1, subdivisionsZ: 1),
      materialInstances: [scan]);
  // A low-poly skyline with a central clearing and a river channel.
  final rng = math.Random(402);
  for (var i = -6; i <= 6; i++) {
    for (var j = -6; j <= 6; j++) {
      final x = i * .62, z = j * .62;
      final r = math.sqrt(x * x + z * z);
      if (r < .91 ||
          r > 4.1 ||
          (z - .47 * x).abs() < .39 ||
          rng.nextDouble() < .2) continue;
      final h = .18 + rng.nextDouble() * 1.9 * (1.15 - r * .22);
      await effectBox(viewer, Vector3(x, h * .5, z),
          Vector3(.26 + .24 * rng.nextDouble(), h, .42), scan);
    }
  }
  effectAnimators.add((t) => scan.setParameterFloat('time', t));
}
