import 'package:test/test.dart';
import 'package:thermion_dart/src/input/src/implementations/fixed_orbit_camera_delegate_v2.dart';
import 'package:thermion_dart/src/input/src/implementations/free_flight_camera_delegate_v2.dart';
import 'package:thermion_dart/thermion_dart.dart';

class _Camera implements Camera {
  final int entity;
  Matrix4 matrix;
  int writes = 0;
  _Camera(this.entity, Vector3 position) : matrix = Matrix4.translation(position);
  @override
  int getEntity() => entity;
  @override
  Future<Matrix4> getModelMatrix() async => matrix.clone();
  @override
  Future<void> setModelMatrix(Matrix4 value) async {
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

class _KeyTimer extends Stopwatch {
  @override
  int elapsedMicroseconds = 0;

  @override
  void reset() => elapsedMicroseconds = 0;
}

void main() {
  test('held keys travel the same distance in one second at 30, 60 and 120 Hz', () async {
    for (final fps in [30, 60, 120]) {
      final viewer = _Viewer();
      final timer = _KeyTimer();
      final delegate = FreeFlightInputHandlerDelegateV2(viewer.view, viewer.app, keyTimer: timer);
      await delegate.handle([KeyEvent(KeyEventType.down, LogicalKey.w, PhysicalKey.w)]);
      for (var frame = 1; frame <= fps; frame++) {
        timer.elapsedMicroseconds = frame * 1000000 ~/ fps - (frame - 1) * 1000000 ~/ fps;
        await viewer.app.hooks.single();
      }
      expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 - 6, 1e-8));
      await delegate.dispose();
    }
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
    final down = KeyEvent(KeyEventType.down, LogicalKey.w, PhysicalKey.w);
    await delegate.handle([down, _scroll()]);
    timer.elapsedMicroseconds = 2000000;
    await viewer.app.hooks.single();
    expect(viewer.view.active.matrix.getTranslation().z, closeTo(5 + 1 - 0.6, 1e-8));
    await delegate.handle([KeyEvent(KeyEventType.up, LogicalKey.w, PhysicalKey.w)]);
    timer.elapsedMicroseconds = 3000000;
    await delegate.handle([down]);
    await viewer.app.hooks.single();
    expect(viewer.view.active.writes, 1);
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
      await viewer.app.hooks.single();
      expect(original.writes, 1);
      expect(viewer.view.lookups, 1);

      await handler.handle(_scroll());
      await handler.handle(_scroll());
      expect(viewer.view.lookups, 1);
      // Change cameras between input and dispatch. Orbit must also pick up
      // the new camera's radius and azimuth.
      final next = _Camera(2, Vector3(3, 0, 4));
      viewer.view.active = next;
      await viewer.app.hooks.single();
      await viewer.app.hooks.single(); // idle frame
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
    await viewer.app.hooks.single();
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
}
