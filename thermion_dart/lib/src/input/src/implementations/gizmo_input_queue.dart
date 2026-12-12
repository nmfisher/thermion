import '../input_types.dart';

/// Gizmo translation and rotation use absolute screen positions relative to
/// the drag start. Keep only the last sample between ordered input boundaries.
class GizmoInputQueue {
  GizmoInputQueue(this._process);

  final Future<void> Function(InputEvent) _process;
  MouseEvent? _motion;
  Future<void> _tail = Future.value();

  Future<void> add(List<InputEvent> events) {
    List<InputEvent>? ready;
    for (final event in events) {
      if (event is MouseEvent && (event.type == MouseEventType.move || event.type == MouseEventType.hover)) {
        _motion = event;
      } else {
        ready ??= <InputEvent>[];
        if (_motion != null) ready.add(_motion!);
        _motion = null;
        ready.add(event);
      }
    }
    return ready == null ? _tail : _schedule(ready);
  }

  Future<void> flush() {
    final motion = _motion;
    _motion = null;
    return motion == null ? _tail : _schedule([motion]);
  }

  Future<void> discard() {
    _motion = null;
    return _tail;
  }

  Future<void> _schedule(List<InputEvent> ready) {
    final work = _tail.then((_) async {
      for (final event in ready) {
        await _process(event);
      }
    });
    // Report failures to this caller without poisoning later input.
    _tail = work.catchError((Object _) {});
    return work;
  }
}
