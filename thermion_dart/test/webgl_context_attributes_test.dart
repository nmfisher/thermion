import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';

void main() {
  test('WebGLContextAttributes defaults match backwards-compatible backbuffer + high-performance GPU', () {
    const attrs = WebGLContextAttributes();
    expect(attrs.alpha, isTrue);
    expect(attrs.depth, isTrue);
    expect(attrs.stencil, isTrue);
    expect(attrs.antialias, isFalse);
    expect(attrs.preserveDrawingBuffer, isFalse);
    expect(attrs.powerPreference, WebGLPowerPreference.highPerformance);
  });

  test('WebGLPowerPreference indices match Emscripten EM_WEBGL_POWER_PREFERENCE_*', () {
    expect(WebGLPowerPreference.defaultPreference.index, 0);
    expect(WebGLPowerPreference.lowPower.index, 1);
    expect(WebGLPowerPreference.highPerformance.index, 2);
  });

  test('FFIFilamentConfig accepts optional WebGLContextAttributes', () {
    const attrs = WebGLContextAttributes(
      alpha: false,
      depth: false,
      stencil: false,
      antialias: false,
      preserveDrawingBuffer: false,
      powerPreference: WebGLPowerPreference.lowPower,
    );
    final config = FFIFilamentConfig(webglContextAttributes: attrs);
    expect(config.webglContextAttributes, same(attrs));
  });
}
