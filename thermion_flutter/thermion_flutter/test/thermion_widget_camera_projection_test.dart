import 'dart:async';

import 'package:flutter/widgets.dart' hide View;
import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_flutter/src/platform/src/platform_texture_descriptor.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() {
  late _FakeThermionFlutterPlugin fakePlugin;

  setUp(() {
    fakePlugin = _FakeThermionFlutterPlugin();
    ThermionFlutterPlugin.instance = fakePlugin;
  });

  tearDown(() {
    ThermionFlutterPlugin.instance = null;
  });

  testWidgets(
    'ThermionWidget delegates texture creation and resize to viewer.setViewport',
    (tester) async {
      final events = <String>[];
      final view = _FakeView(events);
      final viewer = _FakeViewer(view, events);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 2.0),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 200,
                height: 100,
                child: ThermionWidget(viewer: viewer),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, ['createTexture:400x200', 'setViewport:400x200']);

      events.clear();

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 2.0),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                height: 100,
                child: ThermionWidget(viewer: viewer),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, ['resizeTexture:600x200', 'setViewport:600x200']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ThermionWidget.create resizes the viewer before staged presentation',
    (tester) async {
      final events = <String>[];
      fakePlugin = _FakeThermionFlutterPlugin(
        supportsStagedResize: true,
        events: events,
      );
      ThermionFlutterPlugin.instance = fakePlugin;

      final view = _FakeView(events);
      final viewer = _FakeViewer(view, events);

      Widget buildForSize(double width, double height) {
        return MediaQuery(
          data: const MediaQueryData(devicePixelRatio: 1.0),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: height,
                child: ThermionWidget.create(viewerFactory: () async => viewer),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildForSize(160, 80));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, ['createTexture:160x80', 'setViewport:160x80']);

      events.clear();

      await tester.pumpWidget(buildForSize(240, 80));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      await tester.pump();

      expect(events, [
        'resizeTexture:240x80',
        'setViewport:240x80',
        'prepareTextureForPresentation:240x80',
        'retireTextureAfterResize:160x80',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
  for (final recover in [true, false]) {
    testWidgets(
      'rejected resize restores the camera and retries once (recover=$recover)',
      (tester) async {
        final events = <String>[];
        final ready = Completer<void>();
        fakePlugin = _FakeThermionFlutterPlugin(
          supportsStagedResize: true,
          events: events,
        )..rejectedUntil = ready.future;
        ThermionFlutterPlugin.instance = fakePlugin;
        final viewer = _FakeViewer(_FakeView(events), events);
        Widget layout(double width) => MediaQuery(
          data: const MediaQueryData(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SizedBox(
                width: width,
                height: 80,
                child: ThermionWidget(viewer: viewer),
              ),
            ),
          ),
        );
        Future<void> pumpIntervals() async {
          for (var i = 0; i < 8; i++) {
            await tester.pump(const Duration(milliseconds: 110));
            await tester.pump();
          }
        }

        await tester.pumpWidget(layout(160));
        await tester.pump();
        events.clear();
        await tester.pumpWidget(layout(240));
        await pumpIntervals();
        expect(events, [
          'resizeTexture:240x80',
          'setViewport:240x80',
          'prepareTextureForPresentation:240x80',
          'cancel',
          'setViewport:160x80',
        ]);
        expect(tester.takeException(), isNull);

        events.clear();
        if (recover) fakePlugin.rejectedUntil = null;
        ready.complete();
        await pumpIntervals();
        expect(events, [
          'resizeTexture:240x80',
          'setViewport:240x80',
          'prepareTextureForPresentation:240x80',
          if (recover)
            'retireTextureAfterResize:160x80'
          else ...[
            'cancel',
            'setViewport:160x80',
          ],
        ]);
        expect(tester.takeException(), isNull);

        // Changing layout must clear any suppression of the previous size.
        events.clear();
        fakePlugin.rejectedUntil = null;
        await tester.pumpWidget(layout(320));
        await pumpIntervals();
        expect(events.first, 'resizeTexture:320x80');
        expect(
          events.last,
          recover
              ? 'retireTextureAfterResize:240x80'
              : 'retireTextureAfterResize:160x80',
        );
      },
    );
  }
}

class _FakeThermionFlutterPlugin extends ThermionFlutterPlugin {
  _FakeThermionFlutterPlugin({this.supportsStagedResize = false, this.events});

  final bool supportsStagedResize;
  final List<String>? events;
  int _nextId = 1;
  Future<void>? rejectedUntil;

  @override
  bool get supportsStagedTextureResize => supportsStagedResize;

  @override
  void pauseFrameScheduler() {}

  @override
  void resumeFrameScheduler() {}

  @override
  Future<InitializeResult> initialize({
    bool destroySwapchain = true,
    String? canvasId,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<PlatformTextureDescriptor?> createTextureAndBindToView(
    View view,
    int width,
    int height,
  ) async {
    (events ?? (view as _FakeView).events).add(
      'createTexture:${width}x$height',
    );
    return _TestTextureDescriptor(id: _nextId++, width: width, height: height);
  }

  @override
  Future<PlatformTextureDescriptor> resizeTexture(
    PlatformTextureDescriptor texture,
    View view,
    int width,
    int height,
  ) async {
    (events ?? (view as _FakeView).events).add(
      'resizeTexture:${width}x$height',
    );
    return _TestTextureDescriptor(id: _nextId++, width: width, height: height);
  }

  @override
  Future<void> prepareTextureForPresentation(
    PlatformTextureDescriptor texture,
  ) async {
    events?.add(
      'prepareTextureForPresentation:${texture.width}x${texture.height}',
    );
    final ready = rejectedUntil;
    if (ready != null) throw TextureFrameUnavailable(ready);
  }

  @override
  Future<void> cancelStagedTextureResize(
    PlatformTextureDescriptor replacement,
    PlatformTextureDescriptor previous,
    View view,
  ) async {
    events?.add('cancel');
  }

  @override
  Future<void> retireTextureAfterResize(
    PlatformTextureDescriptor texture,
  ) async {
    events?.add('retireTextureAfterResize:${texture.width}x${texture.height}');
  }

  @override
  Future<void> destroyTextureForView(View view) async {}
}

class _TestTextureDescriptor extends PlatformTextureDescriptor {
  _TestTextureDescriptor({
    required int id,
    required super.width,
    required super.height,
  }) : super(flutterTextureId: id, hardwareId: id);

  @override
  Future<void> destroy() async {}

  @override
  Future<void> markTextureFrameAvailable() async {}
}

class _FakeViewer implements ThermionViewer {
  _FakeViewer(this.view, this.events);

  @override
  final View view;
  final List<String> events;

  @override
  Future<void> setViewport(int width, int height) async {
    events.add('setViewport:${width}x$height');
  }

  @override
  Future<void> dispose() async {
    events.add('viewerDispose');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeView implements View {
  _FakeView(this.events);
  final List<String> events;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
