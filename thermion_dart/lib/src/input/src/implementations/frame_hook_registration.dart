import 'dart:async';

import '../../../viewer/viewer.dart';

/// Keeps a request-frame hook registered only while its owner has work.
///
/// An idle handler leaves no hook on [app], so the app does not retain a
/// handler that its caller has dropped without disposing it.
///
/// When [viewer] is supplied, the viewer calls [onViewerDisposed] for any
/// registration with pending work before it destroys its cameras and view.
/// After that, the registration ignores requests to register.
///
/// Registration changes run in call order. Hooks must not await [update]:
/// [FilamentApp] defers registration changes until its hooks have finished.
class FrameHookRegistration {
  final FilamentApp app;
  final Future Function() hook;
  final Future<void> Function()? onViewerDisposed;
  final _ViewerInputScope? _scope;

  bool _wanted = false;
  bool _registered = false;
  bool _closed = false;
  Future<void> _changes = Future.value();

  FrameHookRegistration(this.app, this.hook, {ThermionViewer? viewer, this.onViewerDisposed})
    : _scope = viewer == null ? null : _ViewerInputScope.of(viewer);

  /// Registers [hook] when [wanted] is true, and unregisters it otherwise.
  Future<void> update(bool wanted) {
    if (_closed || (_scope?.closed ?? false)) wanted = false;
    if (wanted == _wanted) return _changes;
    _wanted = wanted;
    if (wanted) {
      _scope?.active.add(this);
    } else {
      _scope?.active.remove(this);
    }
    // A failed change is reported to its caller. It must not block later ones.
    return _changes = _changes.catchError((Object _) {}).then((_) async {
      // A later update may have reverted this change before it ran.
      final wanted = _wanted;
      if (wanted == _registered) return;
      if (wanted) {
        await app.registerRequestFrameHook(hook);
      } else {
        await app.unregisterRequestFrameHook(hook);
      }
      _registered = wanted;
    });
  }

  /// Unregisters [hook] and ignores later registration requests.
  Future<void> close() {
    _closed = true;
    return update(false);
  }
}

/// Registrations with pending input for one viewer.
///
/// Only registrations with work are held, so handlers that are dropped
/// without being disposed are not retained once their input is applied.
class _ViewerInputScope {
  static final _scopes = Expando<_ViewerInputScope>();

  static _ViewerInputScope of(ThermionViewer viewer) => _scopes[viewer] ??= _ViewerInputScope._(viewer);

  final active = <FrameHookRegistration>{};
  bool closed = false;

  _ViewerInputScope._(ThermionViewer viewer) {
    try {
      viewer.onDispose(_close);
    } on ViewerDisposedException {
      closed = true;
    }
  }

  // The viewer runs this before it destroys its cameras and view.
  Future<void> _close() async {
    closed = true;
    for (final registration in active.toList()) {
      await (registration.onViewerDisposed?.call() ?? registration.close());
    }
  }
}
