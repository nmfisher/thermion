import 'dart:async';

import 'package:flutter/material.dart' hide View;

import '../../platform/src/platform_texture_descriptor.dart';
import 'thermion_widget_internal/surface_widget_builder.dart';
import 'texture_bootstrap.dart';

import 'package:thermion_flutter/thermion_flutter.dart';

typedef ThermionViewerFactory = Future<ThermionViewer> Function();

class ThermionWidget extends StatefulWidget {
  /// Renders an existing [viewer]. Its creation and disposal remain the
  /// caller's responsibility.
  const ThermionWidget({Key? key, required ThermionViewer viewer})
    : this._(key: key, viewer: viewer);

  /// Creates and owns a viewer when this widget enters the tree.
  ///
  /// On platforms such as Linux OpenGL, [viewerFactory] is invoked only after
  /// Flutter has composited the context-bootstrap texture required by the
  /// native renderer. Callers therefore do not need to coordinate platform
  /// texture initialization themselves.
  ///
  /// The returned viewer is disposed when this widget is removed. Configuration
  /// that must happen before the first rendered frame can be performed inside
  /// [viewerFactory] before returning the viewer.
  const ThermionWidget.create({
    Key? key,
    required ThermionViewerFactory viewerFactory,
    Widget initial = const SizedBox.shrink(),
  }) : this._(key: key, viewerFactory: viewerFactory, initial: initial);

  const ThermionWidget._({
    super.key,
    this.viewer,
    this.viewerFactory,
    this.initial = const SizedBox.shrink(),
  });

  /// The viewer whose content will be rendered, when supplied by the caller.
  final ThermionViewer? viewer;

  /// Creates a viewer owned by this widget, when using [ThermionWidget.create].
  final ThermionViewerFactory? viewerFactory;

  /// Displayed until a viewer returned by [viewerFactory] is ready.
  final Widget initial;

  @override
  State<ThermionWidget> createState() => _ThermionWidgetState();
}

class _ThermionWidgetState extends State<ThermionWidget> {
  ThermionViewer? _ownedViewer;
  Future<void>? _initialization;
  Future<void>? _teardown;
  bool _disposing = false;
  late final bool _requiresContextBootstrap;

  @override
  void initState() {
    super.initState();
    _requiresContextBootstrap =
        widget.viewerFactory != null &&
        ThermionFlutterPlugin.instance.requiresContextBootstrap;
    if (widget.viewerFactory != null && !_requiresContextBootstrap) {
      _startInitialization();
    }
  }

  Future<void> _initializeViewer() =>
      _initialization ??= _createAndPublishViewer();

  void _startInitialization() {
    unawaited(
      _initializeViewer().catchError((Object error, StackTrace stack) {
        if (_disposing) return;
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'thermion_flutter',
            context: ErrorDescription('while creating a Thermion viewer'),
          ),
        );
      }),
    );
  }

  Future<void> _createAndPublishViewer() async {
    final viewer = await widget.viewerFactory!();
    if (_disposing) {
      await _disposeViewer(viewer);
      return;
    }
    _ownedViewer = viewer;
    if (mounted) setState(() {});
  }

  Future<void> _disposeViewer(ThermionViewer viewer) async {
    try {
      await ThermionFlutterPlugin.instance.destroyTextureForView(viewer.view);
    } finally {
      try {
        await viewer.dispose();
      } finally {
        await ThermionFlutterPlugin.instance.onViewerDisposed(viewer.view);
      }
    }
  }

  Future<void> _disposeOwnedViewer() async {
    try {
      await _initialization;
    } finally {
      final viewer = _ownedViewer;
      _ownedViewer = null;
      if (viewer != null) await _disposeViewer(viewer);
    }
  }

  @override
  void dispose() {
    _disposing = true;
    if (widget.viewerFactory != null) {
      _teardown ??= _disposeOwnedViewer();
      unawaited(
        _teardown!.catchError((Object error, StackTrace stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'thermion_flutter',
              context: ErrorDescription('while disposing a Thermion viewer'),
            ),
          );
        }),
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewer = widget.viewer ?? _ownedViewer;
    final child = viewer == null
        ? widget.initial
        : ThermionWidgetInternal(
            view: viewer.view,
            surfaceWidgetBuilder: surfaceWidgetBuilder,
            onTexturePreparing: (descriptor) =>
                _prepareTexture(viewer, descriptor),
          );
    if (!_requiresContextBootstrap) return child;
    return ThermionTextureBootstrap(
      initialize: _initializeViewer,
      child: child,
    );
  }

  Future<void> _prepareTexture(
    ThermionViewer viewer,
    PlatformTextureDescriptor descriptor,
  ) async {
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 || height <= 0) return;

    await viewer.setViewport(width, height);
  }
}

// Inserts [view] into the widget tree by allocating a hardware surface
// and binding to the [view]. The actual implementation
// (e.g. texture vs window, render target vs swapchain, etc) will differ by
// the actual platform; see [ThermionFlutterPluginImpl] for details.
class ThermionWidgetInternal extends StatefulWidget {
  final View view;
  final Widget Function(PlatformTextureDescriptor?, View) surfaceWidgetBuilder;

  /// Applies the descriptor's viewport and camera policy. After failed
  /// presentation this runs again with the previous visible descriptor.
  final Future<void> Function(PlatformTextureDescriptor descriptor)?
  onTexturePreparing;

  const ThermionWidgetInternal({
    super.key,
    required this.view,
    required this.surfaceWidgetBuilder,
    this.onTexturePreparing,
  });

  @override
  State<ThermionWidgetInternal> createState() => _ThermionWidgetInternalState();
}

@visibleForTesting
Widget buildStagedTextureSurface({
  required Widget current,
  Widget? replacement,
}) {
  if (replacement == null) return current;
  return Stack(
    fit: StackFit.expand,
    // The replacement must be mounted so deferred Linux textures receive a
    // populate callback, but the last valid frame stays painted above it.
    children: [replacement, current],
  );
}

typedef _TextureSize = ({int width, int height});

class _ThermionWidgetInternalState extends State<ThermionWidgetInternal> {
  static const _debounceDuration = Duration(milliseconds: 100);

  PlatformTextureDescriptor? _texture;
  PlatformTextureDescriptor? _pendingTexture;
  Timer? _debounceTimer;

  // The first nonzero layout starts asynchronous creation immediately.
  // Same-size rebuilds share this request. Clear it on completion so a
  // later layout can retry if the platform returned no texture.
  _TextureSize? _initialAllocationSize;
  _TextureSize? _currentSize; // Size of the published texture.
  _TextureSize? _requestedSize; // Latest layout, including zero size.

  // A failed resize rebuilds the widget at the same layout size. Do not
  // let that rebuild restart the debounce timer indefinitely.
  Object? _resizeFailure;

  Future<void> _textureOperations = Future<void>.value();

  // Invalidate queued and in-flight work even if the widget switches from
  // view A to B and back to A before the first creation completes.
  int _viewGeneration = 0;

  @override
  void didUpdateWidget(ThermionWidgetInternal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.view, widget.view)) {
      _releaseView(oldWidget.view);
    }
  }

  @override
  void dispose() {
    _releaseView(widget.view);
    super.dispose();
  }

  void _releaseView(View view) {
    _viewGeneration++;
    _debounceTimer?.cancel();
    _initialAllocationSize = null;
    _requestedSize = null;
    _resizeFailure = null;
    _currentSize = null;
    _texture = null;
    _pendingTexture = null;

    // The plugin releases the binding and all its descriptors, including a
    // creation still in flight. Queue teardown before binding a new view.
    _enqueueTextureOperation(
      () => ThermionFlutterPlugin.instance.destroyTextureForView(view),
      'disposing a Thermion widget texture',
    );
  }

  @override
  Widget build(BuildContext context) {
    var dpr = MediaQuery.of(context).devicePixelRatio;

    return LayoutBuilder(
      builder: (ctx, constraints) {
        var width = (constraints.maxWidth * dpr).ceil();
        var height = (constraints.maxHeight * dpr).ceil();

        // Even a layout that needs no allocation supersedes the previous
        // timer and any resize already queued behind texture creation.
        final size = (width: width, height: height);
        if (_requestedSize != size) _resizeFailure = null;
        _requestedSize = size;
        _debounceTimer?.cancel();
        if (width == 0 || height == 0) {
          return const SizedBox.shrink();
        }

        if (size != _currentSize && _resizeFailure == null) {
          _scheduleTextureAllocation(size);
        }

        // Keep showing the old texture during debounce
        return _buildSurface();
      },
    );
  }

  Widget _buildSurface() {
    final pending = _pendingTexture;
    final current = _texture;
    if (pending == null || current == null) {
      return widget.surfaceWidgetBuilder(current ?? pending, widget.view);
    }
    return buildStagedTextureSurface(
      current: widget.surfaceWidgetBuilder(current, widget.view),
      replacement: widget.surfaceWidgetBuilder(pending, widget.view),
    );
  }

  void _scheduleTextureAllocation(_TextureSize size) {
    if (_texture == null && _initialAllocationSize == null) {
      _initialAllocationSize = size;
      _enqueueTextureAllocation(size);
    } else if (size != _initialAllocationSize) {
      _debounceTimer = Timer(
        _debounceDuration,
        () => _enqueueTextureAllocation(size),
      );
    }
  }

  void _enqueueTextureAllocation(
    _TextureSize size, {
    TextureFrameUnavailable? retryFor,
  }) {
    final generation = _viewGeneration;
    _enqueueTextureOperation(() async {
      if (generation != _viewGeneration) return;
      // A new layout or another failed attempt supersedes a queued retry.
      if (!identical(retryFor, _resizeFailure)) return;
      // A resize queued behind the first allocation can become stale.
      if (_initialAllocationSize == null &&
          (size != _requestedSize || size == _currentSize)) {
        return;
      }
      try {
        await _allocateOrResizeTexture(
          size,
          generation,
          retry: retryFor != null,
        );
      } finally {
        if (generation == _viewGeneration) _initialAllocationSize = null;
      }
    }, 'allocating a Thermion widget texture');
  }

  Future<void> _allocateOrResizeTexture(
    _TextureSize size,
    int generation, {
    required bool retry,
  }) async {
    final view = widget.view;
    final (:width, :height) = size;
    bool isCurrent() => mounted && generation == _viewGeneration;

    PlatformTextureDescriptor? texture;

    final previousTexture = _texture;
    final plugin = ThermionFlutterPlugin.instance;
    final staged =
        previousTexture != null && plugin.supportsStagedTextureResize;

    if (previousTexture != null) {
      // Resize existing texture (on Windows this reuses the Flutter
      // texture ID to avoid a black frame flash).
      texture = await plugin.resizeTexture(
        previousTexture,
        view,
        width,
        height,
      );
    } else {
      texture = await plugin.createTextureAndBindToView(view, width, height);
    }

    // A late result belongs to the old view. Its queued teardown owns it.
    if (texture == null || !isCurrent()) return;

    if (staged && !identical(texture, previousTexture)) {
      setState(() => _pendingTexture = texture);

      // Linux can only create its GL texture from populate(), so ensure the
      // hidden replacement has entered the tree before awaiting native bind.
      await WidgetsBinding.instance.endOfFrame;
      if (!isCurrent()) return;

      var prepared = false;
      try {
        await widget.onTexturePreparing?.call(texture);
        prepared = true;
        if (!isCurrent()) return;
        await plugin.prepareTextureForPresentation(texture);
      } catch (error, stackTrace) {
        await plugin.cancelStagedTextureResize(texture, previousTexture, view);
        if (isCurrent()) {
          if (size == _requestedSize) {
            _debounceTimer?.cancel();
            _resizeFailure = error;
          }
          setState(() => _pendingTexture = null);
          // The platform restores the render target and viewport. Reapply
          // the viewer's camera resize policy for the visible dimensions.
          if (prepared) await widget.onTexturePreparing?.call(previousTexture);
        }
        if (error is TextureFrameUnavailable) {
          if (!retry && isCurrent() && identical(_resizeFailure, error)) {
            unawaited(
              error.retryWhenReady.then((_) {
                if (isCurrent() && identical(_resizeFailure, error)) {
                  _enqueueTextureAllocation(size, retryFor: error);
                }
              }),
            );
          }
          return;
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
    } else {
      await widget.onTexturePreparing?.call(texture);
    }

    if (!isCurrent()) return;

    setState(() {
      // Windows updates the descriptor in place. Staged desktop resize swaps
      // to an already-primed descriptor and retires the old one below.
      _texture = texture;
      _pendingTexture = null;
      _currentSize = size;
      _resizeFailure = null;
    });

    if (staged && !identical(previousTexture, texture)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _enqueueTextureOperation(
          () => plugin.retireTextureAfterResize(previousTexture),
          'retiring a resized Thermion widget texture',
        );
      });
    }
  }

  void _enqueueTextureOperation(
    Future<void> Function() operation,
    String context,
  ) {
    final previous = _textureOperations;
    _textureOperations = () async {
      await previous;
      try {
        await operation();
      } catch (exception, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: exception,
            stack: stack,
            library: 'thermion_flutter',
            context: ErrorDescription('while $context'),
          ),
        );
      }
    }();
    unawaited(_textureOperations);
  }
}
