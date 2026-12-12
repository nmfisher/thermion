import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

Future<void> setupProceduralGalaxy(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3.zero(), Vector3(0, 0, -1),
      lens: 22, lookAround: true, bloom: .14);
  final galaxy = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'procedural_galaxy');
  await environmentSlider(galaxy, 'rotation', 'Rotation speed', .11, 0, .6);
  await environmentSlider(galaxy, 'dust', 'Dust lanes', 1, 0, 2.5);
  await environmentSlider(galaxy, 'stars', 'Background stars', 1.5, 0, 3);
  await skyDome(viewer, galaxy);
  effectAnimators.add((t) => galaxy.setParameterFloat('time', t));
}

Future<void> setupBioluminescentOcean(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(0, 2.55, 4.6), Vector3(0, 0, 0),
      lens: 32, bloom: .28);
  await setDarkSkybox(viewer);
  final sea = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'bioluminescent_ocean');
  await environmentSlider(sea, 'radiance', 'Plankton glow', 1.35, 0, 3);
  await environmentSlider(sea, 'ripple', 'Disturbance', 1, 0, 2.2);
  await viewer.createGeometry(
      subdividedPlane(
          width: 18, depth: 18, subdivisionsX: 250, subdivisionsZ: 250),
      materialInstances: [sea]);
  effectAnimators.add((t) => sea.setParameterFloat('time', t));
}
