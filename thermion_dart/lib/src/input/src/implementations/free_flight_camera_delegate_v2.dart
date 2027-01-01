import 'dart:async';

import 'package:vector_math/vector_math_64.dart';

import '../../../viewer/viewer.dart';
import '../../input.dart';

/// A camera-local step. Steps are replayed in input order on the next frame.
class _FlightStep {
  /// A transform to multiply onto the camera's model matrix.
  final Matrix4? transform;

  /// Moves along the camera's local Z axis by this multiple of the camera's
  /// distance from the origin at this point in the sequence.
  final double zoom;

  _FlightStep.transform(Matrix4 this.transform) : zoom = 0;
  _FlightStep.zoom(this.zoom) : transform = null;
}

class FreeFlightInputHandlerDelegateV2 extends InputHandlerDelegate {
  final View view;
  final FilamentApp app;
  final InputSensitivityOptions sensitivity;
  final bool moveOnHover;

  final Stopwatch _keyTimer;
  // Each key contributes from its own press or the last applied frame.
  final _heldSinceUs = <PhysicalKey, int>{};
  final _steps = <_FlightStep>[];
  Future<void>? _applying;
  bool _disposed = false;

  /// When [viewer] is supplied, pending input is discarded before [viewer]
  /// destroys its cameras and [view], even if this delegate is not disposed.
  FreeFlightInputHandlerDelegateV2(
    this.view,
    this.app, {
    ThermionViewer? viewer,
    this.sensitivity = const InputSensitivityOptions(),
    this.moveOnHover = false,
    Stopwatch? keyTimer,
  }) : _keyTimer = keyTimer ?? Stopwatch() {
    if (viewer != null) {
      try {
        viewer.onDispose(dispose);
      } on ViewerDisposedException {
        _disposed = true;
      }
    }
    if (!_disposed) {
      unawaited(app.registerRequestFrameHook(_handleFrame));
    }
  }

  bool get _hasWork => _heldSinceUs.isNotEmpty || _steps.isNotEmpty;

  void _addTransform(Matrix4 transform) {
    final last = _steps.isEmpty ? null : _steps.last.transform;
    if (last != null) {
      last.multiply(transform);
    } else {
      _steps.add(_FlightStep.transform(transform));
    }
  }

  void _addTranslation(Vector3 translation) {
    if (translation.length2 > 0) _addTransform(Matrix4.translation(translation));
  }

  void _addRotation(Vector2 rotation) {
    if (rotation.length2 == 0) return;
    final orientation =
        Quaternion.axisAngle(Vector3(0, 1, 0), rotation.x) * Quaternion.axisAngle(Vector3(1, 0, 0), rotation.y);
    _addTransform(Matrix4.compose(Vector3.zero(), orientation, Vector3.all(1)));
  }

  Future<void> _handleFrame() async {
    if (_applying != null || _disposed || !_hasWork) return;
    final steps = List.of(_steps);
    _steps.clear();
    if (_heldSinceUs.isNotEmpty) {
      final nowUs = _keyTimer.elapsedMicroseconds;
      final keyTranslation = Vector3.zero();
      _heldSinceUs.updateAll((key, sinceUs) {
        // keySensitivity is the distance for one 60 Hz frame.
        // Cap catch-up after a pause at 100 ms per key.
        final elapsedUs = (nowUs - sinceUs).clamp(0, 100000);
        final step = sensitivity.keySensitivity * elapsedUs * 60 / Duration.microsecondsPerSecond;
        switch (key) {
          case PhysicalKey.w:
            keyTranslation.z -= step;
          case PhysicalKey.s:
            keyTranslation.z += step;
          case PhysicalKey.a:
            keyTranslation.x -= step;
          case PhysicalKey.d:
            keyTranslation.x += step;
          default:
            break;
        }
        return nowUs;
      });
      if (keyTranslation.length2 > 0) steps.add(_FlightStep.transform(Matrix4.translation(keyTranslation)));
    }
    if (steps.isEmpty) return;

    final applying = _apply(steps);
    _applying = applying;
    try {
      await applying;
    } finally {
      _applying = null;
    }
  }

  void _clearHeldKeys() {
    _heldSinceUs.clear();
    _keyTimer
      ..stop()
      ..reset();
  }

  Future<void> _apply(List<_FlightStep> steps) async {
    final Camera? camera = await view.getCamera();
    if (camera == null) {
      _clearHeldKeys();
      _scaleDelta = null;
      return;
    }
    // Read and write the camera once, but apply each step in input order.
    final matrix = await camera.getModelMatrix();
    for (final step in steps) {
      final transform = step.transform ?? Matrix4.translationValues(0, 0, step.zoom * matrix.getTranslation().length);
      matrix.multiply(transform);
    }
    await camera.setModelMatrix(matrix);
  }

  double? _scaleDelta;

  @override
  Future<void> handle(List<InputEvent> events) async {
    if (_disposed) return;
    final ySign = sensitivity.invertY ? -1.0 : 1.0;
    final zoomSign = sensitivity.invertZoom ? -1.0 : 1.0;
    final pinchSign = sensitivity.invertPinch ? -1.0 : 1.0;
    for (final event in events) {
      switch (event) {
        case ScrollEvent(delta: final delta):
          _addTranslation(Vector3(0, 0, zoomSign * sensitivity.scrollWheelSensitivity * delta));
        case MouseEvent(type: final type, button: _, localPosition: _, delta: final delta):
          switch (type) {
            case MouseEventType.hover:
              if (!moveOnHover) {
                continue;
              }
              _addRotation(
                Vector2(delta.x * sensitivity.mouseSensitivity, ySign * delta.y * sensitivity.mouseSensitivity),
              );
            case MouseEventType.move:
              _addRotation(
                Vector2(delta.x * sensitivity.mouseSensitivity, ySign * delta.y * sensitivity.mouseSensitivity),
              );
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
            _addTranslation(
              Vector3(
                localFocalPointDelta!.$1 * sensitivity.touchSensitivity,
                localFocalPointDelta.$2 * sensitivity.touchSensitivity,
                0,
              ),
            );
          } else {
            final zoom = pinchSign * ((_scaleDelta ?? scale) - scale) * sensitivity.touchScaleSensitivity;
            if (zoom != 0) _steps.add(_FlightStep.zoom(zoom));
            _scaleDelta = scale;
          }
          break;
        case ScaleEndEvent(numPointers: _):
          break;
        case KeyEvent(type: final type, physicalKey: final physicalKey):
          if (!const {PhysicalKey.w, PhysicalKey.a, PhysicalKey.s, PhysicalKey.d}.contains(physicalKey)) break;
          switch (type) {
            case KeyEventType.down:
              if (_heldSinceUs.isEmpty) {
                _keyTimer
                  ..reset()
                  ..start();
              }
              _heldSinceUs.putIfAbsent(physicalKey, () => _keyTimer.elapsedMicroseconds);
            case KeyEventType.up:
              if (_heldSinceUs.remove(physicalKey) != null && _heldSinceUs.isEmpty) _keyTimer.stop();
          }
          break;
      }
    }
  }

  /// Discards pending input, unregisters the frame hook and waits for any
  /// camera update in progress. Viewer disposal does this automatically when
  /// the delegate was created with a viewer.
  @override
  Future dispose() async {
    if (_disposed) {
      await _applying;
      return;
    }
    _disposed = true;
    _clearHeldKeys();
    _steps.clear();
    await app.unregisterRequestFrameHook(_handleFrame);
    await _applying;
  }
}
