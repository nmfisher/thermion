import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart';

import '../bindings/src/thermion_dart_js_interop.g.dart' as js;
import 'canvas_viewport.dart';

WebCanvasViewport observeCanvas(String id) {
  final canvas = document.getElementById(id) as HTMLCanvasElement;
  return _WebCanvasViewport(canvas);
}

class _WebCanvasViewport implements WebCanvasViewport {
  final String _selector;
  @override
  final (int, int) initialSize;
  late final ResizeObserver _observer;
  late (int, int) _layoutSize = initialSize;
  late (int, int)? _appliedSize = initialSize;
  Future<void>? _updating;
  bool _disposed = false;

  _WebCanvasViewport(HTMLCanvasElement canvas)
    : _selector = '#${canvas.id}',
      initialSize = (math.max(1, canvas.clientWidth), math.max(1, canvas.clientHeight)) {
    canvas.width = initialSize.$1;
    canvas.height = initialSize.$2;
    _observer = ResizeObserver(
      ((JSArray<ResizeObserverEntry> entries, ResizeObserver _) {
        final rect = entries.toDart.first.contentRect;
        _layoutSize = (rect.width.round(), rect.height.round());
      }).toJS,
    )..observe(canvas);
  }

  @override
  Future<void> resizeIfNeeded(Future<void> Function(int width, int height) setViewport) async {
    final updating = _updating;
    if (updating != null) return updating;
    final size = _layoutSize;
    final (width, height) = size;
    if (_disposed || size == _appliedSize || width <= 0 || height <= 0) return;

    // The bitmap and view can temporarily differ if the viewport update fails.
    _appliedSize = null;
    // Emscripten forwards the resize to the thread that owns the canvas.
    final lib = js.NativeLibrary.instance;
    final stack = lib.stackSave();
    try {
      js.Thermion_setCanvasElementSize(js.StringUtils(_selector).toNativeUtf8(), width, height);
    } finally {
      lib.stackRestore(stack);
    }
    try {
      _updating = setViewport(width, height);
      await _updating;
      _appliedSize = size;
    } finally {
      _updating = null;
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _observer.disconnect();
    await _updating;
  }
}
