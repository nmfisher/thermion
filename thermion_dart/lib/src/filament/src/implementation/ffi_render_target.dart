import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'ffi_filament_app.dart';

class FFIRenderTarget extends RenderTarget<Pointer<TRenderTarget>> {
  final Pointer<TRenderTarget> renderTarget;

  final FFIFilamentApp _app;

  FFITexture? _colorTexture;
  FFITexture? _depthTexture;
  final bool _ownsColor;
  final bool _ownsDepth;
  bool _hasResolvedDepth;
  bool _destroyed = false;

  FFIRenderTarget(
    this.renderTarget,
    this._app, {
    FFITexture? colorTexture,
    FFITexture? depthTexture,
    bool ownsColor = false,
    bool ownsDepth = false,
    bool? hasDepth,
  }) : _colorTexture = colorTexture,
       _depthTexture = depthTexture,
       _ownsColor = ownsColor,
       _ownsDepth = ownsDepth,
       _hasResolvedDepth = hasDepth != null || depthTexture != null;

  @override
  Future<Texture> getColorTexture() async {
    final cached = _colorTexture;
    if (cached != null) {
      return cached;
    }
    final ptr = RenderTarget_getColorTexture(renderTarget);
    if (ptr == nullptr) {
      throw StateError('RenderTarget has no color attachment');
    }
    final texture = FFITexture(_app.engine, ptr, _app);
    _colorTexture = texture;
    return texture;
  }

  @override
  Future<Texture?> getDepthTexture() async {
    if (_hasResolvedDepth) {
      return _depthTexture;
    }
    final ptr = RenderTarget_getDepthTexture(renderTarget);
    _hasResolvedDepth = true;
    if (ptr == nullptr) {
      _depthTexture = null;
      return null;
    }
    final texture = FFITexture(_app.engine, ptr, _app);
    _depthTexture = texture;
    return texture;
  }

  @override
  Future<void> destroy({bool destroyOwnedTextures = false}) async {
    if (_destroyed) {
      return;
    }
    _destroyed = true;
    await withVoidCallback(
      (requestId, cb) => RenderTarget_destroyJobThread(_app.jobThreadHandle, _app.engine, renderTarget, requestId, cb),
    );
    if (destroyOwnedTextures) {
      if (_ownsColor) {
        await _colorTexture?.destroy();
      }
      if (_ownsDepth) {
        await _depthTexture?.destroy();
      }
    }
  }

  @override
  Pointer<TRenderTarget> getNativeHandle() {
    return this.renderTarget;
  }
}
