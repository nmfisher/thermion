import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart';

import '../bindings/src/thermion_dart_js_interop.g.dart' as js;
import 'canvas_viewport.dart';

WebCanvasViewport observeCanvas(String id, {CanvasSizeResolver? resolveSize}) {
  final canvas = document.getElementById(id) as HTMLCanvasElement;
  return _WebCanvasViewport(canvas, resolveSize: resolveSize);
}

void setCanvasDrawingBufferSize(String id, int width, int height) {
  final trimmed = id.trim();
  if (trimmed.isEmpty || trimmed == '#') {
    throw ArgumentError.value(id, 'id', 'must be a non-empty canvas id or #id selector');
  }
  if (width <= 0) {
    throw ArgumentError.value(width, 'width', 'must be positive');
  }
  if (height <= 0) {
    throw ArgumentError.value(height, 'height', 'must be positive');
  }
  final selector = trimmed.startsWith('#') ? trimmed : '#$trimmed';
  // Emscripten forwards the resize to the thread that owns the canvas.
  final lib = js.NativeLibrary.instance;
  final stack = lib.stackSave();
  try {
    js.Thermion_setCanvasElementSize(js.StringUtils(selector).toNativeUtf8(), width, height);
  } finally {
    lib.stackRestore(stack);
  }
}

(int, int) _resolveCanvasSize(int cssWidth, int cssHeight, CanvasSizeResolver? resolveSize) {
  if (resolveSize == null) {
    return (cssWidth, cssHeight);
  }
  return resolveSize(cssWidth, cssHeight, window.devicePixelRatio);
}

class _WebCanvasViewport implements WebCanvasViewport {
  final String _selector;
  final CanvasSizeResolver? _resolveSize;
  @override
  final (int, int) initialSize;
  late final ResizeObserver _observer;
  late (int, int) _layoutSize;
  late (int, int)? _appliedSize = initialSize;
  Future<void>? _updating;
  bool _disposed = false;

  _WebCanvasViewport(HTMLCanvasElement canvas, {CanvasSizeResolver? resolveSize})
    : _selector = '#${canvas.id}',
      _resolveSize = resolveSize,
      initialSize = _initialBufferSize(canvas, resolveSize) {
    _layoutSize = (math.max(1, canvas.clientWidth), math.max(1, canvas.clientHeight));
    if (resolveSize != null) _preserveIntrinsicLayout(canvas);
    canvas.width = initialSize.$1;
    canvas.height = initialSize.$2;
    _observer = ResizeObserver(
      ((JSArray<ResizeObserverEntry> entries, ResizeObserver _) {
        final rect = entries.toDart.first.contentRect;
        _layoutSize = (rect.width.round(), rect.height.round());
      }).toJS,
    )..observe(canvas);
  }

  static void _preserveIntrinsicLayout(HTMLCanvasElement canvas) {
    // Before worker transfer, check which CSS dimensions depend on the bitmap.
    // A resolver can start at 1x, so its initial size alone can't tell us.
    final style = window.getComputedStyle(canvas);
    final width = style.width;
    final height = style.height;
    final bitmapWidth = canvas.width;
    final bitmapHeight = canvas.height;
    canvas.width = bitmapWidth == 0 ? 1 : 0;
    canvas.height = bitmapHeight == 0 ? 1 : 0;
    // A hidden canvas reports "auto" until it enters layout.
    final intrinsicWidth = width == 'auto' || style.width != width;
    final intrinsicHeight = height == 'auto' || style.height != height;
    if (intrinsicWidth != intrinsicHeight && bitmapWidth > 0 && bitmapHeight > 0) {
      // Let a responsive CSS dimension keep driving the other axis.
      canvas.style.aspectRatio = '$bitmapWidth / $bitmapHeight';
      return;
    }
    // Otherwise ResizeObserver would feed each scaled size back to the resolver.
    if (intrinsicWidth) canvas.style.width = width == 'auto' ? '${bitmapWidth}px' : width;
    if (intrinsicHeight) canvas.style.height = height == 'auto' ? '${bitmapHeight}px' : height;
  }

  static (int, int) _initialBufferSize(HTMLCanvasElement canvas, CanvasSizeResolver? resolveSize) {
    final cssWidth = math.max(1, canvas.clientWidth);
    final cssHeight = math.max(1, canvas.clientHeight);
    final size = _resolveCanvasSize(cssWidth, cssHeight, resolveSize);
    if (size.$1 <= 0 || size.$2 <= 0) {
      throw ArgumentError('resolveSize must return positive dimensions, got ${size.$1}x${size.$2}');
    }
    return size;
  }

  @override
  Future<void> resizeIfNeeded(Future<void> Function(int width, int height) setViewport) async {
    final updating = _updating;
    if (updating != null) return updating;
    if (_disposed) return;

    final (cssWidth, cssHeight) = _layoutSize;
    if (cssWidth <= 0 || cssHeight <= 0) return;

    final size = _resolveCanvasSize(cssWidth, cssHeight, _resolveSize);
    final (width, height) = size;
    if (size == _appliedSize || width <= 0 || height <= 0) return;

    // The bitmap and view can temporarily differ if the viewport update fails.
    _appliedSize = null;
    setCanvasDrawingBufferSize(_selector, width, height);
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
