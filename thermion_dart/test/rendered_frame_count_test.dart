@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() {
  test('counts rendered passes and ignores passes without renderable views', () async {
    final helper = TestHelper('rendered_frame_count');
    await helper.setup();
    final app = FilamentApp.instance!;
    final manager = app.renderManager;
    addTearDown(app.destroy);

    final initial = manager.renderedFrameCount;
    await app.render();
    expect(manager.renderedFrameCount, initial);

    final (viewer, swapChain) = await helper.createViewer(viewportDimensions: (width: 16, height: 16));
    try {
      final before = manager.renderedFrameCount;
      for (var i = 0; i < 5; i++) {
        final previous = manager.renderedFrameCount;
        await app.render();
        expect(manager.renderedFrameCount - previous, inInclusiveRange(0, 1));
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      expect(manager.renderedFrameCount, greaterThan(before));

      await manager.setRenderable(viewer.view, false);
      final paused = manager.renderedFrameCount;
      await app.render();
      expect(manager.renderedFrameCount, paused);
    } finally {
      await viewer.dispose();
      await helper.disposeColorGradings();
      await app.destroySwapChain(swapChain);
    }
  });
}
