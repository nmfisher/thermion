import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_shared.dart';

/// Fractured basalt plates drift over a faster molten current. A low
/// raking light picks out the edges of the cooling crust.
Future<void> setupLava(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  final camera = await viewer.getActiveCamera();
  final viewport = await viewer.view.getViewport();
  await camera.setLensProjection(
    near: 0.1,
    far: 100.0,
    aspect: viewport.width / viewport.height,
    focalLength: 32.0,
  );
  await camera.lookAt(Vector3(1.8, 2.6, 3.95), focus: Vector3(0, -0.65, 0));

  await setDarkSkybox(viewer);
  await viewer.setAntiAliasing(false, true, false);
  await enableVfxPost(viewer, bloomStrength: 0.24);

  final lava = await loadEffectMaterial(
    viewer,
    assetsDir: assetsDir,
    name: "lava",
  );
  await lava.setParameterFloat("time", 3.0);
  await lava.setParameterFloat("glowIntensity", 1.12);
  await lava.setParameterFloat("crustScale", 1.0);
  await lava.setParameterFloat("flowSpeed", 0.5);
  await lava.setParameterFloat("swellHeight", 0.14);

  final surface = await viewer.createGeometry(
    subdividedPlane(
        width: 16.0, depth: 16.0, subdivisionsX: 176, subdivisionsZ: 176),
    materialInstances: [lava],
  );
  await surface.setTransform(Matrix4.translation(Vector3(0, 0, 0)));

  effectAnimators.add((t) async {
    await lava.setParameterFloat("time", t);
  });
}
