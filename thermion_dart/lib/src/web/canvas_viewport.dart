import 'canvas_viewport_io.dart' if (dart.library.js_interop) 'canvas_viewport_web.dart' as platform;

/// Keeps a WebGL drawing buffer and its Thermion viewport sized to a canvas's
/// CSS content box, using one drawing-buffer pixel per CSS pixel.
abstract interface class WebCanvasViewport {
  /// Observe the canvas with DOM [id] before creating the engine. This sizes
  /// its initial bitmap while the browser still owns it.
  factory WebCanvasViewport(String id) => platform.observeCanvas(id);

  /// Dimensions to use for the initial swapchain and viewport.
  (int width, int height) get initialSize;

  /// Await this before each frame. When the canvas changes size, this resizes
  /// the drawing buffer and calls [setViewport] with the new dimensions.
  /// Pass `viewer.setViewport` for lens cameras, or supply a callback that
  /// updates the view and the application's custom projection.
  Future<void> resizeIfNeeded(Future<void> Function(int width, int height) setViewport);

  /// Disconnects the observer and waits for any pending viewport update.
  Future<void> dispose();
}
