import 'dart:async';
import 'dart:ffi';

import 'package:meta/meta.dart';

/// Dispatches native callbacks of one signature through a single long-lived
/// FFI trampoline, keyed by request ID.
///
/// [T] is the result one callback delivers and [NF] the trampoline's native
/// signature. The registry owns pending completers only until native code
/// invokes their request ID. A single trampoline is retained for the registry
/// lifetime, so a per-frame request such as a render pass does not allocate a
/// [NativeCallable] listener on every call, and concurrent native requests
/// cannot call metadata from a collected trampoline.
/// The listener keeps the isolate alive while requests are pending, but lets
/// it exit after successful completion. Stop native workers before killing
/// their isolate or closing this registry.
///
/// The listener is created by [createCallable] at a call site where [NF] is a
/// concrete type, see [CallbackRegistry.voidCallbacks] and
/// [CallbackRegistry.boolCallbacks]: `NativeCallable<NF>.listener` does not
/// compile for a type variable, while a constructed `NativeCallable<NF>` is
/// stored and used here generically.
class CallbackRegistry<T, NF extends Function> {
  /// Request IDs travel to native code as a 32-bit integer and come back
  /// through a signed or unsigned trampoline. Masking them to 31 bits keeps
  /// every ID positive in both widths: a signed trampoline can never turn an
  /// ID into a negative number that matches no pending completer (which would
  /// hang that request and every later one), and no ID is truncated into a
  /// different pending request's key.
  static const _requestIdMask = 0x7FFFFFFF;

  /// The ID the next [invoke] allocates. Tests start a registry just below
  /// [_requestIdMask] through this to run requests across the wrap.
  @visibleForTesting
  int nextRequestId = 0;

  final _requests = <int, Completer<T>>{};
  bool _dispatchFailed = false;

  final NativeCallable<NF> Function(void Function(int requestId, T result) complete) _createCallable;

  late final NativeCallable<NF> _nativeCallable = _createCallable(_complete)..keepIsolateAlive = false;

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

  void _complete(int requestId, T result) {
    // Consume the entry before completing the future. Keeping completed
    // completers here retains every FFI request for the registry lifetime,
    // including one entry per rendered frame.
    final completer = _requests.remove(requestId);
    completer?.complete(result);
  }

  Future<T> invoke(void Function(int requestId, Pointer<NativeFunction<NF>> callback) dispatch) async {
    final requestId = nextRequestId;
    nextRequestId = (nextRequestId + 1) & _requestIdMask;
    final completer = Completer<T>();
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
      _requests.remove(requestId);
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
