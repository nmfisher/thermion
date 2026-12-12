import 'dart:async';
import 'dart:ffi';

/// Dispatches native bool callbacks through one long-lived FFI trampoline.
///
/// Modeled on VoidCallbackRegistry (void_callback_registry.dart). The
/// registry owns pending completers only until native code invokes their
/// request ID. A single trampoline is retained for the registry lifetime so
/// a per-frame request such as a render pass does not allocate a
/// [NativeCallable] listener on every call, and concurrent native requests
/// cannot call metadata from a collected trampoline.
/// The listener keeps the isolate alive while requests are pending, but lets
/// it exit after successful completion. Stop native workers before killing
/// their isolate or closing this registry.
class BoolCallbackRegistry {
  // Request IDs travel as uint32_t; keep them in that range so an ID is
  // never truncated into a different pending request's key.
  static const _requestIdMask = 0xFFFFFFFF;

  int _nextRequestId = 0;
  final _requests = <int, Completer<bool>>{};
  bool _dispatchFailed = false;

  late final NativeCallable<Void Function(Uint32, Bool)> _nativeCallable =
      NativeCallable<Void Function(Uint32, Bool)>.listener(_complete)..keepIsolateAlive = false;

  int get pendingRequestCount => _requests.length;

  void _complete(int requestId, bool result) {
    // Consume the entry before completing the future. Keeping completed
    // completers here retains every FFI request for the registry lifetime,
    // including one entry per rendered frame.
    final completer = _requests.remove(requestId);
    completer?.complete(result);
  }

  Future<bool> invoke(Function(int requestId, Pointer<NativeFunction<Void Function(Uint32, Bool)>>) dispatch) async {
    final requestId = _nextRequestId;
    _nextRequestId = (_nextRequestId + 1) & _requestIdMask;
    final completer = Completer<bool>();
    _requests[requestId] = completer;

    try {
      _nativeCallable.keepIsolateAlive = true;
      dispatch.call(requestId, _nativeCallable.nativeFunction);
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
