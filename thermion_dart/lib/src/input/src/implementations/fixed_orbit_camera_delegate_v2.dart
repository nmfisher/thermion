import 'dart:async';
import 'dart:math' as math;
import 'package:vector_math/vector_math_64.dart';
import '../../../viewer/viewer.dart';
import '../../input.dart';
import 'frame_hook_registration.dart';

class OrbitInputHandlerDelegate extends InputHandlerDelegate {
  final View view;

  /// When supplied, apply accumulated input on the app's next frame.
  final FilamentApp? app;
  late final FrameHookRegistration? _frameHook;
  bool _disposed = false;
  final InputSensitivityOptions sensitivity;
  final Vector3 targetPoint;
  final double minZoomDistance;
  final double maxZoomDistance;
  final worldUp = Vector3(0, 1, 0);

  double _radius;
  double _lastPinchScale = 1.0;
  double _pendingScale = 1.0;
  double _pendingRadius = 0;
  double _pendingAzimuth = 0;
  double _pendingElevation = 0;
  Future<void>? _applying;
  double _azimuth; // Angle around worldUp (Y-axis), in radians
  double _elevation; // Angle above the XZ plane (around local X-axis), in radians

  ThermionEntity? _orbitCameraEntity;
  bool _isMouseDown = false;

  Vector2? _lastPointerPosition;

  final bool moveOnHover;

  /// When [viewer] is supplied, pending input is discarded before [viewer]
  /// destroys its cameras and [view], even if this delegate is not disposed.
  OrbitInputHandlerDelegate(
    this.view, {
    this.app,
    ThermionViewer? viewer,
    this.sensitivity = const InputSensitivityOptions(),
    Vector3? targetPoint,
    this.minZoomDistance = 1.0,
    this.maxZoomDistance = 100.0,
    this.moveOnHover = false,
  }) : targetPoint = targetPoint ?? Vector3.zero(),
       _radius = (minZoomDistance + maxZoomDistance) / 2, // Initial default radius
       _azimuth = 0.0,
       _elevation = math.pi / 4 {
    final app = this.app;
    _frameHook = app == null
        ? null
        : FrameHookRegistration(app, _applyPending, viewer: viewer, onViewerDisposed: dispose);
  }

  bool get _hasPending => _pendingAzimuth != 0 || _pendingElevation != 0 || _pendingRadius != 0 || _pendingScale != 1.0;

  Future<void> _initializeFromCamera(Camera activeCamera) async {
    final currentModelMatrix = await activeCamera.getModelMatrix();
    final cameraPosition = currentModelMatrix.getTranslation();
    final directionToCamera = cameraPosition - targetPoint;

    _radius = directionToCamera.length;
    _radius = _radius.clamp(minZoomDistance, maxZoomDistance);

    if (_radius < 0.001) {
      _radius = minZoomDistance;
      _azimuth = 0.0;
      _elevation = math.pi / 4;
    } else {
      final dirToCameraNormalized = directionToCamera.normalized();
      // Elevation: angle with the XZ plane (plane perpendicular to worldUp)
      // Assuming worldUp is (0,1,0), elevation is asin(y)
      _elevation = math.asin(dirToCameraNormalized.dot(worldUp));

      // Azimuth: angle in the XZ plane.
      // Project dirToCameraNormalized onto the plane perpendicular to worldUp
      Vector3 projectionOnPlane = (dirToCameraNormalized - worldUp * math.sin(_elevation)).normalized();
      if (projectionOnPlane.length2 < 0.0001 && worldUp.dot(Vector3(0, 0, 1)).abs() < 0.99) {
        // looking straight up/down, pick a default reference for azimuth
        projectionOnPlane = Vector3(0, 0, 1); // if worldUp is Y, project onto XZ plane
      } else if (projectionOnPlane.length2 < 0.0001) {
        // if worldUp is Z, project onto XY plane
        projectionOnPlane = Vector3(1, 0, 0);
      }

      // Define a reference vector in the plane (e.g., world X-axis or Z-axis)
      // Let's use world Z-axis as the 0-azimuth reference, if not aligned with worldUp
      Vector3 referenceAzimuthVector = Vector3(0, 0, 1);
      if (worldUp.dot(referenceAzimuthVector).abs() > 0.99) {
        // If worldUp is Z, use X instead
        referenceAzimuthVector = Vector3(1, 0, 0);
      }
      // Ensure referenceAzimuthVector is also in the plane
      referenceAzimuthVector = (referenceAzimuthVector - worldUp * referenceAzimuthVector.dot(worldUp)).normalized();

      _azimuth = math.atan2(
        referenceAzimuthVector.cross(projectionOnPlane).dot(worldUp),
        projectionOnPlane.dot(referenceAzimuthVector),
      );
    }
    _elevation = _elevation.clamp(-math.pi / 2 + 0.01, math.pi / 2 - 0.01); // Clamp elevation
    _orbitCameraEntity = activeCamera.getEntity();
  }

  @override
  Future<void> handle(List<InputEvent> events) async {
    if (_disposed) return;
    for (final event in events) {
      switch (event) {
        case ScrollEvent(delta: final scrollDelta):
          _pendingRadius += sensitivity.scrollWheelSensitivity * scrollDelta;
          break;

        case MouseEvent(
          type: final type,
          button: final button,
          localPosition: final localPosition,
          // delta: final mouseDelta // Using localPosition to calculate delta from _lastPointerPosition
        ):
          switch (type) {
            case MouseEventType.buttonDown:
              if (button == MouseButton.left) {
                // Typically left mouse button for orbit
                _isMouseDown = true;
                _lastPointerPosition = localPosition;
              }
              break;
            case MouseEventType.buttonUp:
              if (button == MouseButton.left) {
                _isMouseDown = false;
                _lastPointerPosition = null;
              }
              break;
            case MouseEventType.move:
            case MouseEventType.hover: // Some systems might only send hover when no buttons pressed
              if (event.type == MouseEventType.hover && !moveOnHover) {
                continue;
              }
              if (_isMouseDown && _lastPointerPosition != null) {
                final dragDelta = localPosition - _lastPointerPosition!;
                // X-drag affects azimuth, Y-drag affects elevation
                _pendingAzimuth -= dragDelta.x * sensitivity.mouseSensitivity; // Invert X for natural feel
                _pendingElevation -= dragDelta.y * sensitivity.mouseSensitivity; // Invert Y for natural feel
                _lastPointerPosition = localPosition;
              } else if (type == MouseEventType.hover) {
                // Allow hover to set initial if not dragging
                _lastPointerPosition = localPosition;
              }
              break;
          }
          break;
        case TouchEvent(type: final type, localPosition: _, delta: _):
          switch (type) {
            case TouchEventType.tap:
              break;
            default:
              break;
          }
          break;

        case ScaleStartEvent():
          _lastPinchScale = 1.0;
        case ScaleUpdateEvent(
          numPointers: final numPointers,
          scale: final scaleFactor,
          localFocalPoint: _,
          localFocalPointDelta: final localFocalPointDelta,
        ):
          if (numPointers == 1) {
            _pendingAzimuth -= localFocalPointDelta!.$1 * sensitivity.touchSensitivity;
            _pendingElevation -= localFocalPointDelta.$2 * sensitivity.touchSensitivity;
          } else if (scaleFactor > 0) {
            // Flutter reports cumulative scale. Compose this increment with
            // scroll deltas in event order, even across frame boundaries.
            final ratio = scaleFactor / _lastPinchScale;
            _pendingScale *= ratio;
            _pendingRadius *= ratio;
            _lastPinchScale = scaleFactor;
          }
        case ScaleEndEvent():
          _lastPinchScale = 1.0;
        default:
          break;
      }
    }

    final frameHook = _frameHook;
    if (frameHook == null) {
      await _applyPending();
    } else {
      await frameHook.update(_hasPending);
    }
  }

  Future<void> _applyPending() async {
    try {
      await _applyPendingOnce();
    } finally {
      // Do not await: the app defers registration changes until hooks finish.
      unawaited(_frameHook?.update(_hasPending));
    }
  }

  Future<void> _applyPendingOnce() async {
    while (_applying != null) {
      await _applying;
    }
    if (_disposed || !_hasPending) return;

    final update = _updateCamera(_pendingAzimuth, _pendingElevation, _pendingRadius, _pendingScale);
    _pendingAzimuth = _pendingElevation = _pendingRadius = 0;
    _pendingScale = 1.0;
    _applying = update;
    try {
      await update;
    } finally {
      _applying = null;
    }
  }

  Future<void> _updateCamera(double azimuth, double elevation, double radiusDelta, double scale) async {
    final Camera? activeCamera = await view.getCamera();
    if (activeCamera == null) {
      _orbitCameraEntity = null;
      _isMouseDown = false;
      _lastPointerPosition = null;
      _lastPinchScale = 1.0;
      return;
    }
    if (_orbitCameraEntity != activeCamera.getEntity()) await _initializeFromCamera(activeCamera);

    _azimuth += azimuth;
    _elevation += elevation;
    _radius = _radius * scale + radiusDelta;
    var radius = _radius;

    // Clamp parameters
    _elevation = _elevation.clamp(-math.pi / 2 + 0.01, math.pi / 2 - 0.01); // Prevent gimbal lock at poles
    radius = radius.clamp(minZoomDistance, maxZoomDistance);
    _azimuth = _azimuth % (2 * math.pi); // Keep azimuth within 0-2PI range (optional)

    final double xOffset = radius * math.cos(_elevation) * math.sin(_azimuth);
    final double yOffset = radius * math.sin(_elevation);
    final double zOffset = radius * math.cos(_elevation) * math.cos(_azimuth);

    Vector3 cameraPosition;
    if (worldUp.dot(Vector3(0, 1, 0)).abs() > 0.99) {
      // Standard Y-up
      cameraPosition = targetPoint + Vector3(xOffset, yOffset, zOffset);
    } else if (worldUp.dot(Vector3(0, 0, 1)).abs() > 0.99) {
      cameraPosition =
          targetPoint +
          Vector3(
            radius * math.cos(_elevation) * math.cos(_azimuth), // x
            radius * math.cos(_elevation) * math.sin(_azimuth), // y
            radius * math.sin(_elevation), // z
          );
    } else {
      cameraPosition = targetPoint + Vector3(xOffset, yOffset, zOffset);
    }

    final modelMatrix = makeViewMatrix(cameraPosition, targetPoint, worldUp)..invert();

    await activeCamera.setModelMatrix(modelMatrix);
  }

  /// Discards pending input, unregisters the frame hook and waits for any
  /// camera update in progress. Viewer disposal does this automatically when
  /// the delegate was created with a viewer.
  @override
  Future<void> dispose() async {
    _disposed = true;
    _pendingAzimuth = _pendingElevation = _pendingRadius = 0;
    _pendingScale = 1.0;
    await _frameHook?.close();
    await _applying;
  }
}
