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
  Future<void>? _destroyTargetFuture;
  Future<void>? _destroyOwnedTexturesFuture;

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
       _hasResolvedDepth = hasDepth == false || depthTexture != null;

  @override
  Future<Texture> getColorTexture() async {
    _checkAlive();
    final cached = _colorTexture;
    if (cached != null) {
      return cached;
    }
    final ptr = RenderTarget_getColorTexture(renderTarget);
    if (ptr == nullptr) {
      throw StateError('RenderTarget has no color attachment');
    }
    final texture = FFITexture.borrowed(_app.engine, ptr, _app);
    _colorTexture = texture;
    return texture;
  }

  @override
  Future<Texture?> getDepthTexture() async {
    _checkAlive();
    if (_hasResolvedDepth) {
      return _depthTexture;
    }
    final ptr = RenderTarget_getDepthTexture(renderTarget);
    _hasResolvedDepth = true;
    if (ptr == nullptr) {
      _depthTexture = null;
      return null;
    }
    final texture = FFITexture.borrowed(_app.engine, ptr, _app);
    _depthTexture = texture;
    return texture;
  }

  void _checkAlive() {
    if (_destroyTargetFuture != null) {
      throw StateError('RenderTarget destruction has started');
    }
  }

  @override
  Future<void> destroy({bool destroyOwnedTextures = false}) {
    final targetDestroyed = _destroyTargetFuture ??= withVoidCallback(
      (requestId, cb) => RenderTarget_destroyJobThread(_app.jobThreadHandle, _app.engine, renderTarget, requestId, cb),
    );
    if (destroyOwnedTextures) {
      return _destroyOwnedTexturesFuture ??= _destroyOwnedTexturesAfter(targetDestroyed);
    }
    return _destroyOwnedTexturesFuture ?? targetDestroyed;
  }

  Future<void> _destroyOwnedTexturesAfter(Future<void> targetDestroyed) async {
    await targetDestroyed;
    try {
      if (_ownsColor) await _colorTexture?.destroy();
    } finally {
      if (_ownsDepth) await _depthTexture?.destroy();
    }
  }

  @override
  Pointer<TRenderTarget> getNativeHandle() {
    return this.renderTarget;
  }
}
