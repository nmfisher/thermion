@TestOn('vm')
library;

import 'dart:async';
import 'dart:ffi' as ffi;

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/thermion_dart_ffi.g.dart'
    show FrameScheduler_finalize, FrameScheduler_startWithCallback, FrameScheduler_stop, FrameTickCallbackFunction;

final class _ShutdownToken implements ffi.Finalizable {}

void main() {
  tearDown(FrameScheduler_stop);

  test('FrameScheduler_finalize synchronously drains active callback ticks before NativeCallable closes', () async {
    final receivedTwoTicks = Completer<void>();
    var tickCount = 0;

    final callable = ffi.NativeCallable<FrameTickCallbackFunction>.listener((int timestamp) {
      expect(timestamp, greaterThan(0));
      tickCount++;
      if (tickCount >= 2 && !receivedTwoTicks.isCompleted) {
        receivedTwoTicks.complete();
      }
    });

    try {
      FrameScheduler_startWithCallback(callable.nativeFunction, 120);
      await receivedTwoTicks.future.timeout(const Duration(seconds: 5));

      // Stops and joins the native tick source; closing `callable` right
      // after would abort the Dart VM if any late tick still fired.
      FrameScheduler_finalize(ffi.nullptr);
      final ticksAtFinalize = tickCount;
      callable.close();

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(tickCount, ticksAtFinalize);
    } finally {
      callable.close();
    }
  });

  test('FrameScheduler_finalize binds as a NativeFinalizer callback and is idempotent when stopped', () {
    final finalizer = ffi.NativeFinalizer(ffi.Native.addressOf<ffi.NativeFinalizerFunction>(FrameScheduler_finalize));
    final token = _ShutdownToken();
    finalizer.attach(token, ffi.nullptr, detach: token);
    finalizer.detach(token);

    FrameScheduler_finalize(ffi.nullptr);
    FrameScheduler_finalize(ffi.nullptr);
  });
}
