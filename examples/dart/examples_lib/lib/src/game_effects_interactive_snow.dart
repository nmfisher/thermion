import 'dart:math' as math;

import 'package:thermion_dart/thermion_dart.dart';

import 'game_effects_environment.dart';
import 'game_effects_shared.dart';

SnowTrail? activeSnowTrail;

/// The gallery and headless runner share a deterministic walking path until
/// the first tap. The material fades and fills the last twelve impressions.
class SnowTrail {
  static const _interval = .45;
  static const _size = 9.0;
  final _prints = List.generate(12, (_) => Vector3.zero());
  int? _lastStep;
  int? _manualIndex;
  double _time = 0;
  bool _dirty = false;

  void reset() {
    _lastStep = null;
    _manualIndex = null;
  }

  /// Intersect the camera ray at normalised device coordinates with the snow.
  Future<void> tap(Camera camera, double x, double y) async {
    final projection = await camera.getProjectionMatrix();
    final pose = await camera.getModelMatrix();
    final eye = pose.getTranslation();
    final ray = pose.rotate3(Vector3(x / projection[0], y / projection[5], -1));
    if (ray.y.abs() < .0001) return;
    final distance = -eye.y / ray.y;
    if (distance <= 0) return;
    final p = eye + ray * distance;
    if (p.x.abs() > _size / 2 || p.z.abs() > _size / 2) return;
    final index = _manualIndex ?? ((_lastStep ?? -1) + 1) % _prints.length;
    _prints[index].setValues(p.x, p.z, _time);
    _manualIndex = (index + 1) % _prints.length;
    _dirty = true;
  }

  Future<void> _animate(MaterialInstance snow, double t) async {
    _time = t;
    final step = ((t + 1.2) / _interval).floor();
    if (_manualIndex == null && step != _lastStep) {
      for (var i = 0; i < _prints.length; i++) {
        final slot = (step - i) % _prints.length;
        final z = 2.5 - slot * .455;
        final x = .24 * math.sin(z * 1.25) + (slot.isEven ? -.17 : .17);
        _prints[slot].setValues(x, z, (step - i) * _interval - 1.2);
      }
      _lastStep = step;
      _dirty = true;
    }
    if (_dirty) {
      _dirty = false;
      await snow.setParameterFloat3Array('footprints', _prints);
    }
    await snow.setParameterFloat('time', t);
  }
}

Future<void> setupInteractiveSnow(ThermionViewer viewer,
    {required String assetsDir}) async {
  await environmentCamera(viewer, Vector3(1.25, 3.6, 2.68), Vector3.zero(),
      lens: 30, bloom: .035);
  final snow = await loadEffectMaterial(viewer,
      assetsDir: assetsDir, name: 'interactive_snow');
  await environmentSlider(snow, 'depth', 'Print depth', 1, 0, 1.5);
  await environmentSlider(snow, 'lifetime', 'Fill time (s)', 5, 1, 5.4);
  await viewer.createGeometry(
      subdividedPlane(
          width: SnowTrail._size,
          depth: SnowTrail._size,
          subdivisionsX: 250,
          subdivisionsZ: 250),
      materialInstances: [snow]);
  final trail = SnowTrail();
  activeSnowTrail = trail;
  await trail._animate(snow, 0);
  effectAnimators.add((t) => trail._animate(snow, t));
}
