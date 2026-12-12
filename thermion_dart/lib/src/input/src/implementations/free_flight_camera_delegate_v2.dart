import 'dart:async';
import 'package:vector_math/vector_math_64.dart';
import '../../../viewer/viewer.dart';
import '../../input.dart';

class FreeFlightInputHandlerDelegateV2 extends InputHandlerDelegate {
  final View view;
  final FilamentApp app;
  final InputSensitivityOptions sensitivity;
  final bool moveOnHover;

  final Stopwatch _keyTimer;
  final _heldKeys = <PhysicalKey>{};
  Vector2 _rotation = Vector2.zero();
  Vector3 _translation = Vector3.zero();
  double _zoom = 0;
  bool _applying = false;

  FreeFlightInputHandlerDelegateV2(
    this.view,
    this.app, {
    this.sensitivity = const InputSensitivityOptions(),
    this.moveOnHover = false,
    Stopwatch? keyTimer,
  }) : _keyTimer = keyTimer ?? Stopwatch() {
    app.registerRequestFrameHook(_handleFrame);
  }

  Future<void> _handleFrame() async {
    if (_applying || (_heldKeys.isEmpty && _rotation.length2 == 0 && _translation.length2 == 0 && _zoom == 0)) return;

    final translation = _translation;
    final rotation = _rotation;
    final zoom = _zoom;
    _translation = Vector3.zero();
    _rotation = Vector2.zero();
    _zoom = 0;
    // keySensitivity is the distance for one 60 Hz frame. Limit catch-up
    // after a pause and leave pointer deltas in their original units.
    final elapsedUs = _keyTimer.elapsedMicroseconds.clamp(0, 100000);
    _keyTimer.reset();
    final step = sensitivity.keySensitivity * elapsedUs * 60 / Duration.microsecondsPerSecond;
    for (final key in _heldKeys) {
      switch (key) {
        case PhysicalKey.w:
          translation.z -= step;
        case PhysicalKey.s:
          translation.z += step;
        case PhysicalKey.a:
          translation.x -= step;
        case PhysicalKey.d:
          translation.x += step;
        default:
          break;
      }
    }

    if (translation.length2 == 0 && rotation.length2 == 0 && zoom == 0) return;
    _applying = true;
    try {
      final Camera? camera = await view.getCamera();
      if (camera == null) {
        _heldKeys.clear();
        _scaleDelta = null;
        return;
      }
      final current = await camera.getModelMatrix();
      translation.z += zoom * current.getTranslation().length;
      final orientation =
          Quaternion.axisAngle(Vector3(0, 1, 0), rotation.x) * Quaternion.axisAngle(Vector3(1, 0, 0), rotation.y);
      await camera.setModelMatrix(current * Matrix4.compose(translation, orientation, Vector3.all(1)));
    } finally {
      _applying = false;
    }
  }

  double? _scaleDelta;

  @override
  Future<void> handle(List<InputEvent> events) async {
    for (final event in events) {
      switch (event) {
        case ScrollEvent(delta: final delta):
          _translation.z += sensitivity.scrollWheelSensitivity * delta;
        case MouseEvent(type: final type, button: _, localPosition: _, delta: final delta):
          switch (type) {
            case MouseEventType.hover:
              if (!moveOnHover) {
                continue;
              }
              _rotation += delta.scaled(sensitivity.mouseSensitivity);
            case MouseEventType.move:
              _rotation += delta.scaled(sensitivity.mouseSensitivity);
            default:
              break;
          }
          break;
        case TouchEvent(type: final type, delta: _):
          switch (type) {
            // case TouchEventType.move:
            //   rotation += delta!;
            case TouchEventType.tap:
            case TouchEventType.doubleTap:
              break;
          }
          break;
        case ScaleStartEvent(numPointers: _):
          _scaleDelta = 1;
          break;
        case ScaleUpdateEvent(
          numPointers: final numPointers,
          localFocalPoint: _,
          localFocalPointDelta: final localFocalPointDelta,
          scale: final scale,
        ):
          if (numPointers == 1) {
            _translation += Vector3(
              localFocalPointDelta!.$1 * sensitivity.touchSensitivity,
              localFocalPointDelta.$2 * sensitivity.touchSensitivity,
              0,
            );
          } else {
            _zoom += ((_scaleDelta ?? scale) - scale) * sensitivity.touchScaleSensitivity;
            _scaleDelta = scale;
          }
          break;
        case ScaleEndEvent(numPointers: _):
          break;
        case KeyEvent(type: final type, logicalKey: _, physicalKey: var physicalKey):
          switch (type) {
            case KeyEventType.down:
              if (_heldKeys.isEmpty) {
                _keyTimer
                  ..reset()
                  ..start();
              }
              _heldKeys.add(physicalKey);
            case KeyEventType.up:
              _heldKeys.remove(physicalKey);
              if (_heldKeys.isEmpty) _keyTimer.stop();
          }
          break;
      }
    }
  }

  @override
  Future dispose() async {
    await app.unregisterRequestFrameHook(_handleFrame);
    _heldKeys.clear();
  }
}
