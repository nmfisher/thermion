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
  Future<Texture> getColorTexture();
  Future<Texture> getDepthTexture();

  // Destroy the render target. Does not destroy any attached textures; these
  // must be destroyed individually.
  Future destroy();
}
