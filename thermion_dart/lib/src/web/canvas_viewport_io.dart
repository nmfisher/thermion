import 'canvas_viewport.dart';

WebCanvasViewport observeCanvas(String id, {CanvasSizeResolver? resolveSize}) =>
    throw UnsupportedError('WebCanvasViewport requires a browser canvas.');

void setCanvasDrawingBufferSize(String id, int width, int height) =>
    throw UnsupportedError('setCanvasDrawingBufferSize requires a browser canvas.');
