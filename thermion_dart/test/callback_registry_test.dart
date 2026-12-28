import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/callback_registry.dart';
import 'package:thermion_dart/src/bindings/src/ffi.dart' show withBoolCallback;

/// Delivers [result] for [requestId] through the native trampoline
/// [callback], the way native code calls back into the registry.
typedef _Deliver = void Function(Pointer<NativeFunction<Function>> callback, int requestId, bool result);

/// One registry flavour. Every case below runs against each flavour.
///
/// The void flavour's trampoline carries only the request ID, so it ignores
/// the result and each of its completed futures is `null`.
class _Flavour {
  const _Flavour(
    this.name,
    this.fixture,
    this.create,
    this.deliver,
    this.whenTrue,
    this.whenFalse,
    this.completedOutput,
    this.pendingOutput,
  );

  final String name;

  /// Exit fixture that runs this flavour in a subprocess.
  final String fixture;
  final CallbackRegistry<dynamic, Function> Function() create;
  final _Deliver deliver;

  /// Matchers for a future completed by [deliver] with `result` true / false.
  final Matcher whenTrue;
  final Matcher whenFalse;

  /// Matchers for the fixture's stdout in its `completed` / `pending` modes.
  final Matcher completedOutput;
  final Matcher pendingOutput;
}

final _flavours = [
  _Flavour(
    'void',
    'test/fixtures/void_callback_exit.dart',
    CallbackRegistry.voidCallbacks,
    (callback, requestId, _) =>
        callback.cast<NativeFunction<Void Function(Int32)>>().asFunction<void Function(int)>()(requestId),
    isNull,
    isNull,
    contains('completed'),
    allOf(contains('completed 50'), contains('completed 200')),
  ),
  _Flavour(
    'bool',
    'test/fixtures/bool_callback_exit.dart',
    CallbackRegistry.boolCallbacks,
    (callback, requestId, result) => callback
        .cast<NativeFunction<Void Function(Uint32, Bool)>>()
        .asFunction<void Function(int, bool)>()(requestId, result),
    isTrue,
    isFalse,
    equals('completed submitted=false\n'),
    allOf(contains('completed 50 submitted=true'), contains('completed 200 submitted=true')),
  ),
];

void main() {
  test('withBoolCallback shares a listener across overlapping requests', () async {
    late int firstId;
    late Pointer<NativeFunction<Void Function(Uint32, Bool)>> listener;
    final first = withBoolCallback((id, callback) {
      firstId = id;
      listener = callback;
    });
    late int secondId;
    late int secondAddress;
    final second = withBoolCallback((id, callback) {
      secondId = id;
      secondAddress = callback.address;
    });

    expect(secondAddress, listener.address);
    expect(secondId, isNot(firstId));
    final complete = listener.asFunction<void Function(int, bool)>();
    complete(secondId, false);
    complete(firstId, true);
    expect(await Future.wait([first, second]), [true, false]);
  });

  for (final f in _flavours) {
    group('${f.name} callbacks', () {
      test('two concurrent requests each complete with their own result', () async {
        final registry = f.create();
        late int firstRequestId;
        late Pointer<NativeFunction<Function>> firstCallback;

        final first = registry.invoke((requestId, callback) {
          firstRequestId = requestId;
          firstCallback = callback;
        });
        // Simulate wrap while the first ID is still pending.
        registry.nextRequestId = firstRequestId;
        // The second request reports before the first, with the opposite result.
        final second = registry.invoke((requestId, callback) {
          expect(requestId, isNot(firstRequestId));
          f.deliver(callback, requestId, true);
        });
        expect(registry.pendingRequestCount, 2);

        f.deliver(firstCallback, firstRequestId, false);

        expect(await first, f.whenFalse);
        expect(await second, f.whenTrue);
        expect(registry.pendingRequestCount, 0);
        registry.close();
      });

      test('a synchronous dispatch failure fails its request and leaves the registry usable', () async {
        final registry = f.create();
        final error = StateError('failed before submission');

        await expectLater(registry.invoke((_, __) => throw error), throwsA(same(error)));
        expect(registry.pendingRequestCount, 0);

        expect(
          await registry.invoke((requestId, callback) {
            f.deliver(callback, requestId, true);
          }),
          f.whenTrue,
        );
        registry.close();
      });

      test('cannot close while callbacks are pending', () async {
        final registry = f.create();
        late int requestId;
        late Pointer<NativeFunction<Function>> callback;
        final pending = registry.invoke((id, cb) {
          requestId = id;
          callback = cb;
        });
        expect(registry.close, throwsStateError);
        f.deliver(callback, requestId, true);
        expect(await pending, f.whenTrue);
        registry.close();
      });

      test('completed callbacks are removed from the request registry', () async {
        final registry = f.create();
        late int completedRequestId;
        late void Function(int) invokeCallback;

        await registry.invoke((requestId, callback) {
          completedRequestId = requestId;
          invokeCallback = (id) => f.deliver(callback, id, true);
          invokeCallback(requestId);
        });
        expect(registry.pendingRequestCount, 0);

        // A late or duplicate native callback must not find and complete the old
        // Completer again. The test framework will fail this test if the listener
        // throws an asynchronous "Future already completed" error.
        invokeCallback(completedRequestId);
        await Future<void>.delayed(Duration.zero);
        expect(registry.pendingRequestCount, 0);
        registry.close();
      });

      test('request ids wrap at the 31-bit mask without losing a request', () async {
        final registry = f.create();
        // Start on the last ID below the registry's mask, so the third request
        // gets ID 0. Every ID must stay a nonnegative int32_t whatever trampoline
        // hands it back; the old unmasked void registry hung from 2^31 on.
        const mask = 0x7FFFFFFF;
        registry.nextRequestId = mask - 1;
        final ids = <int>[];

        for (var i = 0; i < 4; i++) {
          final pending = registry.invoke((requestId, callback) {
            ids.add(requestId);
            // Deliver from a later turn, as native code would, never inside
            // dispatch.
            Future<void>.microtask(() => f.deliver(callback, requestId, true));
          });
          expect(await pending.timeout(const Duration(seconds: 2)), f.whenTrue);
        }

        expect(ids, [mask - 1, mask, 0, 1]);
        expect(registry.pendingRequestCount, 0);
        registry.close();
      });

      for (final mode in ['completed', 'pending', 'dispatch-failure']) {
        test('callback listener permits process exit: $mode', () async {
          final process = await Process.start(Platform.resolvedExecutable, [f.fixture, mode]);
          final output = process.stdout.transform(utf8.decoder).join();
          final errors = process.stderr.transform(utf8.decoder).join();
          try {
            final code = await process.exitCode.timeout(const Duration(seconds: 10));
            expect(code, 0, reason: await errors);
            expect(await output, switch (mode) {
              'pending' => f.pendingOutput,
              'dispatch-failure' => contains('dispatch failed'),
              _ => f.completedOutput,
            });
          } finally {
            process.kill();
            await process.exitCode;
            await Future.wait([output, errors]);
          }
        });
      }

      test('dispatch failure preserves keep-alive even after a later successful request', () async {
        final process = await Process.start(Platform.resolvedExecutable, [f.fixture, 'failed-retained']);
        final ready = Completer<void>();
        final output = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).forEach((line) {
          if (line.contains('completed after failure')) ready.complete();
        });
        final errors = process.stderr.transform(utf8.decoder).join();
        try {
          await ready.future.timeout(const Duration(seconds: 10));
          // A dispatch error cannot prove native completion, even if another
          // request succeeds later. Retain the previous keep-alive behavior.
          await expectLater(
            process.exitCode.timeout(const Duration(milliseconds: 200)),
            throwsA(isA<TimeoutException>()),
          );
        } finally {
          process.kill();
          await process.exitCode;
          await output;
          await errors;
        }
      });
    });
  }
}
