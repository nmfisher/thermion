import '../input_types.dart';

/// Gizmo translation and rotation use absolute screen positions relative to
/// the drag start. Keep only the last sample between ordered input boundaries.
class GizmoInputQueue {
  GizmoInputQueue(this._process);

  final Future<void> Function(InputEvent) _process;
  MouseEvent? _motion;
  ScrollEvent? _scroll;
  Future<void> _tail = Future.value();

  Future<void> add(List<InputEvent> events) {
    List<InputEvent>? ready;
    for (final event in events) {
      switch (event) {
        case MouseEvent(type: MouseEventType.move || MouseEventType.hover):
          _motion = event;
        case ScrollEvent():
          _scroll = event;
        case MouseEvent(type: MouseEventType.buttonDown || MouseEventType.buttonUp, button: MouseButton.left || null):
          ready ??= <InputEvent>[];
          if (_motion case final motion?) ready.add(motion);
          _motion = null;
          ready.add(event);
        default:
          break;
      }
    }
    final pending = ready;
    if (pending == null) return _tail;
    return _schedule(() async {
      for (final event in pending) {
        await _process(event);
      }
    });
  }

  Future<void> flush() {
    // Motion already uses the current camera, including any zoom applied by
    // the camera's frame hook. A scroll-only frame still refreshes the scale.
    final event = _motion ?? _scroll;
    _motion = null;
    _scroll = null;
    return event == null ? _tail : _schedule(() => _process(event));
  }

  Future<void> discard({Future<void> Function()? then}) {
    _motion = null;
    _scroll = null;
    return then == null ? _tail : _schedule(then);
  }

  Future<void> _schedule(Future<void> Function() action) {
    final work = _tail.then((_) => action());
    // Report failures to this caller without poisoning later input.
    _tail = work.catchError((Object _) {});
    return work;
  }
}
