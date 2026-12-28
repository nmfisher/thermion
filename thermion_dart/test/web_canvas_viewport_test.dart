@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart_web.dart';
import 'package:web/web.dart' as web;

import 'src/test_io.dart';

void main() {
  setUpAll(initTestBindings);

  test('canvas layout, drawing buffer and viewport stay in sync across frames', () async {
    final canvas = web.HTMLCanvasElement()..id = 'resize-test';
    canvas.style.width = '120px';
    canvas.style.height = '80px';
    web.document.body!.appendChild(canvas);
    addTearDown(() => canvas.remove());
    final viewport = WebCanvasViewport(canvas.id);
    addTearDown(viewport.dispose);
    expect(viewport.initialSize, (120, 80));
    expect((canvas.width, canvas.height), viewport.initialSize);

    Future<void> changeLayout(int width, int height) async {
      final delivered = Completer<void>();
      final observer = web.ResizeObserver((() => delivered.complete()).toJS)..observe(canvas);
      canvas.style.width = '${width}px';
      canvas.style.height = '${height}px';
      await delivered.future;
      observer.disconnect();
    }

    final sizes = <(int, int)>[];
    final firstFrame = Completer<void>();
    Future<void> setViewport(int width, int height) async {
      expect((canvas.width, canvas.height), (width, height));
      sizes.add((width, height));
      await firstFrame.future;
    }

    await changeLayout(90, 60);
    final resizing = viewport.resizeIfNeeded(setViewport);
    await changeLayout(70, 50);
    final overlapping = viewport.resizeIfNeeded(setViewport);
    expect(sizes, [(90, 60)]);
    firstFrame.complete();
    await Future.wait([resizing, overlapping]);
    await viewport.resizeIfNeeded(setViewport);
    await viewport.resizeIfNeeded(setViewport);
    expect(sizes, [(90, 60), (70, 50)]);

    await changeLayout(0, 0);
    await viewport.resizeIfNeeded(setViewport);
    expect((canvas.width, canvas.height), (70, 50));
    await changeLayout(60, 40);
    await expectLater(viewport.resizeIfNeeded((_, _) async => throw StateError('resize failed')), throwsStateError);
    await changeLayout(70, 50);
    await viewport.resizeIfNeeded(setViewport);
    expect((canvas.width, canvas.height), (70, 50));
    await changeLayout(120, 80);
    await viewport.resizeIfNeeded(setViewport);
    await viewport.dispose();
    await changeLayout(40, 20);
    await viewport.resizeIfNeeded(setViewport);
    expect(sizes, [(90, 60), (70, 50), (70, 50), (120, 80)]);
    expect((canvas.width, canvas.height), (120, 80));
  });

  test('custom resolveSize supports scaling, adaptive changes, and direct buffer sizing', () async {
    final canvas = web.HTMLCanvasElement()..id = 'custom-resize-test';
    canvas.style.width = '100px';
    canvas.style.height = '50px';
    web.document.body!.appendChild(canvas);
    addTearDown(() => canvas.remove());

    var scale = 2.0;
    double? seenDpr;
    final viewport = WebCanvasViewport(
      canvas.id,
      resolveSize: (cssW, cssH, dpr) {
        seenDpr = dpr;
        return ((cssW * scale).round(), (cssH * scale).round());
      },
    );
    addTearDown(viewport.dispose);

    expect(seenDpr, greaterThan(0));
    expect(viewport.initialSize, (200, 100));
    expect((canvas.width, canvas.height), (200, 100));

    final sizes = <(int, int)>[];
    // Adaptive resolution drop without any CSS layout resize.
    scale = 0.5;
    await viewport.resizeIfNeeded((w, h) async => sizes.add((w, h)));
    expect(sizes, [(50, 25)]);
    expect((canvas.width, canvas.height), (50, 25));

    // Direct drawing-buffer sizing accepts both bare id and #id selector.
    setCanvasDrawingBufferSize(canvas.id, 160, 80);
    expect((canvas.width, canvas.height), (160, 80));
    setCanvasDrawingBufferSize('#${canvas.id}', 120, 60);
    expect((canvas.width, canvas.height), (120, 60));

    expect(() => setCanvasDrawingBufferSize('', 64, 64), throwsArgumentError);
    expect(() => setCanvasDrawingBufferSize('#', 64, 64), throwsArgumentError);
    expect(() => setCanvasDrawingBufferSize(canvas.id, 0, 64), throwsArgumentError);
    expect(() => setCanvasDrawingBufferSize(canvas.id, 64, -1), throwsArgumentError);
  });
}
