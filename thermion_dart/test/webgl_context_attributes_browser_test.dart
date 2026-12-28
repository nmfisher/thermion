@TestOn('browser')
library;

// Browser coverage for #597: the requested WebGL2 context attributes reach the
// real canvas context created by Engine_create.
//
// MAIN-THREAD WEB BUILDS ONLY (web_variant: main_thread). The attributes can
// only be read back when the engine creates the context on the calling thread.
// Worker builds transfer the canvas before Emscripten creates its context and
// the browser refuses getContext() on a transferred canvas, so CI runs this
// file only on the runtime-materials-web main-thread leg. Here a missing or
// non-WebGL2 context is a failure, not a skip.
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

web.WebGLContextAttributes _contextAttributes(web.HTMLCanvasElement canvas) {
  // getContext() returns the context Engine_create already made on this canvas.
  final context = canvas.getContext('webgl2');
  expect(context, isA<web.WebGL2RenderingContext>(), reason: 'engine must create a WebGL2 context on the canvas');
  final attrs = (context as web.WebGL2RenderingContext).getContextAttributes();
  expect(attrs, isNotNull, reason: 'a live WebGL2 context reports its attributes');
  return attrs!;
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
  addTearDown(() => canvas.remove());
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
      // Every field differs from the default so an ignored option fails.
      antialias: true,
      preserveDrawingBuffer: true,
      powerPreference: WebGLPowerPreference.lowPower,
    );
    final canvas = await _createAppOnCanvas('ctx_attrs_custom', attrs);
    _expectAttributes(_contextAttributes(canvas), attrs);
  });

  test('omitting WebGLContextAttributes keeps the documented defaults', () async {
    const defaults = WebGLContextAttributes();
    final canvas = await _createAppOnCanvas('ctx_attrs_default', null);
    _expectAttributes(_contextAttributes(canvas), defaults);
  });
}
