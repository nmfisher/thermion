import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

/// Rain-soaked ground with pooled clear coat, rough aggregate, animated
/// multi-scale drops, and reflected strips of coloured light.
Future<void> setupWetness(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  await camera.setLensProjection(
    near: 0.1,
    far: 100.0,
    aspect: viewport.width / viewport.height,
    focalLength: 36.0,
  );
  await camera.lookAt(Vector3(0.8, 1.68, 3.6), focus: Vector3.zero());
  await viewer.setAntiAliasing(false, true, false);
  await viewer.view.setDithering(true);
  await enableVfxPost(viewer, bloomStrength: 0.18);

  final wetness = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: 'wetness',
  );
  await wetness.setParameterFloat('time', 2.35);
  await environmentSlider(wetness, 'wetness', 'Ground wetness', .82, 0, 1);
  await environmentSlider(wetness, 'rainAmount', 'Rainfall', .76, 0, 1);
  await viewer.createGeometry(
    subdividedPlane(width: 24, depth: 30, subdivisionsX: 1, subdivisionsZ: 1),
    materialInstances: [wetness],
  );
  effectAnimators.add((t) async {
    await wetness.setParameterFloat('time', t);
  });
}
