@TestOn('browser')
library;

// Browser coverage for #597: the requested WebGL2 context attributes reach the
// real canvas context created by Engine_create.
//
// The attributes can only be read back from the main thread when the engine
// creates the context on the calling thread (THERMION_WEB_MAIN_THREAD builds).
// Worker builds transfer the canvas before Emscripten creates its context, and
// the browser refuses getContext() on a transferred canvas, so those builds
// skip (the CI runtime-materials-web main-thread leg exercises the assertions).
import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:web/web.dart' as web;

import 'src/test_io.dart';

web.HTMLCanvasElement _createCanvas(String id) {
  final canvas = web.HTMLCanvasElement()
    ..id = id
    ..width = 64
    ..height = 64;
  web.document.body!.appendChild(canvas);
  return canvas;
}

web.WebGLContextAttributes? _contextAttributes(web.HTMLCanvasElement canvas) {
  final web.RenderingContext? context;
  try {
    context = canvas.getContext('webgl2');
  } catch (_) {
    // The canvas was transferred to the render worker; its context is created
    // in the worker and cannot be inspected from the main thread.
    return null;
  }
  if (context is! web.WebGL2RenderingContext) return null;
  return context.getContextAttributes();
}

void _expectAttributes(web.WebGLContextAttributes attrs, WebGLContextAttributes expected) {
  expect(attrs.alpha, expected.alpha, reason: 'alpha');
  expect(attrs.depth, expected.depth, reason: 'depth');
  expect(attrs.stencil, expected.stencil, reason: 'stencil');
  expect(attrs.antialias, expected.antialias, reason: 'antialias');
  expect(attrs.preserveDrawingBuffer, expected.preserveDrawingBuffer, reason: 'preserveDrawingBuffer');
  const powerPreferenceValues = ['default', 'low-power', 'high-performance'];
  expect(attrs.powerPreference, powerPreferenceValues[expected.powerPreference.index], reason: 'powerPreference');
}

Future<web.HTMLCanvasElement> _createAppOnCanvas(String id, WebGLContextAttributes? attributes) async {
  final canvas = _createCanvas(id);
  addTearDown(canvas.remove);
  await FFIFilamentApp.create(
    config: FFIFilamentConfig(
      loadResource: loadResourceBytes,
      backend: defaultTestBackend,
      webglContextAttributes: attributes,
    ),
    canvasSelector: '#$id',
  );
  addTearDown(FilamentApp.instance!.destroy);
  return canvas;
}

void main() {
  setUpAll(initTestBindings);

  test('custom WebGLContextAttributes reach the created WebGL2 context', () async {
    const attrs = WebGLContextAttributes(
      alpha: false,
      depth: false,
      stencil: false,
      antialias: false,
      preserveDrawingBuffer: true,
      powerPreference: WebGLPowerPreference.lowPower,
    );
    final canvas = await _createAppOnCanvas('ctx_attrs_custom', attrs);
    final actual = _contextAttributes(canvas);
    if (actual == null) {
      markTestSkipped('Worker engine transfers the canvas; attributes are inspected on the main-thread leg.');
      return;
    }
    _expectAttributes(actual, attrs);
  });

  test('omitting WebGLContextAttributes keeps the documented defaults', () async {
    const defaults = WebGLContextAttributes();
    final canvas = await _createAppOnCanvas('ctx_attrs_default', null);
    final actual = _contextAttributes(canvas);
    if (actual == null) {
      markTestSkipped('Worker engine transfers the canvas; attributes are inspected on the main-thread leg.');
      return;
    }
    _expectAttributes(actual, defaults);
  });
}
