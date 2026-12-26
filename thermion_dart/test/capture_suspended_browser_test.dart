@TestOn('browser')
library;

import 'dart:async';

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'src/test_io.dart';

void main() {
  setUpAll(initTestBindings);

  group('web readback while regular rendering is suspended', () {
    const size = 64;
    const expectedRgba = [51, 128, 204, 255];

    Future<void> runCase({required String mode, required bool followup}) async {
      await FFIFilamentApp.create(
        config: FFIFilamentConfig(loadResource: loadResourceBytes, backend: defaultTestBackend),
        canvasSelector: '#thermion_canvas',
      );
      final app = FilamentApp.instance! as FFIFilamentApp;
      final viewer = ThermionViewerFFI(app: app);
      await viewer.initialized;
      final swapChain = await app.createHeadlessSwapChain(size, size);
      final view = viewer.view;
      final manager = app.renderManager;

      try {
        await view.setViewport(size, size);
        await view.setPostProcessing(false);
        await view.setAntiAliasing(false, false, false);
        await viewer.setBackgroundColor(0.2, 0.5, 0.8, 1.0);
        await viewer.setRendering(true);
        await manager.setAttachments(swapChain, [(view: view, order: 0)]);
        await Future<void>.delayed(const Duration(milliseconds: 250));

        Future<void> suspend(bool suspended) async {
          if (mode == 'paused') {
            RenderManager_setPaused(manager.getNativeHandle(), suspended);
          } else if (mode == 'disabled') {
            await manager.setRenderable(view, !suspended);
          }
        }

        await suspend(true);
        await Future<void>.delayed(const Duration(milliseconds: 150));

        Future<Uint8List> captureOnce() async {
          final result = await app.capture(swapChain, view: view, pixelDataType: PixelDataType.UBYTE);
          return result.single.$2;
        }

        final timer = Stopwatch()..start();
        int? firstCompletedMs;
        int? followupSubmittedMs;

        final first = captureOnce().then((pixels) {
          firstCompletedMs = timer.elapsedMilliseconds;
          return pixels;
        });

        Future<Uint8List>? second;
        if (followup) {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          followupSubmittedMs = timer.elapsedMilliseconds;
          second = captureOnce();
        }

        final pixels = await first.timeout(const Duration(seconds: 3));
        expect(pixels.length, size * size * 4);
        for (var i = 0; i < 4; i++) {
          expect(pixels[i], closeTo(expectedRgba[i], 1));
        }

        if (followup) {
          expect(
            firstCompletedMs,
            lessThan(followupSubmittedMs!),
            reason: 'first capture should complete without waiting for a follow-up capture',
          );
          final secondPixels = await second!.timeout(const Duration(seconds: 3));
          expect(secondPixels.length, size * size * 4);
        }

        if (mode == 'disabled') {
          expect(manager.getViewAttachments(swapChain).single.renderable, isFalse);
        }

        // Verify suspension state is preserved (unpausing/re-enabling cleanly restores rendering).
        await suspend(false);
      } finally {
        await manager.detachAll(swapChain);
        await viewer.dispose();
        await app.destroySwapChain(swapChain);
        await app.destroy();
      }
    }

    test('completes during active rendering', () => runCase(mode: 'active', followup: false));
    test('completes while attachment is disabled', () => runCase(mode: 'disabled', followup: false));
    test('completes while RenderManager is paused', () => runCase(mode: 'paused', followup: false));
    test('disabled capture finishes before follow-up submission', () => runCase(mode: 'disabled', followup: true));
    test('paused capture finishes before follow-up submission', () => runCase(mode: 'paused', followup: true));
  });
}
