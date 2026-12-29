import 'dart:async';
import 'package:test/test.dart';
import 'package:thermion_dart/src/input/src/implementations/gizmo_input_queue.dart';
import 'package:thermion_dart/thermion_dart.dart';

MouseEvent pointer(int x, [MouseEventType type = MouseEventType.move]) =>
    MouseEvent(type, MouseButton.left, Vector2(x.toDouble(), 0), Vector2.zero());

void main() {
  test('hover and drag bursts each use the latest position before the next boundary', () async {
    final calls = <int>[];
    final queue = GizmoInputQueue((event) async => calls.add((event as MouseEvent).localPosition.x.toInt()));
    for (var i = 0; i < 100; i++) {
      await queue.add([pointer(i, MouseEventType.hover)]);
    }
    expect(calls, isEmpty);
    await queue.flush();
    await queue.flush();
    await queue.add([pointer(100, MouseEventType.buttonDown), pointer(101), pointer(102)]);
    await queue.add([pointer(103, MouseEventType.buttonUp)]);
    await queue.flush();
    expect(calls, [99, 100, 102, 103]);
  });

  test('ignored events leave motion pending until the frame hook', () async {
    final calls = <InputEvent>[];
    final queue = GizmoInputQueue((event) async => calls.add(event));
    final latest = pointer(2);
    await queue.add([
      pointer(1),
      KeyEvent(KeyEventType.down, LogicalKey.w, PhysicalKey.w),
      MouseEvent(MouseEventType.buttonDown, MouseButton.right, Vector2.zero(), Vector2.zero()),
      latest,
      MouseEvent(MouseEventType.buttonUp, MouseButton.middle, Vector2.zero(), Vector2.zero()),
      TouchEvent(TouchEventType.tap, Vector2.zero(), null),
      ScaleStartEvent(numPointers: 2, localFocalPoint: (0, 0)),
      ScaleEndEvent(numPointers: 2),
    ]);
    expect(calls, isEmpty);
    await queue.flush();
    expect(calls, [latest]);
  });

  test('scroll bursts wait for the camera frame and share a refresh with motion', () async {
    var zoom = 0;
    final calls = <(InputEvent, int)>[];
    final queue = GizmoInputQueue((event) async => calls.add((event, zoom)));
    final scroll = ScrollEvent(localPosition: Vector2.zero(), delta: 1);
    final lastScroll = ScrollEvent(localPosition: Vector2.zero(), delta: 2);
    final button = pointer(1, MouseEventType.buttonUp);
    await queue.add([scroll, lastScroll, button]);
    expect(calls, [(button, 0)]);
    zoom = 2;
    await queue.flush();
    await queue.flush();
    expect(calls, [(button, 0), (lastScroll, 2)]);

    final move = pointer(2);
    await queue.add([move, scroll]);
    zoom = 3;
    await queue.flush();
    expect(calls, [(button, 0), (lastScroll, 2), (move, 3)]);

    await queue.add([scroll]);
    await queue.discard();
    await queue.flush();
    expect(calls, hasLength(3));
  });

  test('release waits for an in-flight drag and discarded samples never run', () async {
    final gate = Completer<void>();
    final calls = <int>[];
    final queue = GizmoInputQueue((event) async {
      calls.add((event as MouseEvent).localPosition.x.toInt());
      await gate.future;
    });
    await queue.add([pointer(1)]);
    final frame = queue.flush();
    final up = queue.add([pointer(2, MouseEventType.buttonUp)]);
    await Future<void>.delayed(Duration.zero);
    expect(calls, [1]);
    gate.complete();
    await Future.wait([frame, up]);
    await queue.add([pointer(3)]);
    await queue.discard();
    await queue.flush();
    expect(calls, [1, 2]);
  });
}
