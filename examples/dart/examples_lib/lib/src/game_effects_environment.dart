import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_shared.dart';

Future<void> environmentCamera(
    ThermionViewer viewer, Vector3 eye, Vector3 focus,
    {double lens = 28, bool lookAround = false, double bloom = .08}) async {
  final viewport = await viewer.view.getViewport();
  final camera = await viewer.getActiveCamera();
  await camera.setLensProjection(
      near: .05,
      far: 250,
      aspect: viewport.width / viewport.height,
      focalLength: lens);
  await camera.lookAt(eye, focus: focus);
  effectCameraControls =
      EffectCameraControls(focus: focus, lookAround: lookAround);
  await enableVfxPost(viewer, bloomStrength: bloom);
  await viewer.view.setDithering(true);
  await viewer.setAntiAliasing(false, true, false);
}

Future<void> skyDome(ThermionViewer viewer, MaterialInstance material) async {
  final dome = await viewer.createGeometry(
      GeometryUtils.sphere(latitudeBands: 24, longitudeBands: 48),
      materialInstances: [material]);
  await dome.setTransform(Matrix4.diagonal3(Vector3.all(180)));
  await dome.setCastShadows(false);
  await dome.setReceiveShadows(false);
}

/// Initialise both the material and its gallery control from the same value.
Future<void> environmentSlider(MaterialInstance material, String name,
    String label, double initial, double min, double max) async {
  Future<void> set(double value) => material.setParameterFloat(name, value);
  await set(initial);
  effectSliders.add(EffectSlider(label,
      min: min, max: max, initialValue: initial, setValue: set));
}

Future<void> cloudLayer(ThermionViewer viewer, String assetsDir,
    {required double coverage,
    required double sunHeight,
    required double samples}) async {
  final sky = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'volumetric_clouds');
  await sky.setParameterFloat('samples', samples);
  await environmentSlider(sky, 'coverage', 'Cloud cover', coverage, 0, .9);
  await environmentSlider(sky, 'sunHeight', 'Sun height', sunHeight, .06, 1);
  await skyDome(viewer, sky);
  effectAnimators.add((t) => sky.setParameterFloat('time', t));
}

Future<void> setupVolumetricClouds(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3.zero(), Vector3(0, .36, -1),
      lens: 20, lookAround: true);
  await cloudLayer(viewer, assetsDir,
      coverage: .53, sunHeight: .22, samples: 56);
}
