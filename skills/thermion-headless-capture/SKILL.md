---
name: thermion-headless-capture
description: >
  Render Thermion scenes to images without a display, in pure Dart (no
  Flutter). Covers FFIFilamentApp.create with a custom loadResource, the
  headless swapchain, creating and attaching a viewer, viewport sizing,
  capturing frames with FilamentApp.capture (RGBA float or byte pixels), and
  converting to PNG with pixelBufferToPng. Use for CLI renderers, server-side
  rendering, test golden images, screenshots, batch frame rendering, or video
  frame export. Triggers: headless, offscreen, off-screen, render to image,
  screenshot, capture, png, pixel buffer, server side rendering, batch
  render, no window, cli, pure dart, desktop, test images, golden files.
---

Thermion renders without any window: create the engine, attach a viewer to a
headless swapchain, and capture pixels. This is pure Dart — the
`thermion_flutter` package is not involved.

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
      final file = uri.startsWith('file:')
          ? io.File.fromUri(Uri.parse(uri)) : io.File(uri);
      return file.readAsBytes();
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

In a capture-only loop advance playing clips once before each capture.
Continuous rendering already advances the manager. Use an isolated clock for
export, starting above zero. Change camera and shader controls from `i / fps`.

```dart
for (var i = 0; i < frameCount; i++) {
  await app.animationManager.update(1 + (i * 1e9 / fps).round());
  await app.capture(swapChain, view: viewer.view, render: true);
}
```

Cap the engine's frame rate for continuous (non-capture) rendering (sync):

```dart
app.setTargetFramerate(60);
```

## Reliable output and teardown

- Use a working native backend and driver for this Dart IO example. Test the
  actual deployment environment. Browser rendering has a different setup.
- Set viewport and camera aspect to match the output after resize. Check
  culling bounds for animated geometry before disabling culling as a diagnostic.
- Match `hasAlpha` and `isFloat` to the capture request. Floating-point readback
  alone does not preserve scene HDR after tone mapping. PNG is a display image.
  Check a gray ramp and apply linear-to-sRGB encoding once if the buffer is
  linear. Record the backend, exposure, tone mapper and AA for golden tests.
- Readback can stall. Avoid measuring rendering throughput with a PNG loop.
  Flush file writes. The example uses `io.exit` only in a disposable CLI.
  For a reusable renderer stop updates, detach targets and release resources
  in dependency order. Investigate live-instance errors during teardown.
- Passing `view: finalView` to `app.capture(swapChain, view: finalView)` with
  `render: true` renders only `finalView`, not earlier attached passes. For a
  multi-pass graph on native, run `app.renderManager.render()` once and then
  capture `finalView` with `render: false`, or omit `view` to capture all
  renderable attachments in order.
- To sample a `RenderTarget`'s `DEPTH32F` attachment in a follow-up pass,
  set `setPostProcessing(false)`, `setBlendMode(BlendMode.opaque)`, and MSAA
  off (`1x`); `createView()` defaults to `BlendMode.transparent`, which
  leaves the external depth attachment zeroed. Use a separate `R32F` color
  pass when MSAA or translucent blending is required.

## References

- `references/dart-headless-capture.dart` — minimal program capturing one
  frame in both float and 8-bit formats.
- The `thermion-getting-started` skill's `references/dart-headless-minimal.dart`
  is the smallest end-to-end example.

## Docs

- https://thermion.dev/filament-api/ — headless rendering with FilamentApp
