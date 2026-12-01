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
    'ThermionWidget applies its FOV policy and invokes onResize on create and resize',
    (tester) async {
      final events = <String>[];
      final camera = _FakeCamera(events);
      final view = _FakeView(camera, events);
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
                child: ThermionWidget(
                  viewer: viewer,
                  onResize: (width, height) {
                    events.add('onResize:${width}x$height');
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, [
        'createTexture:400x200',
        'verticalFov:55.0:0.25:500.0:2.0',
        'setViewport:400x200',
        'onResize:400x200',
      ]);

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
                child: ThermionWidget(
                  viewer: viewer,
                  cameraResizePolicy: CameraResizePolicy.preserveHorizontalFov,
                  onResize: (width, height) async {
                    events.add('onResize:${width}x$height');
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, [
        'resizeTexture:600x200',
        'horizontalFov:70.0:0.25:500.0:3.0',
        'setViewport:600x200',
        'onResize:600x200',
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ThermionWidget.create with a fixed projection runs onResize before staged presentation',
    (tester) async {
      final events = <String>[];
      fakePlugin = _FakeThermionFlutterPlugin(
        supportsStagedResize: true,
        events: events,
      );
      ThermionFlutterPlugin.instance = fakePlugin;

      final camera = _FakeCamera(events);
      final view = _FakeView(camera, events);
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
                child: ThermionWidget.create(
                  viewerFactory: () async => viewer,
                  cameraResizePolicy: CameraResizePolicy.fixed,
                  onResize: (w, h) async {
                    events.add('onResize:${w}x$h');
                  },
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildForSize(160, 80));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();

      expect(events, [
        'createTexture:160x80',
        'setViewport:160x80',
        'onResize:160x80',
      ]);

      events.clear();

      await tester.pumpWidget(buildForSize(240, 80));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      await tester.pump();

      expect(events, [
        'resizeTexture:240x80',
        'setViewport:240x80',
        'onResize:240x80',
        'prepareTextureForPresentation:240x80',
        'retireTextureAfterResize:160x80',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeThermionFlutterPlugin extends ThermionFlutterPlugin {
  _FakeThermionFlutterPlugin({this.supportsStagedResize = false, this.events});

  final bool supportsStagedResize;
  final List<String>? events;
  int _nextId = 1;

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
  Future<void> dispose() async {
    events.add('viewerDispose');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeView implements View {
  _FakeView(this.camera, this.events);

  final _FakeCamera camera;
  final List<String> events;

  @override
  Future<Camera> getCamera() async => camera;

  @override
  Future setViewport(int width, int height) async {
    events.add('setViewport:${width}x$height');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCamera implements Camera {
  _FakeCamera(this.events);

  final List<String> events;
  @override
  ThermionEntity getEntity() => 1;

  @override
  Future<double> getNear() async => 0.25;

  @override
  Future<double> getCullingFar() async => 500;

  @override
  Future<double> getHorizontalFieldOfView() async => 70;

  @override
  Future<double> getVerticalFieldOfView() async => 55;

  @override
  Future<void> setProjectionFromHorizontalFieldOfView(
    double degrees,
    double near,
    double far,
    double aspect,
  ) async {
    events.add('horizontalFov:$degrees:$near:$far:$aspect');
  }

  @override
  Future<void> setProjectionFromVerticalFieldOfView(
    double degrees,
    double near,
    double far,
    double aspect,
  ) async {
    events.add('verticalFov:$degrees:$near:$far:$aspect');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
