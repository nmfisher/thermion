import 'dart:js_interop';

import 'package:physics_basics/physics_scene.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_examples_lib/examples_lib.dart';
import 'package:web/web.dart';

@JS('loadPhysics')
external JSPromise<JSAny?> _loadPhysics();

Future<void> setupPhysicsBasics(
  ThermionViewer viewer, {
  required String assetsDir,
}) async {
  await _loadPhysics().toDart;
  final scene = await PhysicsScene.create(viewer, assetsDir: assetsDir);
  effectCameraControls = EffectCameraControls(focus: Vector3(0, 1.5, 0));

  var dropAgain = false;
  final reset = document.getElementById('physics-reset') as HTMLButtonElement;
  reset.removeAttribute('hidden');
  reset.onClick.listen((_) => dropAgain = true);

  var previousTime = 0.0;
  effectAnimators.add((seconds) async {
    if (dropAgain) {
      dropAgain = false;
      await scene.reset();
    } else {
      await scene.step(seconds - previousTime);
    }
    previousTime = seconds;
  });
}
