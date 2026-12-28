@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:web/web.dart' as web;

import 'src/test_io.dart';

enum _RenderingMode { active, attachmentDisabled, paused }

void main() {
  setUpAll(initTestBindings);

  group('web pixel readback', () {
    const size = 64;

    Future<void> runCase(_RenderingMode mode, {bool repeat = false}) async {
      // Worker creation transfers control of the canvas permanently. Each
      // engine needs its own element, even after the previous one is destroyed.
      final canvas = web.HTMLCanvasElement()
        ..id = 'capture-${mode.name}-$repeat'
        ..width = size
        ..height = size;
      web.document.body!.appendChild(canvas);
      addTearDown(() => canvas.remove());

      await FFIFilamentApp.create(
        config: FFIFilamentConfig(loadResource: loadResourceBytes, backend: defaultTestBackend),
        canvasSelector: '#${canvas.id}',
      );
      final app = FilamentApp.instance! as FFIFilamentApp;
      addTearDown(app.destroy);
      final viewer = ThermionViewerFFI(app: app);
      await viewer.initialized;
      final swapChain = await app.createHeadlessSwapChain(size, size);
      addTearDown(() => app.destroySwapChain(swapChain));
      addTearDown(viewer.dispose);
      final view = viewer.view;
      final manager = app.renderManager;
      await view.setViewport(size, size);
      await view.setPostProcessing(false);
      await view.setAntiAliasing(false, false, false);
      await viewer.setBackgroundColor(0.2, 0.5, 0.8, 1.0);
      await viewer.setRendering(true);
      await manager.setAttachments(swapChain, [(view: view, order: 0)]);
      addTearDown(() => manager.detachAll(swapChain));

      switch (mode) {
        case _RenderingMode.active:
          await app.render();
        case _RenderingMode.attachmentDisabled:
          await viewer.setRendering(false);
        case _RenderingMode.paused:
          RenderManager_setPaused(manager.getNativeHandle(), true);
      }

      Future<void> expectCapture(List<int> expectedRgba) async {
        final result = await app
            .capture(swapChain, view: view, pixelDataType: PixelDataType.UBYTE)
            .timeout(const Duration(seconds: 3));
        final pixels = result.single.$2;
        expect(pixels.length, size * size * 4);
        for (var i = 0; i < 4; i++) {
          expect(pixels[i], closeTo(expectedRgba[i], 1));
        }
      }

      // A second submission can advance the first readback. Require the
      // first to finish independently before issuing any more render work.
      await expectCapture([51, 128, 204, 255]);
      if (repeat) {
        await viewer.setBackgroundColor(0.8, 0.5, 0.2, 1.0);
        await expectCapture([204, 128, 51, 255]);
      }

      if (mode == _RenderingMode.attachmentDisabled) {
        expect(viewer.rendering, isFalse);
        expect(manager.getViewAttachments(swapChain).single.renderable, isFalse);
      }
    }

    test('completes during active rendering', () => runCase(_RenderingMode.active));
    test('completes after setRendering(false)', () => runCase(_RenderingMode.attachmentDisabled));
    test('completes while RenderManager is paused', () => runCase(_RenderingMode.paused));
    test(
      'successive captures after setRendering(false)',
      () => runCase(_RenderingMode.attachmentDisabled, repeat: true),
    );
    test('successive captures while paused', () => runCase(_RenderingMode.paused, repeat: true));
  });
}
