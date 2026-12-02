import 'dart:async';
import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'helpers.dart';

void main() {
  late FFIFilamentApp app;
  setUpAll(() async {
    await TestHelper('request_frame_hooks').setup();
    app = FilamentApp.instance! as FFIFilamentApp;
  });
  tearDownAll(() => app.destroy());

  test('a hook can await its removal and register its replacement', () async {
    final calls = <String>[];
    Future<void> replacement() async {
      calls.add('replacement');
    }

    Future<void> once() async {
      calls.add('once');
      await app.unregisterRequestFrameHook(once);
      await app.registerRequestFrameHook(replacement);
    }

    await app.registerRequestFrameHook(once);
    await app.render().timeout(const Duration(seconds: 2));
    expect(calls, ['once']);
    await app.render();
    expect(calls, ['once', 'replacement']);
    await app.unregisterRequestFrameHook(replacement);
  });

  test('external removal waits for every overlapping call to the hook', () async {
    final bothEntered = Completer<void>();
    final releases = [Completer<void>(), Completer<void>()];
    var calls = 0;
    Future<void> hook() async {
      final release = releases[calls++];
      if (calls == 2) bothEntered.complete();
      await release.future;
    }

    await app.registerRequestFrameHook(hook);
    final first = app.render();
    final second = app.render();
    await bothEntered.future;
    var removed = false;
    final removal = app.unregisterRequestFrameHook(hook).then((_) => removed = true);
    releases.first.complete();
    await first;
    expect(removed, isFalse);
    releases.last.complete();
    await second;
    await removal;
    await app.render();
    expect(calls, 2);
  });
}
