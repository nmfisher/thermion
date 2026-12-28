import 'dart:async';
import 'dart:ffi';

import 'package:meta/meta.dart';

/// Routes callbacks by request ID through one long-lived FFI listener.
///
/// [TResult] is the Dart result and [TNativeFunction] is the native signature.
/// Each factory constructs its listener with a concrete signature, as
/// required by NativeCallable.listener. Concurrent requests share the
/// listener without allocating a new trampoline for each frame.
///
/// Pending calls keep the isolate alive. Stop the native workers before
/// closing the registry or killing its isolate.
class CallbackRegistry<TResult, TNativeFunction extends Function> {
  /// The void callback returns a signed 32-bit ID. Keep IDs in the
  /// nonnegative range shared by both signatures so each returned ID
  /// matches its original Dart key.
  static const _requestIdMask = 0x7FFFFFFF;

  /// The ID the next [invoke] allocates. Tests start a registry just below
  /// [_requestIdMask] through this to run requests across the wrap.
  @visibleForTesting
  int nextRequestId = 0;

  final _requests = <int, Completer<TResult>>{};
  bool _dispatchFailed = false;

  final NativeCallable<TNativeFunction> Function(void Function(int requestId, TResult result) complete) _createCallable;

  late final NativeCallable<TNativeFunction> _nativeCallable = _createCallable(_complete)..keepIsolateAlive = false;

  CallbackRegistry(this._createCallable);

  // Static constructors rather than `factory` constructors: a factory of a
  // generic class must return the caller's instantiation, while these fix the
  // type arguments and build the listener at a concrete call site.

  /// A registry for `void(*)(int32_t)` callbacks, which report completion by
  /// request ID and carry no result.
  static CallbackRegistry<void, Void Function(Int32)> voidCallbacks() => CallbackRegistry<void, Void Function(Int32)>(
    (complete) => NativeCallable<Void Function(Int32)>.listener((int requestId) => complete(requestId, null)),
  );

  /// A registry for `void(*)(uint32_t, bool)` callbacks, which report
  /// completion by request ID together with a bool result.
  static CallbackRegistry<bool, Void Function(Uint32, Bool)> boolCallbacks() =>
      CallbackRegistry<bool, Void Function(Uint32, Bool)>(
        (complete) => NativeCallable<Void Function(Uint32, Bool)>.listener(complete),
      );

  int get pendingRequestCount => _requests.length;

  void _complete(int requestId, TResult result) {
    // Consume the entry before completing the future. Keeping completed
    // completers here retains every FFI request for the registry lifetime,
    // including one entry per rendered frame.
    final completer = _requests.remove(requestId);
    completer?.complete(result);
  }

  Future<TResult> invoke(
    void Function(int requestId, Pointer<NativeFunction<TNativeFunction>> callback) dispatch,
  ) async {
    // A delayed callback can still own an ID when the counter wraps.
    while (_requests.containsKey(nextRequestId)) {
      nextRequestId = (nextRequestId + 1) & _requestIdMask;
    }
    final requestId = nextRequestId;
    nextRequestId = (nextRequestId + 1) & _requestIdMask;
    final completer = Completer<TResult>();
    _requests[requestId] = completer;

    try {
      _nativeCallable.keepIsolateAlive = true;
      dispatch(requestId, _nativeCallable.nativeFunction);
      return await completer.future;
    } catch (_) {
      // Dispatch may have submitted native work before throwing. Without a
      // completion guarantee, preserve the listener's previous keep-alive
      // behavior until the caller stops its workers and closes the registry.
      _dispatchFailed = true;
      rethrow;
    } finally {
      if (identical(_requests[requestId], completer)) _requests.remove(requestId);
      _nativeCallable.keepIsolateAlive = _requests.isNotEmpty || _dispatchFailed;
    }
  }

  void close() {
    if (_requests.isNotEmpty) {
      throw StateError('Cannot close a registry with pending callbacks');
    }
    _nativeCallable.close();
  }
}
