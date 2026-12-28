import 'package:flutter_test/flutter_test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_flutter/src/platform/src/native_rendering_lifecycle_controller.dart';

void main() {
  test(
    'skip empty passes and preserve publication for unreported results',
    () async {
      final previous = FilamentApp.instance;
      addTearDown(() => FilamentApp.instance = previous);
      final app = _App();
      FilamentApp.instance = app;
      var publications = 0;
      final controller = NativeRenderingLifecycleController(
        hasUnavailableSurfaces: () => false,
        onFrameRendered: () async {
          publications++;
        },
      );

      app.submitted = false;
      await controller.renderFrame(1);
      expect(publications, 0);

      app.submitted = true;
      await controller.renderFrame(2);
      expect(publications, 1);

      app.submitted = null;
      await controller.renderFrame(3);
      expect(publications, 2);
    },
  );
}

class _App implements FilamentApp {
  bool? submitted;

  @override
  Future<bool?> render({int? frameTimeInNanos}) async => submitted;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
