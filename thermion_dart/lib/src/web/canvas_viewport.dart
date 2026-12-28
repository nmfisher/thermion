import 'canvas_viewport_io.dart' if (dart.library.js_interop) 'canvas_viewport_web.dart' as platform;

/// Computes the target drawing-buffer dimensions `(width, height)` for a canvas
/// from its CSS content-box size and the current [devicePixelRatio].
typedef CanvasSizeResolver = (int width, int height) Function(int cssWidth, int cssHeight, double devicePixelRatio);

/// Resizes the WebGL drawing buffer for the canvas with DOM [id] (or a `#id`
/// selector).
///
/// Safe to call after the canvas has been transferred to Thermion's web render
/// worker: Emscripten forwards the resize to the thread that owns the canvas.
/// Callers are responsible for updating views, render targets, and camera
/// projections to match the new dimensions.
///
/// Throws [ArgumentError] if [id] is empty or [width]/[height] are not positive.
/// Throws [UnsupportedError] on non-web platforms.
void setCanvasDrawingBufferSize(String id, int width, int height) =>
    platform.setCanvasDrawingBufferSize(id, width, height);

/// Keeps a WebGL drawing buffer and its Thermion viewport sized to a canvas's
/// CSS content box, using one drawing-buffer pixel per CSS pixel by default or
/// custom dimensions computed by a [CanvasSizeResolver].
abstract interface class WebCanvasViewport {
  /// Observe the canvas with DOM [id] before creating the engine. This sizes
  /// its initial bitmap while the browser still owns it.
  ///
  /// When [resolveSize] is provided, it is invoked with the canvas CSS box size
  /// and `window.devicePixelRatio` both during construction and on each
  /// [resizeIfNeeded] check, allowing DPR caps, total pixel caps, or adaptive
  /// resolution scaling.
  factory WebCanvasViewport(String id, {CanvasSizeResolver? resolveSize}) =>
      platform.observeCanvas(id, resolveSize: resolveSize);

  /// Dimensions to use for the initial swapchain and viewport.
  (int width, int height) get initialSize;

  /// Await this before each frame. When the resolved drawing-buffer size
  /// changes, this resizes the drawing buffer and calls [setViewport] with the
  /// new dimensions.
  /// Pass `viewer.setViewport` for lens cameras, or supply a callback that
  /// updates the view and the application's custom projection.
  Future<void> resizeIfNeeded(Future<void> Function(int width, int height) setViewport);

  /// Disconnects the observer and waits for any pending viewport update.
  Future<void> dispose();
}
