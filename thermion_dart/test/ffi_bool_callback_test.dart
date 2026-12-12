import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/bool_callback_registry.dart';

typedef _NativeBoolCallback = void Function(int requestId, bool submitted);

void _deliver(Pointer<NativeFunction<Void Function(Uint32, Bool)>> callback, int requestId, bool submitted) {
  callback.asFunction<_NativeBoolCallback>()(requestId, submitted);
}

void main() {
  test('two concurrent requests each complete with their own result', () async {
    final registry = BoolCallbackRegistry();
    late int firstRequestId;
    late Pointer<NativeFunction<Void Function(Uint32, Bool)>> firstCallback;

    final first = registry.invoke((requestId, callback) {
      firstRequestId = requestId;
      firstCallback = callback;
    });
    // The second request reports before the first, with the opposite result.
    final second = registry.invoke((requestId, callback) {
      _deliver(callback, requestId, true);
    });
    expect(registry.pendingRequestCount, 2);

    _deliver(firstCallback, firstRequestId, false);

    expect(await first, isFalse);
    expect(await second, isTrue);
    expect(registry.pendingRequestCount, 0);
    registry.close();
  });

  test('a synchronous dispatch failure fails its request and leaves the registry usable', () async {
    final registry = BoolCallbackRegistry();
    final error = StateError('failed before submission');

    await expectLater(registry.invoke((_, __) => throw error), throwsA(same(error)));
    expect(registry.pendingRequestCount, 0);

    expect(
      await registry.invoke((requestId, callback) {
        _deliver(callback, requestId, true);
      }),
      isTrue,
    );
    registry.close();
  });

  test('cannot close while callbacks are pending', () async {
    final registry = BoolCallbackRegistry();
    late int requestId;
    late Pointer<NativeFunction<Void Function(Uint32, Bool)>> callback;
    final pending = registry.invoke((id, cb) {
      requestId = id;
      callback = cb;
    });
    expect(registry.close, throwsStateError);
    _deliver(callback, requestId, false);
    expect(await pending, isFalse);
    registry.close();
  });

  for (final mode in ['completed', 'pending', 'dispatch-failure']) {
    test('callback listener permits process exit: $mode', () async {
      final process = await Process.start(Platform.resolvedExecutable, ['test/fixtures/bool_callback_exit.dart', mode]);
      final output = process.stdout.transform(utf8.decoder).join();
      final errors = process.stderr.transform(utf8.decoder).join();
      try {
        final code = await process.exitCode.timeout(const Duration(seconds: 10));
        expect(code, 0, reason: await errors);
        expect(await output, switch (mode) {
          'completed' => 'completed submitted=false\n',
          'pending' => allOf(contains('completed 50 submitted=true'), contains('completed 200 submitted=true')),
          _ => contains('dispatch failed'),
        });
      } finally {
        process.kill();
        await process.exitCode;
        await Future.wait([output, errors]);
      }
    });
  }

  test('dispatch failure preserves keep-alive even after a later successful request', () async {
    final process = await Process.start(Platform.resolvedExecutable, [
      'test/fixtures/bool_callback_exit.dart',
      'failed-retained',
    ]);
    final ready = Completer<void>();
    final output = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
      if (line.contains('completed after failure')) ready.complete();
    });
    final errors = process.stderr.transform(utf8.decoder).join();
    try {
      await ready.future.timeout(const Duration(seconds: 10));
      // A dispatch error cannot prove native completion, even if another
      // request succeeds later. Retain the previous keep-alive behavior.
      await expectLater(process.exitCode.timeout(const Duration(milliseconds: 200)), throwsA(isA<TimeoutException>()));
    } finally {
      process.kill();
      await process.exitCode;
      await output;
      await errors;
    }
  });
}
