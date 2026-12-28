import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_flutter/src/options.dart';

import 'native_rendering_lifecycle_controller.dart';
import 'platform_texture_descriptor.dart';
import 'platform_texture_descriptor_registry.dart';
import 'platform_texture_descriptor_registry_native.dart';

@visibleForTesting
bool shouldDeferNativeTextureBinding({
  required bool managesFilamentSurface,
  required int hardwareId,
  required bool supportsDeferredBinding,
}) {
  return !managesFilamentSurface && hardwareId == 0 && supportsDeferredBinding;
}

/// Destroys a render target before the textures it references.
///
/// Exposed for regression tests because reversing this order can free imported
/// platform memory while Filament still retains it through the render target.
@visibleForTesting
Future<void> destroyRenderTargetResourcesInOrder({
  required Future<void> Function()? destroyRenderTarget,
  required Future<void> Function()? destroyColorTexture,
  required Future<void> Function()? destroyDepthTexture,
}) async {
  await destroyRenderTarget?.call();
  await destroyColorTexture?.call();
  await destroyDepthTexture?.call();
}

class _FilamentResourceRollbackFailure implements Exception {
  const _FilamentResourceRollbackFailure(this.cause);

  final Object cause;

  @override
  String toString() =>
      'Could not safely roll back partially-created Filament resources: '
      '$cause';
}

/// Owns native platform texture descriptors and their Filament resources.
///
/// Allocation, view binding, resize, deferred cleanup, and destruction stay in
/// one place so imported platform memory always outlives the Filament render
/// target that refers to it.
class NativeTextureSurfaceManager {
  /// [isWindows] and [isLinux] default to the host platform. Tests on
  /// another host pass their own predicates to drive the Windows deferred
  /// render-target path without the Linux native texture marker.
  NativeTextureSurfaceManager({
    required NativeRenderingLifecycleController lifecycle,
    required NativeOptions Function() options,
    PlatformTextureDescriptorAllocator? allocator,
    bool Function()? isWindows,
    bool Function()? isLinux,
  }) : _lifecycle = lifecycle,
       _options = options,
       _isWindows = isWindows ?? _hostIsWindows,
       _isLinux = isLinux ?? _hostIsLinux,
       registry = NativePlatformTextureDescriptorRegistry(
         pauseRendering: lifecycle.pauseRendering,
         resumeRenderingIfReady: lifecycle.resumeRenderingIfReady,
         runTextureMutation: lifecycle.duringTextureMutation,
         androidTextureSource: () => options().androidTextureSource,
         flipLinuxTextureVertically: () => options().backend != Backend.VULKAN,
         allocator: allocator,
       );

  static final _logger = Logger('NativeTextureSurfaceManager');

  final NativeRenderingLifecycleController _lifecycle;
  final NativeOptions Function() _options;
  final bool Function() _isWindows;
  final bool Function() _isLinux;
  final NativePlatformTextureDescriptorRegistry registry;

  static bool _hostIsWindows() => Platform.isWindows;
  static bool _hostIsLinux() => Platform.isLinux;

  /// Linux can notify every registered external texture with one direct FFI
  /// call. Keep this presentation detail here, after the common Dart render
  /// future completes, rather than coupling it to frame scheduling.
  late final void Function()? _markLinuxTextures = _isLinux()
      ? _createLinuxTextureMarker()
      : null;

  // The view can be redirected to an internal target in composite highlight
  // mode, so track the Flutter-facing render target independently.
  final _viewRenderTargets = <View, RenderTarget>{};

  // Windows keeps old render targets alive briefly while the native side
  // blits into a pending replacement image. Each entry records its view so
  // teardown can reap targets whose countdown a stopped render loop will
  // never finish.
  final _deferredRenderTargets = <(View, RenderTarget, int)>[];

  // A Linux descriptor may need to enter the widget tree before populate()
  // can publish its hardware texture. Staged resize waits on this future
  // before rendering the replacement's first visible frame.
  final _replacementBindings = <PlatformTextureDescriptor, Future<void>>{};

  // Never hold the texture mutation lock while waiting for rendering to
  // resume. The widget rolls back first and can be disposed in the meantime.
  final _waitingForFrame = <View, Completer<void>>{};

  bool get hasUnavailableSurfaces => registry.hasUnavailableSurfaces;

  Future<FilamentRenderingContext> getFilamentRenderingContext(
    Backend backend,
  ) {
    return registry.getFilamentRenderingContext(backend);
  }

  Future<void> destroyFilamentRenderingContext() {
    return registry.destroyFilamentRenderingContext();
  }

  /// Releases references whose native resources are owned by a dying engine.
  void onEngineDestroyed() {
    registry.clear();
    _viewRenderTargets.clear();
    _deferredRenderTargets.clear();
    _replacementBindings.clear();
    _waitingForFrame.clear();
  }

  /// Notifies live descriptors and reaps render targets deferred by Windows
  /// resize operations.
  ///
  /// Both advance on submitted passes only. After a Windows resize the native
  /// side blits the previous render target's image on the first submitted
  /// pass and retires it on the second, so the countdown must stay in step
  /// with publishing: running it on an unsubmitted pass destroys that
  /// render target (and its imported image) before native code is done with
  /// it.
  Future<void> onRenderPassCompleted(bool submitted) async {
    if (!submitted) return;

    if (_waitingForFrame.isNotEmpty) {
      final app = FilamentApp.instance;
      if (app != null) {
        _waitingForFrame.removeWhere((view, ready) {
          if (!_isRenderable(app, view)) return false;
          ready.complete();
          return true;
        });
      }
    }

    final markLinuxTextures = _markLinuxTextures;
    if (markLinuxTextures != null) {
      markLinuxTextures();
    } else {
      registry.markFrameAvailable();
    }

    if (_deferredRenderTargets.isEmpty) return;

    final ready = <RenderTarget>[];
    final remaining = <(View, RenderTarget, int)>[];
    for (final (owner, renderTarget, frames) in _deferredRenderTargets) {
      if (frames <= 0) {
        ready.add(renderTarget);
      } else {
        remaining.add((owner, renderTarget, frames - 1));
      }
    }
    _deferredRenderTargets
      ..clear()
      ..addAll(remaining);

    for (final renderTarget in ready) {
      await _destroyRenderTarget(renderTarget);
    }
  }

  static void Function() _createLinuxTextureMarker() {
    final dylib = ffi.DynamicLibrary.process();
    final getPluginHandle = dylib
        .lookupFunction<
          ffi.Pointer<ffi.Void> Function(),
          ffi.Pointer<ffi.Void> Function()
        >('thermion_flutter_get_plugin_handle');
    final markTextures = dylib
        .lookupFunction<
          ffi.Void Function(ffi.Pointer<ffi.Void>),
          void Function(ffi.Pointer<ffi.Void>)
        >('thermion_flutter_mark_textures');

    return () => markTextures(getPluginHandle());
  }

  Future<PlatformTextureDescriptor> createAndBind(
    View view,
    int width,
    int height,
  ) {
    return registry.serialized(
      () => _lifecycle.duringTextureMutation(
        () => _createAndBind(view, width, height),
      ),
    );
  }

  Future<PlatformTextureDescriptor> _createAndBind(
    View view,
    int width,
    int height, {
    PlatformTextureDescriptor? destroyAfterDeferredBinding,
    bool preserveExistingBindings = false,
    Completer<void>? bindingReady,
  }) async {
    if (width == 0 || height == 0) {
      throw ArgumentError(
        'Invalid dimensions for texture descriptor: ${width}x$height',
      );
    }

    final previousBindings = registry.descriptors
        .where((descriptor) => descriptor.boundView == view)
        .toList();
    final descriptor = await registry.create(width, height);
    try {
      // Complete the only fallible view mutation shared by descriptor-managed
      // surfaces before replacing their existing binding.
      await view.setViewport(width, height);

      final mayRequireDeferredBinding =
          descriptor.hardwareId == 0 && descriptor.deferred;
      final managesFilamentSurface = await registry.bindToView(
        descriptor,
        view,
        // Keep the previous descriptor associated with this view until the
        // deferred replacement has a Filament target. Teardown can then find
        // and destroy both descriptors if the widget unmounts while waiting.
        releaseExistingBindings:
            !mayRequireDeferredBinding && !preserveExistingBindings,
      );

      // Prefer a hardware handle returned by native allocation. In particular,
      // Linux Vulkan returns an ExternalVulkanImage pointer here; replacing it
      // with awaitTextureReady's Flutter-side GL texture ID is invalid.
      if (!managesFilamentSurface && descriptor.hardwareId != 0) {
        await _createFilamentResources(descriptor, view, width, height);
        if (!(bindingReady?.isCompleted ?? true)) bindingReady!.complete();
      } else if (shouldDeferNativeTextureBinding(
        managesFilamentSurface: managesFilamentSurface,
        hardwareId: descriptor.hardwareId,
        supportsDeferredBinding: descriptor.deferred,
      )) {
        // Some Linux EGL/OpenGL paths can only publish the hardware texture
        // from Flutter's populate callback, after the Texture widget exists.
        unawaited(
          _completeDeferredBinding(
            descriptor,
            view,
            width,
            height,
            destroyAfterBinding: destroyAfterDeferredBinding,
            bindingReady: bindingReady,
          ),
        );
      } else if (!managesFilamentSurface) {
        throw StateError(
          'Platform texture did not provide a hardware handle and does not '
          'support deferred binding',
        );
      }

      if (managesFilamentSurface && !(bindingReady?.isCompleted ?? true)) {
        bindingReady!.complete();
      }

      return descriptor;
    } catch (error, stackTrace) {
      if (!(bindingReady?.isCompleted ?? true)) {
        bindingReady!.completeError(error, stackTrace);
      }
      if (error is _FilamentResourceRollbackFailure) {
        // The descriptor's platform memory must outlive the Filament objects
        // that could not be destroyed. Detach it from the view but deliberately
        // keep both the descriptor and its native allocation alive.
        await descriptor.releaseBinding();
        _logger.severe(error);
      } else {
        await _destroyAfterBindingFailure(descriptor);
      }
      await _restoreBindingsAfterFailure(previousBindings, view);
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _completeDeferredBinding(
    PlatformTextureDescriptor descriptor,
    View view,
    int width,
    int height, {
    PlatformTextureDescriptor? destroyAfterBinding,
    Completer<void>? bindingReady,
  }) async {
    try {
      final hardwareId = await descriptor.awaitTextureReady();
      await registry.serialized(() async {
        if (!registry.contains(descriptor) || descriptor.destroyed) return;
        await _lifecycle.duringTextureMutation(() async {
          if (!registry.contains(descriptor) || descriptor.destroyed) return;
          descriptor.hardwareId = hardwareId;
          _logger.info(
            'Deferred texture ready: flutter=${descriptor.flutterTextureId} '
            'hardware=$hardwareId',
          );
          await _createFilamentResources(descriptor, view, width, height);
          if (destroyAfterBinding != null &&
              registry.contains(destroyAfterBinding)) {
            await registry.destroy(destroyAfterBinding);
          }
          if (!(bindingReady?.isCompleted ?? true)) bindingReady!.complete();
        });
      });
    } catch (error, stackTrace) {
      if (!(bindingReady?.isCompleted ?? true)) {
        bindingReady!.completeError(error, stackTrace);
      }
      _logger.warning('Deferred texture binding failed', error, stackTrace);
      if (error is _FilamentResourceRollbackFailure) {
        // Keep the platform allocation alive for any Filament object whose
        // rollback failed. It remains registry-owned until engine shutdown.
        await registry.serialized(descriptor.releaseBinding);
        _logger.severe(error);
        return;
      }
      try {
        await registry.serialized(() async {
          if (registry.contains(descriptor)) {
            await _lifecycle.duringTextureMutation(
              () => registry.destroy(descriptor),
            );
          }
        });
      } catch (cleanupError, cleanupStackTrace) {
        _logger.warning(
          'Failed to clean up deferred texture descriptor',
          cleanupError,
          cleanupStackTrace,
        );
      }
    }
  }

  Future<void> _destroyAfterBindingFailure(
    PlatformTextureDescriptor descriptor,
  ) async {
    try {
      await registry.destroy(descriptor);
    } catch (cleanupError, cleanupStackTrace) {
      _logger.warning(
        'Failed to clean up texture descriptor after binding failure',
        cleanupError,
        cleanupStackTrace,
      );
    }
  }

  Future<void> _restoreBindingsAfterFailure(
    List<PlatformTextureDescriptor> descriptors,
    View view,
  ) async {
    for (final descriptor in descriptors) {
      if (!registry.contains(descriptor) || descriptor.destroyed) continue;
      try {
        await registry.bindToView(descriptor, view);
      } catch (error, stackTrace) {
        _logger.warning(
          'Failed to restore the previous texture binding',
          error,
          stackTrace,
        );
      }
    }
  }

  Future<RenderTarget> _createPresentationRenderTarget({
    required FilamentApp app,
    required NativeOptions options,
    required View view,
    required int width,
    required int height,
    required int hardwareId,
    required bool useExternalImage,
    bool updateViewport = false,
    bool throwOnRollbackFailure = false,
  }) async {
    Texture? color;
    Texture? depth;
    RenderTarget? renderTarget;
    try {
      color = await app.createTexture(
        width,
        height,
        importedTextureHandle: useExternalImage ? -1 : hardwareId,
        flags: {
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
          TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
        },
        textureFormat: options.renderTargetColorTextureFormat,
        textureSamplerType: TextureSamplerType.SAMPLER_2D,
      );

      if (useExternalImage) {
        await app.setExternalImage(color, hardwareId);
      }

      depth = await app.createTexture(
        width,
        height,
        flags: {
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
          TextureUsage.TEXTURE_USAGE_DEPTH_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
          TextureUsage.TEXTURE_USAGE_STENCIL_ATTACHMENT,
        },
        textureFormat: options.renderTargetDepthTextureFormat,
        textureSamplerType: TextureSamplerType.SAMPLER_2D,
      );

      renderTarget = await app.createRenderTarget(
        width,
        height,
        color: color,
        depth: depth,
      );

      // Do every operation that can reject the replacement before publishing
      // it in _viewRenderTargets or destroying the previous target.
      final swapChains = await app.getSwapChains();
      final swapChain = swapChains.first;
      // Re-attaching an already-attached view resets its renderOrder to 0,
      // breaking multi-pass pipelines such as HighlightOverlayManager.
      if (!app.renderManager
          .getViewAttachments(swapChain)
          .any((attachment) => attachment.view == view)) {
        await app.renderManager.attach(view, swapChain);
      }
      if (updateViewport) {
        await view.setViewport(width, height);
      }
      await view.setPresentationRenderTarget(renderTarget);
      return renderTarget;
    } catch (error, stackTrace) {
      final rolledBack = await _destroyCreatedRenderTarget(
        renderTarget: renderTarget,
        color: color,
        depth: depth,
      );
      if (throwOnRollbackFailure && !rolledBack) {
        throw _FilamentResourceRollbackFailure(error);
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> _createFilamentResources(
    PlatformTextureDescriptor descriptor,
    View view,
    int width,
    int height,
  ) async {
    final options = _options();
    final useExternalImage = _isWindows() || options.backend == Backend.VULKAN;
    final app = FilamentApp.instance;
    if (app == null) {
      throw StateError('Cannot bind a texture after Filament shutdown');
    }

    final existingRenderTarget = _viewRenderTargets[view];
    final renderTarget = await _createPresentationRenderTarget(
      app: app,
      options: options,
      view: view,
      width: width,
      height: height,
      hardwareId: descriptor.hardwareId,
      useExternalImage: useExternalImage,
      throwOnRollbackFailure: true,
    );

    _viewRenderTargets[view] = renderTarget;
    if (existingRenderTarget != null) {
      await _destroyRenderTargetBestEffort(
        existingRenderTarget,
        'replacing a texture render target',
      );
    }
  }

  Future<PlatformTextureDescriptor> resize(
    PlatformTextureDescriptor texture,
    View view,
    int width,
    int height,
  ) {
    return registry.serialized(
      () => _lifecycle.duringTextureMutation(
        () => _resize(texture, view, width, height),
      ),
    );
  }

  Future<PlatformTextureDescriptor> _resize(
    PlatformTextureDescriptor texture,
    View view,
    int width,
    int height,
  ) async {
    if (_isWindows()) {
      return _resizeWindows(texture, view, width, height);
    }

    if (!Platform.isMacOS && !Platform.isLinux) {
      final newTexture = await _createAndBind(
        view,
        width,
        height,
        destroyAfterDeferredBinding: texture,
      );
      if (!shouldDeferNativeTextureBinding(
        managesFilamentSurface: false,
        hardwareId: newTexture.hardwareId,
        supportsDeferredBinding: newTexture.deferred,
      )) {
        await registry.destroy(texture);
      }
      return newTexture;
    }

    final bindingReady = Completer<void>();
    final newTexture = await _createAndBind(
      view,
      width,
      height,
      preserveExistingBindings: true,
      bindingReady: bindingReady,
    );
    _replacementBindings[newTexture] = bindingReady.future;
    return newTexture;
  }

  /// Priming passes attempted before a staged resize is cancelled, and the
  /// pause between two rejected passes.
  static const _primingAttempts = 3;
  static const _primingRetryDelay = Duration(milliseconds: 16);

  /// Waits for binding and primes the replacement while the scheduler is
  /// paused. A submitted frame from a different view cannot prime this one.
  /// On [TextureFrameUnavailable] the widget restores the previous texture.
  Future<void> prepareForPresentation(PlatformTextureDescriptor texture) async {
    final binding = _replacementBindings[texture];
    if (binding == null) return;
    await binding;

    await registry.serialized(
      () => _lifecycle.duringTextureMutation(() async {
        if (!registry.contains(texture) || texture.destroyed) return;
        final app = FilamentApp.instance;
        if (app == null) {
          throw StateError('Cannot prime a texture after Filament shutdown');
        }
        final view = texture.boundView;
        if (view == null) throw StateError('Replacement texture is unbound');
        if (!await _primeReplacementTexture(app, view)) {
          // A newer resize supersedes the previous wait for this view.
          final ready = Completer<void>();
          _waitingForFrame[view] = ready;
          throw TextureFrameUnavailable(ready.future);
        }
        _waitingForFrame.remove(view);
        await texture.markTextureFrameAvailable();
      }),
    );
  }

  static bool _isRenderable(FilamentApp app, View view) {
    final manager = app.renderManager;
    for (final chain in manager.getAttachedSwapChains(view)) {
      for (final attachment in manager.getViewAttachments(chain)) {
        if (attachment.view == view && attachment.renderable) return true;
      }
    }
    return false;
  }

  /// A paused view must wait for rendering to resume. For frame pacing
  /// rejections, allow a display interval between attempts. Native rendering
  /// checks the actual submitted view list after request-frame hooks run.
  static Future<bool> _primeReplacementTexture(
    FilamentApp app,
    View view,
  ) async {
    for (var attempt = 1; ; attempt++) {
      if (!_isRenderable(app, view)) return false;
      final viewWasSubmitted = app is FFIFilamentApp
          ? await app.render(checkSubmissionFor: view)
          : await app.render();
      // Preserve compatibility with implementations that report no result.
      if (viewWasSubmitted != false) return true;
      if (attempt >= _primingAttempts) return false;
      await Future<void>.delayed(_primingRetryDelay);
    }
  }

  /// The old descriptor remains registered until the first Flutter frame
  /// containing its replacement has completed.
  Future<void> retireAfterResize(PlatformTextureDescriptor texture) {
    return registry.serialized(() async {
      _replacementBindings.remove(texture);
      if (registry.contains(texture)) {
        await registry.destroy(texture);
      }
    });
  }

  /// Rebinds the last visible descriptor if preparing its replacement fails.
  Future<void> cancelStagedResize(
    PlatformTextureDescriptor replacement,
    PlatformTextureDescriptor previous,
    View view,
  ) {
    return registry.serialized(
      () => _lifecycle.duringTextureMutation(() async {
        _replacementBindings.remove(replacement);
        if (!registry.contains(previous) || previous.destroyed) return;

        await registry.bindToView(previous, view);
        await view.setViewport(previous.width, previous.height);
        await _createFilamentResources(
          previous,
          view,
          previous.width,
          previous.height,
        );
        if (registry.contains(replacement)) {
          await registry.destroy(replacement);
        }
      }),
    );
  }

  Future<PlatformTextureDescriptor> _resizeWindows(
    PlatformTextureDescriptor texture,
    View view,
    int width,
    int height,
  ) async {
    final externalImage = await registry.resizeWindowsTexture(
      texture,
      width,
      height,
    );
    final existingRenderTarget = _viewRenderTargets[view];
    final RenderTarget renderTarget;
    try {
      final app = FilamentApp.instance;
      if (app == null) {
        throw StateError('Cannot resize a texture after Filament shutdown');
      }

      renderTarget = await _createPresentationRenderTarget(
        app: app,
        options: _options(),
        view: view,
        width: width,
        height: height,
        hardwareId: externalImage,
        useExternalImage: true,
        updateViewport: true,
      );
    } catch (error, stackTrace) {
      try {
        await registry.cancelWindowsTextureResize(texture);
      } catch (cleanupError, cleanupStackTrace) {
        _logger.severe(
          'Failed to cancel native Windows texture resize',
          cleanupError,
          cleanupStackTrace,
        );
      }
      Error.throwWithStackTrace(error, stackTrace);
    }

    _viewRenderTargets[view] = renderTarget;
    if (existingRenderTarget != null) {
      _deferredRenderTargets.add((view, existingRenderTarget, 5));
    }

    texture.hardwareId = externalImage;
    texture.width = width;
    texture.height = height;
    return texture;
  }

  Future<void> destroyForView(View view) {
    return registry.serialized(
      () => _lifecycle.duringTextureMutation(() async {
        _waitingForFrame.remove(view);
        final unregistersTextures = registry.descriptors.any(
          (descriptor) => descriptor.boundView == view,
        );
        await registry.destroyBindingsForView(
          view,
          beforeDescriptorDestroy: () => _destroyRenderTargetForView(view),
        );
        if (unregistersTextures) {
          await _destroyDeferredRenderTargetsForView(view);
        }
        _replacementBindings.removeWhere(
          (descriptor, _) =>
              descriptor.boundView == view || descriptor.destroyed,
        );
      }),
    );
  }

  /// Reaps render targets whose countdown a render loop that stopped after a
  /// Windows resize will never finish.
  ///
  /// Callers must have unregistered the view's Flutter textures first, as
  /// [destroyForView] does: native code then drops its pending resize swap
  /// and ignores frame notifications for the unregistered ID, and a retired
  /// surface can no longer be blitted, so nothing reads these targets'
  /// images again before Filament frees them.
  Future<void> _destroyDeferredRenderTargetsForView(View view) async {
    final reapable = _deferredRenderTargets
        .where((entry) => entry.$1 == view)
        .toList();
    if (reapable.isEmpty) return;

    _deferredRenderTargets.removeWhere((entry) => entry.$1 == view);
    if (FilamentApp.instance == null) {
      // The engine owns resources that survived until shutdown.
      return;
    }
    for (final (_, renderTarget, _) in reapable) {
      await _destroyRenderTargetBestEffort(
        renderTarget,
        'reaping a render target deferred by a resize',
      );
    }
  }

  Future<void> _destroyRenderTargetForView(View view) async {
    final renderTarget = _viewRenderTargets[view];
    if (renderTarget == null) return;

    final app = FilamentApp.instance;
    if (app == null) {
      // The engine owns resources that survived until shutdown.
      _viewRenderTargets.remove(view);
      return;
    }

    await view.setPresentationRenderTarget(null);
    await _destroyRenderTarget(renderTarget);
    if (identical(_viewRenderTargets[view], renderTarget)) {
      _viewRenderTargets.remove(view);
    }
  }

  Future<void> _destroyRenderTarget(RenderTarget renderTarget) async {
    final color = await renderTarget.getColorTexture();
    final depth = await renderTarget.getDepthTexture();
    await destroyRenderTargetResourcesInOrder(
      destroyRenderTarget: renderTarget.destroy,
      destroyColorTexture: color.destroy,
      destroyDepthTexture: depth.destroy,
    );
  }

  Future<bool> _destroyCreatedRenderTarget({
    required RenderTarget? renderTarget,
    required Texture? color,
    required Texture? depth,
  }) async {
    try {
      await destroyRenderTargetResourcesInOrder(
        destroyRenderTarget: renderTarget?.destroy,
        destroyColorTexture: color?.destroy,
        destroyDepthTexture: depth?.destroy,
      );
      return true;
    } catch (error, stackTrace) {
      _logger.warning(
        'Failed to roll back partially-created Filament resources',
        error,
        stackTrace,
      );
      return false;
    }
  }

  Future<void> _destroyRenderTargetBestEffort(
    RenderTarget renderTarget,
    String operation,
  ) async {
    try {
      await _destroyRenderTarget(renderTarget);
    } catch (error, stackTrace) {
      // The replacement is already committed. Do not tear it back down because
      // cleanup of the superseded target failed; retain the old resources and
      // keep the new surface usable.
      _logger.warning(
        'Failed while $operation; retaining superseded resources',
        error,
        stackTrace,
      );
    }
  }
}
