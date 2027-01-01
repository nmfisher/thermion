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

  Future<void> waitForLayout(web.HTMLCanvasElement canvas) async {
    final delivered = Completer<void>();
    final observer = web.ResizeObserver((() => delivered.complete()).toJS)..observe(canvas);
    await delivered.future;
    observer.disconnect();
  }

  test('scaled buffers stay independent of an intrinsically sized canvas', () async {
    final canvas = web.HTMLCanvasElement()
      ..id = 'intrinsic-resize-test'
      ..width = 80
      ..height = 40;
    web.document.body!.appendChild(canvas);
    addTearDown(() => canvas.remove());

    var scale = 2;
    final viewport = WebCanvasViewport(canvas.id, resolveSize: (w, h, _) => (w * scale, h * scale));
    addTearDown(viewport.dispose);
    expect(viewport.initialSize, (160, 80));
    final sizes = <(int, int)>[];
    for (final factor in [2, 3, 3]) {
      scale = factor;
      await waitForLayout(canvas);
      await viewport.resizeIfNeeded((w, h) async => sizes.add((w, h)));
      expect((canvas.clientWidth, canvas.clientHeight), (80, 40));
      expect((canvas.width, canvas.height), (80 * factor, 40 * factor));
    }
    expect(sizes, [(240, 120)]);
  });

  test('a zero intrinsic dimension stays collapsed when the buffer is scaled', () async {
    final canvas = web.HTMLCanvasElement()
      ..id = 'collapsed-resize-test'
      ..width = 80
      ..height = 0;
    web.document.body!.appendChild(canvas);
    addTearDown(() => canvas.remove());
    final viewport = WebCanvasViewport(canvas.id, resolveSize: (w, h, _) => (w * 2, h * 2));
    addTearDown(viewport.dispose);
    expect((canvas.clientWidth, canvas.clientHeight), (80, 0));
    expect((canvas.width, canvas.height), (160, 2));
  });

  test('an initially hidden canvas recovers its intrinsic size when shown', () async {
    final canvas = web.HTMLCanvasElement()
      ..id = 'hidden-resize-test'
      ..width = 80
      ..height = 40
      ..style.display = 'none';
    web.document.body!.appendChild(canvas);
    addTearDown(() => canvas.remove());
    final viewport = WebCanvasViewport(canvas.id, resolveSize: (w, h, _) => (w * 2, h * 2));
    addTearDown(viewport.dispose);

    canvas.style.display = 'block';
    await waitForLayout(canvas);
    await viewport.resizeIfNeeded((_, _) async {});
    expect((canvas.clientWidth, canvas.clientHeight), (80, 40));
    expect((canvas.width, canvas.height), (160, 80));
  });

  test('adaptive scaling preserves a responsive stylesheet width and automatic height', () async {
    final style = web.HTMLStyleElement()..textContent = '#responsive-resize-test { width: 100%; }';
    web.document.head!.appendChild(style);
    addTearDown(() => style.remove());
    final parent = web.HTMLDivElement()..style.width = '101px';
    final canvas = web.HTMLCanvasElement()..id = 'responsive-resize-test';
    parent.appendChild(canvas);
    web.document.body!.appendChild(parent);
    addTearDown(() => parent.remove());

    var scale = 1;
    final viewport = WebCanvasViewport(canvas.id, resolveSize: (w, h, _) => (w * scale, h));
    addTearDown(viewport.dispose);
    expect(viewport.initialSize, (101, 51));
    final sizes = <(int, int)>[];
    scale = 2;
    await viewport.resizeIfNeeded((w, h) async => sizes.add((w, h)));
    parent.style.width = '160px';
    await waitForLayout(canvas);
    await viewport.resizeIfNeeded((w, h) async => sizes.add((w, h)));
    expect((canvas.clientWidth, canvas.clientHeight), (160, 80));
    expect(sizes, [(202, 51), (320, 80)]);
  });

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
      canvas.style.width = '${width}px';
      canvas.style.height = '${height}px';
      await waitForLayout(canvas);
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
