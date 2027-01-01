import 'dart:async';
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:thermion_dart/src/input/src/implementations/fixed_orbit_camera_delegate_v2.dart';
import 'package:thermion_dart/src/input/src/implementations/free_flight_camera_delegate_v2.dart';
import 'package:thermion_dart/thermion_dart.dart';

class _Camera implements Camera {
  final int entity;
  Matrix4 matrix;
  int writes = 0;
  Completer<void>? writeGate;
  _Camera(this.entity, Vector3 position) : matrix = Matrix4.translation(position);
  @override
  int getEntity() => entity;
  @override
  Future<Matrix4> getModelMatrix() async => matrix.clone();
  @override
  Future<void> setModelMatrix(Matrix4 value) async {
    await writeGate?.future;
    writes++;
    matrix = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _View implements View {
  var active = _Camera(1, Vector3(0, 0, 5));
  int lookups = 0;
  bool cameraAttached = true;

  @override
  Future<Camera?> getCamera() async {
    lookups++;
    return cameraAttached ? active : null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _App implements FilamentApp {
  final hooks = <Future Function()>[];
  @override
  Future registerRequestFrameHook(Future Function() hook) async => hooks.add(hook);
  @override
  Future unregisterRequestFrameHook(Future Function() hook) async => hooks.remove(hook);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Viewer implements ThermionViewer {
  @override
  final _View view = _View();
  @override
  final _App app = _App();
  final _onDispose = <Future Function()>[];
  bool disposed = false;
  @override
  void onDispose(Future Function() callback) {
    if (disposed) throw ViewerDisposedException();
    _onDispose.add(callback);
  }

  /// Runs the callbacks that the real viewer runs before it destroys its
  /// cameras and view.
  Future<void> disposeViewer() async {
    disposed = true;
    for (final callback in _onDispose) {
      await callback();
    }
    _onDispose.clear();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ScrollEvent _scroll() => ScrollEvent(localPosition: Vector2.zero(), delta: 1);
ScaleUpdateEvent _pinch(double scale) => ScaleUpdateEvent(
  numPointers: 2,
  localFocalPoint: (0, 0),
  localFocalPointDelta: null,
  rotation: 0,
  scale: scale,
  horizontalScale: scale,
  verticalScale: scale,
);
MouseEvent _yaw(double radians) => MouseEvent(
  MouseEventType.move,
  null,
  Vector2.zero(),
  Vector2(radians / const InputSensitivityOptions().mouseSensitivity, 0),
);

/// Runs the hooks registered when the frame starts, then lets queued
/// registration changes finish.
Future<void> _frame(_Viewer viewer) async {
  for (final hook in viewer.app.hooks.toList()) {
    await hook();
  }
  await Future<void>.delayed(Duration.zero);
}

class _KeyTimer extends Stopwatch {
  int _elapsedUs = 0;

  @override
  int get elapsedMicroseconds => _elapsedUs;

  @override
  bool isRunning = false;

  @override
  void reset() => _elapsedUs = 0;

  @override
  void start() => isRunning = true;

  @override
  void stop() => isRunning = false;

  void advance(int microseconds) {
    if (isRunning) _elapsedUs += microseconds;
  }
}

void main() {
  final forwardDown = KeyEvent(KeyEventType.down, LogicalKey.w, PhysicalKey.w);
  final forwardUp = KeyEvent(KeyEventType.up, LogicalKey.w, PhysicalKey.w);

  test('held keys travel the same distance in one second at 30, 60 and 120 Hz', () async {
    for (final fps in [30, 60, 120]) {
      final viewer = _Viewer();
      final timer = _KeyTimer();
      final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, keyTimer: timer);
      await delegate.handle([forwardDown]);
      for (var frame = 1; frame <= fps; frame++) {
        timer.advance(
          frame * Duration.microsecondsPerSecond ~/ fps - (frame - 1) * Duration.microsecondsPerSecond ~/ fps,
        );
        await _frame(viewer);
      }
      expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 - 6, 1e-8));
      timer.advance(10000);
      await delegate.dispose();
      expect(timer.isRunning, isFalse);
      expect(timer.elapsedMicroseconds, 0);
    }
  });

  test('flight measures staggered movement keys from their individual presses', () async {
    final viewer = _Viewer();
    final timer = _KeyTimer();
    final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, keyTimer: timer);
    addTearDown(delegate.dispose);
    final rightDown = KeyEvent(KeyEventType.down, LogicalKey.d, PhysicalKey.d);

    await delegate.handle([forwardDown]);
    timer.advance(90000);
    await delegate.handle([rightDown]);
    timer.advance(5000);
    await delegate.handle([rightDown]); // Auto-repeat must not restart the key.
    timer.advance(5000);
    await _frame(viewer);

    final camera = viewer.view.active;
    expect(camera.writes, 1);
    expect(camera.matrix.getTranslation().z, closeTo(5 - 0.6, 1e-8));
    expect(camera.matrix.getTranslation().x, closeTo(0.06, 1e-8));

    await delegate.handle([forwardUp]);
    timer.advance(20000);
    await _frame(viewer);
    expect(camera.matrix.getTranslation().z, closeTo(5 - 0.6, 1e-8));
    expect(camera.matrix.getTranslation().x, closeTo(0.18, 1e-8));
  });

  test('flight caps held-key catch-up, leaves scroll unscaled and restarts timing on key down', () async {
    final viewer = _Viewer();
    final timer = _KeyTimer();
    final delegate = FreeFlightInputHandlerDelegateV2(
      viewer.view,
      viewer.app,
      keyTimer: timer,
      sensitivity: const InputSensitivityOptions(scrollWheelSensitivity: 1),
    );
    await delegate.handle([forwardDown, _scroll()]);
    timer.advance(2000000);
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 + 1 - 0.6, 1e-8));

    timer.advance(12000);
    await delegate.handle([forwardUp]);
    expect(timer.isRunning, isFalse);
    timer.advance(3000000);
    await delegate.handle([forwardDown]);
    await _frame(viewer);
    expect(viewer.view.active.writes, 1);
    await delegate.dispose();
  });

  test('holding Shift before W leaves the camera idle and starts timing at W down', () async {
    final viewer = _Viewer();
    final timer = _KeyTimer();
    final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, viewer: viewer, keyTimer: timer);
    await delegate.handle([KeyEvent(KeyEventType.down, LogicalKey.shiftLeft, PhysicalKey.shiftLeft)]);
    expect(timer.isRunning, isFalse);
    timer.advance(Duration.microsecondsPerSecond);
    await _frame(viewer);
    expect(viewer.view.lookups, 0);

    await delegate.handle([forwardDown]);
    expect(timer.isRunning, isTrue);
    timer.advance(8000);
    await delegate.handle([forwardDown]);
    timer.advance(8000);
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 - 0.096, 1e-8));

    await delegate.handle([forwardUp]);
    expect(timer.isRunning, isFalse);
    await _frame(viewer);
    expect(viewer.view.lookups, 1);

    await delegate.handle([forwardDown]);
    timer.advance(10000);
    await viewer.disposeViewer();
    expect(timer.isRunning, isFalse);
    expect(timer.elapsedMicroseconds, 0);
    expect(viewer.app.hooks, isEmpty);
  });

  test('flight keeps elapsed key time while a camera update is in flight', () async {
    final viewer = _Viewer();
    final timer = _KeyTimer();
    final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, keyTimer: timer);
    final camera = viewer.view.active;
    final writeGate = camera.writeGate = Completer<void>();
    await delegate.handle([forwardDown]);
    timer.advance(10000);
    final first = _frame(viewer);
    await Future<void>.delayed(Duration.zero);

    timer.advance(10000);
    await _frame(viewer);
    timer.advance(10000);
    await _frame(viewer);
    writeGate.complete();
    await first;
    expect(viewer.view.lookups, 1);

    await _frame(viewer);
    expect(camera.writes, 2);
    expect(camera.matrix.getTranslation().z, closeTo(5 - 0.18, 1e-8));
    await delegate.dispose();
  });

  test('flight clears held keys and timing when the camera is missing', () async {
    final viewer = _Viewer();
    viewer.view.cameraAttached = false;
    final timer = _KeyTimer();
    final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, keyTimer: timer);
    await delegate.handle([forwardDown]);
    timer.advance(10000);
    await _frame(viewer);
    expect(timer.isRunning, isFalse);
    expect(timer.elapsedMicroseconds, 0);

    viewer.view.cameraAttached = true;
    timer.advance(10000);
    await _frame(viewer);
    expect(viewer.view.lookups, 1);
    expect(viewer.view.active.writes, 0);
    await delegate.dispose();
  });

  for (final orbit in [true, false]) {
    test('${orbit ? "orbit" : "flight"} applies queued input once to the active camera', () async {
      const sensitivity = InputSensitivityOptions(scrollWheelSensitivity: 1);
      final viewer = _Viewer();
      final handler = orbit
          ? DelegateInputHandler.fixedOrbit(viewer, sensitivity: sensitivity)
          : DelegateInputHandler.flight(viewer, sensitivity: sensitivity);
      final original = viewer.view.active;
      await handler.handle(_scroll());
      await _frame(viewer);
      expect(original.writes, 1);
      expect(viewer.view.lookups, 1);

      await handler.handle(_scroll());
      await handler.handle(_scroll());
      expect(viewer.view.lookups, 1);
      // Change cameras between input and dispatch. Orbit must also pick up
      // the new camera's radius and azimuth.
      final next = _Camera(2, Vector3(3, 0, 4));
      viewer.view.active = next;
      await _frame(viewer);
      await _frame(viewer); // idle frame
      expect(viewer.view.lookups, 2);
      expect(original.writes, 1);
      expect(next.writes, 1);
      final position = next.matrix.getTranslation();
      expect(position.x, closeTo(orbit ? 4.2 : 3, 1e-8));
      expect(position.z, closeTo(orbit ? 5.6 : 6, 1e-8));
      await handler.dispose();
      expect(viewer.app.hooks, isEmpty);
    });
  }

  test('orbit preserves the order of pinch, scroll and pinch end within a frame', () async {
    final viewer = _Viewer();
    final handler = DelegateInputHandler.fixedOrbit(
      viewer,
      sensitivity: const InputSensitivityOptions(scrollWheelSensitivity: 1),
    );
    await handler.handle(_pinch(2));
    await handler.handle(_scroll());
    await handler.handle(_pinch(3));
    await handler.handle(ScaleEndEvent(numPointers: 0));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo((5 * 2 + 1) * 1.5, 1e-8));
    expect(viewer.view.active.writes, 1);
    await handler.dispose();
  });

  test('a directly constructed orbit delegate still applies input immediately', () async {
    final view = _View();
    final delegate = OrbitInputHandlerDelegate(view);
    await delegate.handle([_scroll()]);
    expect(view.active.writes, 1);
    await delegate.dispose();
  });

  group('flight replays input in order within a frame', () {
    Future<Vector3> run(List<InputEvent> events, {required bool sameFrame}) async {
      final viewer = _Viewer();
      final handler = DelegateInputHandler.flight(viewer);
      for (final event in events) {
        await handler.handle(event);
        if (!sameFrame) await _frame(viewer);
      }
      await _frame(viewer);
      await handler.dispose();
      return viewer.view.active.matrix.getTranslation();
    }

    for (final sameFrame in [false, true]) {
      final timing = sameFrame ? 'same frame' : 'separate frames';

      test('pinch zoom uses the distance after each update ($timing)', () async {
        final position = await run([
          ScaleStartEvent(numPointers: 2, localFocalPoint: (0, 0)),
          _pinch(1.25),
          _pinch(1.5),
        ], sameFrame: sameFrame);
        expect(position.z, closeTo(1.25, 1e-8));
      });

      test('translation follows an earlier rotation ($timing)', () async {
        final position = await run([_yaw(math.pi / 2), _scroll()], sameFrame: sameFrame);
        expect(position.x, closeTo(0.01, 1e-8));
        expect(position.y, closeTo(0, 1e-8));
        expect(position.z, closeTo(5, 1e-8));
      });
    }
  });

  for (final orbit in [true, false]) {
    final name = orbit ? 'orbit' : 'flight';
    DelegateInputHandler create(_Viewer viewer) =>
        orbit ? DelegateInputHandler.fixedOrbit(viewer) : DelegateInputHandler.flight(viewer);

    test('$name idle frames do not touch the camera', () async {
      final viewer = _Viewer();
      final handler = create(viewer);
      expect(viewer.app.hooks, hasLength(1));
      await _frame(viewer);
      expect(viewer.view.lookups, 0);
      expect(viewer.view.active.writes, 0);

      await handler.handle(_scroll());
      await _frame(viewer);
      await _frame(viewer);
      expect(viewer.view.lookups, 1);
      expect(viewer.view.active.writes, 1);
      await handler.dispose();
      expect(viewer.app.hooks, isEmpty);
    });

    test('$name dispose discards pending input', () async {
      final viewer = _Viewer();
      final handler = create(viewer);
      await handler.handle(_scroll());
      await handler.dispose();
      expect(viewer.app.hooks, isEmpty);
      await handler.handle(_scroll());
      expect(viewer.app.hooks, isEmpty);
      await _frame(viewer);
      expect(viewer.view.lookups, 0);
      expect(viewer.view.active.writes, 0);
    });

    test('$name discards pending input when the viewer is disposed', () async {
      final viewer = _Viewer();
      // Not disposed by its owner, as when a rebuild replaces it.
      final handler = create(viewer);
      await handler.handle(_scroll());
      expect(viewer.app.hooks, hasLength(1));
      await viewer.disposeViewer();
      expect(viewer.app.hooks, isEmpty);
      await handler.handle(_scroll());
      expect(viewer.app.hooks, isEmpty);
      await _frame(viewer);
      expect(viewer.view.lookups, 0);
      expect(viewer.view.active.writes, 0);
    });

    test('$name finishes an in-flight camera update before viewer cleanup continues', () async {
      final viewer = _Viewer();
      final handler = create(viewer);
      final camera = viewer.view.active;
      camera.writeGate = Completer<void>();
      await handler.handle(_scroll());
      final frame = _frame(viewer);
      await Future<void>.delayed(Duration.zero);
      var cleanupFinished = false;
      final cleanup = viewer.disposeViewer().then((_) => cleanupFinished = true);
      await Future<void>.delayed(Duration.zero);
      expect(cleanupFinished, isFalse);
      camera.writeGate!.complete();
      await cleanup;
      await frame;
      expect(camera.writes, 1);
      expect(viewer.app.hooks, isEmpty);
    });

    test('$name created for a disposed viewer ignores input', () async {
      final viewer = _Viewer();
      await viewer.disposeViewer();
      final handler = create(viewer);
      await handler.handle(_scroll());
      expect(viewer.app.hooks, isEmpty);
    });
  }

  test('flight moves each frame while a key is held and stops on key up', () async {
    final viewer = _Viewer();
    final timer = _KeyTimer();
    final handler = DelegateInputHandler(
      viewer: viewer,
      delegate: FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, viewer: viewer, keyTimer: timer),
    );
    await handler.handle(forwardDown);
    timer.advance(10000);
    await _frame(viewer);
    timer.advance(20000);
    await _frame(viewer);
    expect(viewer.view.active.writes, 2);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 - 0.18, 1e-8));

    await handler.handle(forwardUp);
    timer.advance(10000);
    await _frame(viewer);
    expect(viewer.view.active.writes, 2);
    await handler.dispose();
    expect(viewer.app.hooks, isEmpty);
  });

  test('orbit ignores focal jump when transitioning from 2 fingers to 1 finger', () async {
    final viewer = _Viewer();
    final handler = DelegateInputHandler.fixedOrbit(
      viewer,
      sensitivity: const InputSensitivityOptions(touchSensitivity: 0.1),
    );
    await handler.handle(ScaleStartEvent(numPointers: 2, localFocalPoint: (0, 0)));
    await handler.handle(_pinch(2.0));
    // Lift one finger: Flutter reports a large focal-point jump on the first 1-pointer update.
    await handler.handle(
      ScaleUpdateEvent(
        numPointers: 1,
        localFocalPoint: (100, 100),
        localFocalPointDelta: (100, 100),
        rotation: 0,
        scale: 1.0,
        horizontalScale: 1.0,
        verticalScale: 1.0,
      ),
    );
    await _frame(viewer);
    final posAfterLift = viewer.view.active.matrix.getTranslation();
    // Should have zoomed to z = 10 with no azimuth/elevation jump.
    expect(posAfterLift.x, closeTo(0, 1e-6));
    expect(posAfterLift.y, closeTo(0, 1e-6));
    expect(posAfterLift.z, closeTo(10, 1e-6));

    // Subsequent 1-pointer drag should rotate normally.
    await handler.handle(
      ScaleUpdateEvent(
        numPointers: 1,
        localFocalPoint: (110, 100),
        localFocalPointDelta: (10, 0),
        rotation: 0,
        scale: 1.0,
        horizontalScale: 1.0,
        verticalScale: 1.0,
      ),
    );
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().x.abs(), greaterThan(1.0));
    await handler.dispose();
  });

  test('orbit clamps radius state and ignores degenerate pinch scales', () async {
    final viewer = _Viewer();
    final handler = DelegateInputHandler.fixedOrbit(
      viewer,
      minimumDistance: 2.0,
      sensitivity: const InputSensitivityOptions(scrollWheelSensitivity: 1.0),
    );
    // Scroll far past minimumDistance (from z=5 by -10 -> clamped at 2).
    await handler.handle(ScrollEvent(localPosition: Vector2.zero(), delta: -10));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(2.0, 1e-6));

    // Scrolling back out by +1 must immediately move to 3.0 (no dead-zone debt).
    await handler.handle(ScrollEvent(localPosition: Vector2.zero(), delta: 1));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(3.0, 1e-6));

    // Degenerate pinch scales (0, NaN) must be ignored.
    await handler.handle(_pinch(0.0));
    await handler.handle(_pinch(double.nan));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(3.0, 1e-6));
    await handler.dispose();
  });

  test('orbit respects invertY, invertZoom, and invertPinch options', () async {
    final viewer = _Viewer();
    final handler = DelegateInputHandler.fixedOrbit(
      viewer,
      sensitivity: const InputSensitivityOptions(
        scrollWheelSensitivity: 1.0,
        mouseSensitivity: 0.1,
        invertY: true,
        invertZoom: true,
        invertPinch: true,
      ),
    );
    // invertZoom: +1 scroll moves closer (5 -> 4).
    await handler.handle(ScrollEvent(localPosition: Vector2.zero(), delta: 1));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(4.0, 1e-6));

    // invertPinch: scale=2 (spreading fingers) shrinks radius (4 -> 2).
    await handler.handle(ScaleStartEvent(numPointers: 2, localFocalPoint: (0, 0)));
    await handler.handle(_pinch(2.0));
    await handler.handle(ScaleEndEvent(numPointers: 0));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(2.0, 1e-6));

    // invertY: positive Y drag increases elevation (positive Y camera position).
    await handler.handle(MouseEvent(MouseEventType.buttonDown, MouseButton.left, Vector2(0, 0), Vector2.zero()));
    await handler.handle(MouseEvent(MouseEventType.move, MouseButton.left, Vector2(0, 5), Vector2(0, 5)));
    await handler.handle(MouseEvent(MouseEventType.buttonUp, MouseButton.left, Vector2(0, 5), Vector2.zero()));
    await _frame(viewer);
    expect(viewer.view.active.matrix.getTranslation().y, greaterThan(0.5));
    await handler.dispose();
  });
}
