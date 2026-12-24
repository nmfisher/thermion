import 'dart:async';
import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:thermion_dart/src/input/src/implementations/fixed_orbit_camera_delegate_v2.dart';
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
  @override
  Future<Camera> getCamera() async {
    lookups++;
    return active;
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

void main() {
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

    test('$name registers a frame hook only while input is pending', () async {
      final viewer = _Viewer();
      final handler = create(viewer);
      expect(viewer.app.hooks, isEmpty);
      await handler.handle(_scroll());
      expect(viewer.app.hooks, hasLength(1));
      await _frame(viewer);
      // An undisposed handler, such as one replaced by a rebuild, is no
      // longer referenced by the app.
      expect(viewer.app.hooks, isEmpty);
      expect(viewer.view.active.writes, 1);

      await handler.handle(_scroll());
      expect(viewer.app.hooks, hasLength(1));
      await _frame(viewer);
      expect(viewer.app.hooks, isEmpty);
      expect(viewer.view.active.writes, 2);
      await handler.dispose();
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

  test('flight keeps its frame hook while a key is held', () async {
    final viewer = _Viewer();
    final handler = DelegateInputHandler.flight(viewer);
    await handler.handle(KeyEvent(KeyEventType.down, LogicalKey.w, PhysicalKey.w));
    await _frame(viewer);
    await _frame(viewer);
    expect(viewer.view.active.writes, 2);
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(4.8, 1e-8));
    expect(viewer.app.hooks, hasLength(1));

    await handler.handle(KeyEvent(KeyEventType.up, LogicalKey.w, PhysicalKey.w));
    expect(viewer.app.hooks, isEmpty);
    await handler.dispose();
  });
}
