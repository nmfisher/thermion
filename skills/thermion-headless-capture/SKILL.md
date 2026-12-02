---
name: thermion-headless-capture
description: >
  Render Thermion scenes to images without a display, in pure Dart (no
  Flutter). Covers FFIFilamentApp.create with a custom loadResource, the
  headless swapchain, creating and attaching a viewer, viewport sizing,
  capturing frames with FilamentApp.capture (RGBA float or byte pixels), and
  converting to PNG with pixelBufferToPng. Use for CLI renderers, server-side
  rendering, test golden images, screenshots, batch frame rendering, or video
  frame export. Also points to the browser WebGPU offscreen path.
  Triggers: headless, offscreen, off-screen, render to image,
  screenshot, capture, png, pixel buffer, server side rendering, batch
  render, no window, cli, pure dart, desktop, test images, golden files.
---

For native CLI rendering, create an engine and attach a viewer to a
headless swapchain. Use `thermion_dart` to capture pixels and write PNGs.

## The full setup

```dart
import 'dart:io' as io;
import 'package:thermion_dart/thermion_dart.dart';
// FFIFilamentApp is not exported from the public barrel — import from src:
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

// 1) Engine with a resource loader that understands file:// URIs.
await FFIFilamentApp.create(
  config: FFIFilamentConfig(
    loadResource: (uri) async {
      final path = uri.replaceAll('file://', '');
      return io.File(path).readAsBytes();
    },
  ),
);
final app = FilamentApp.instance!;

// 2) Offscreen target sized to your desired output resolution.
final swapChain = await app.createHeadlessSwapChain(width, height);

// 3) Viewer attached to that target.
final viewer = ThermionViewerFFI(app: app as FFIFilamentApp);
await viewer.initialized;
await app.renderManager.attach(viewer.view, swapChain);
await viewer.setViewport(width, height);

// 4) Normal scene setup: loadIbl / loadGltf / lookAt / addDirectLight...

// 5) Capture.
final result = await app.capture(
  swapChain,
  view: viewer.view,
  pixelDataFormat: PixelDataFormat.RGBA,
  pixelDataType: PixelDataType.FLOAT, // or UBYTE for 8-bit output
);
final pixels = result.first.$2; // Uint8List of packed pixels
```

`capture` returns one `(View, pixels)` pair per captured view — hence
`.first.$2`.

## Pixels → PNG

```dart
final png = await pixelBufferToPng(
  pixels, width, height,
  hasAlpha: true,  // RGBA vs RGB
  isFloat: true,   // must match pixelDataType (FLOAT vs UBYTE)
);
await io.File('frame.png').writeAsBytes(png);
```

## Render loops (animation, camera motion)

For a loop that calls `capture()` directly, advance animations with a fixed
nanosecond step and move the camera before each capture. A render loop using
`app.render()` already advances animations:

```dart
final dtNanos = (1e9 / fps).round();
var clockNanos = 0;
for (var i = 0; i < frameCount; i++) {
  clockNanos += dtNanos;
  await app.animationManager.update(clockNanos);
  await camera.lookAt(nextOrbitPosition(i), focus: focus);
  // capture + write PNG (as above)
}
```

Cap the engine's frame rate for continuous (non-capture) rendering (sync):

```dart
app.setTargetFramerate(60);
```

## Teardown

For a long-lived renderer, dispose the viewer and any caller-owned GPU
resources when finished, then destroy the app if you own the engine. The
bundled examples are one-shot CLI programs. They exit after the files are
flushed to avoid a known glTF material teardown panic.

## Browser WebGPU

For browser compositing, import
`package:thermion_dart/thermion_dart_web.dart` alongside the main library.
On a WebGPU web engine, `app.createOffscreenSwapChain()` renders to a hidden
canvas without presenting it. Use `app.offscreenCanvasSelector` to locate
the canvas for JavaScript compositing.

## Gotchas

- The default native loader accepts filesystem paths. Supply a custom
  loader to handle `file://` URIs as in the example.
- `isFloat` in `pixelBufferToPng` must match the `pixelDataType` used in
  `capture`.
- Call `viewer.setViewport(width, height)` so aspect ratios match the output.
- For scenes that pop at frame edges during camera motion, disable frustum
  culling: `await viewer.view.setFrustumCullingEnabled(false)`.

## References

- `references/dart-headless-capture.dart` — minimal program capturing one
  frame in both HDR float and 8-bit formats.
- The [getting-started reference](../thermion-getting-started/references/dart-headless-minimal.dart)
  is a single-frame example.

## Docs

- https://thermion.dev/build_configuration/#headless-rendering — headless rendering with FilamentApp
- https://thermion.dev/web/ — browser backend setup
