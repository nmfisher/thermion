@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() {
  test('submittedFrameCount counts successful render passes only', () async {
    final helper = TestHelper('submitted_frame_count');
    await helper.setup();
    final app = FilamentApp.instance!;
    final manager = app.renderManager;
    addTearDown(() async {
      await app.destroy();
      expect(() => manager.submittedFrameCount, throwsStateError);
    });

    expect(manager.submittedFrameCount, 0);
    expect(await app.render(), isFalse);
    expect(manager.submittedFrameCount, 0);

    final (viewer, swapChain) = await helper.createViewer(viewportDimensions: (width: 16, height: 16));
    try {
      final before = manager.submittedFrameCount;
      for (var i = 0; i < 5; i++) {
        final previous = manager.submittedFrameCount;
        final submitted = await app.render();
        expect(manager.submittedFrameCount - previous, submitted ? 1 : 0);
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      expect(manager.submittedFrameCount, greaterThan(before));

      final count = manager.submittedFrameCount;
      await app.capture(swapChain, view: viewer.view);
      expect(manager.submittedFrameCount, count);
      await app.skipFrame();
      expect(manager.submittedFrameCount, count);

      await manager.setRenderable(viewer.view, false);
      expect(await app.render(), isFalse);
      expect(manager.submittedFrameCount, count);
    } finally {
      await viewer.dispose();
      await helper.disposeColorGradings();
      await app.destroySwapChain(swapChain);
    }
  });
}
