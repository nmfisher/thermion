import 'package:thermion_dart/src/filament/src/interface/native_handle.dart';
import 'package:thermion_dart/thermion_dart.dart';

/// An offscreen render target attaching color and optional depth [Texture]s.
///
/// To sample the attached depth texture in a later pass, the producing [View]
/// must disable post-processing (`setPostProcessing(false)`), disable MSAA
/// (`1x`), and use [BlendMode.opaque] (note that `FilamentApp.createView`
/// defaults to [BlendMode.transparent]). Under MSAA or [BlendMode.transparent],
/// Filament blits only color to the external target and leaves the depth
/// attachment unwritten; use a dedicated [TextureFormat.R32F] color pass when
/// scene depth is required alongside MSAA or translucent compositing.
abstract class RenderTarget<T> extends NativeHandle {
  /// Returns the color attachment texture of this render target.
  Future<Texture> getColorTexture();

  /// Returns the depth attachment texture of this render target, or `null`
  /// when created without a depth attachment (e.g. `createDepth: false`).
  Future<Texture?> getDepthTexture();

  /// Destroys the render target. Get any attachments you plan to keep before
  /// calling this method.
  ///
  /// By default (`destroyOwnedTextures: false`), attached textures are not
  /// destroyed and must be managed separately. When `destroyOwnedTextures` is
  /// `true`, any color or depth textures automatically created by
  /// [FilamentApp.createRenderTarget] are destroyed after the render target;
  /// the caller remains responsible for any supplied textures. A later call
  /// can still request cleanup of the automatically created textures.
  Future<void> destroy({bool destroyOwnedTextures = false});
}
