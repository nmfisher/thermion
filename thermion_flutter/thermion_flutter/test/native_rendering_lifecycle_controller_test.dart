import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/frame_profile.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_flutter/src/platform/src/native_rendering_lifecycle_controller.dart';

void main() {
  test(
    'render completion counts confirmed submissions before publication',
    () async {
      final previous = FilamentApp.instance;
      addTearDown(() => FilamentApp.instance = previous);
      final app = _App();
      FilamentApp.instance = app;
      final messages = <String>[];
      final listener = Logger.root.onRecord
          .where((event) => event.loggerName == 'FrameProfiler')
          .listen((event) => messages.add(event.message));
      addTearDown(listener.cancel);
      var confirmed = 0;
      final controller = NativeRenderingLifecycleController(
        hasUnavailableSurfaces: () => false,
        onFrameRendered: () async {
          if (app.submitted == true) confirmed++;
          // The final sample must be visible before publication starts.
          expect(
            messages,
            hasLength(profileFrames && confirmed == 120 ? 1 : 0),
          );
        },
      );
      for (final result in [false, null, true]) {
        app.submitted = result;
        for (var i = 0; i < 120; i++) {
          await controller.renderFrame(FrameScheduler_steadyClockUs() * 1000);
        }
        if (result != true) expect(messages, isEmpty);
      }
      expect(confirmed, 120);
      if (profileFrames) {
        expect(messages.single, startsWith('vsync-to-render-completion (us)'));
      } else {
        expect(messages, isEmpty);
      }
    },
  );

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
