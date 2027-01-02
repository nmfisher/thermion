import 'dart:async';
import 'dart:convert';
import 'package:thermion_dart/src/bindings/stack_scope.dart';
import 'package:thermion_dart/src/bindings/string_buffer.dart';
import 'package:logging/logging.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/src/filament/src/implementation/highlight_overlay_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_render_target.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_scene.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_color_grading.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'ffi_filament_app.dart';

import 'ffi_camera.dart';

class FFIView extends View<Pointer<TView>> {
  late final _logger = Logger(this.runtimeType.toString());

  final Pointer<TView> view;
  final FFIFilamentApp _app;

  // Reading a name can take several native calls while the buffer grows.
  // Finish the whole read before renaming or destroying its source view.
  Future<void> _nameOperations = Future.value();
  bool _destroyRequested = false;
  bool _hasMaterialOverride = false;

  Future<T> _serializeNameOperation<T>(Future<T> Function() operation) {
    if (_destroyRequested) return Future.error(StateError('View destruction has started'));
    final result = _nameOperations.then((_) => operation());
    // A failed read still finishes its turn. It must not block later cleanup.
    _nameOperations = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Pointer<TView> getNativeHandle() => view;

  RenderTarget? renderTarget;

  CallbackHolder<PickCallbackFunction>? _onPickResultHolder;
  int _pendingPickCount = 0;
  bool _viewDestroyed = false;

  void _disposePickCallbackIfFinished() {
    // Filament can finish a GPU pick after destroying its view. Keep the
    // callback registered until those results arrive, then release it.
    if (_viewDestroyed && _pendingPickCount == 0) {
      _onPickResultHolder?.dispose();
      _onPickResultHolder = null;
    }
  }

  FFIView(this.view, this._app) {
    final renderTargetPtr = View_getRenderTarget(view);
    if (renderTargetPtr != nullptr) {
      renderTarget = FFIRenderTarget(renderTargetPtr, _app);
    }
  }

  Future destroy() async {
    _destroyRequested = true;
    _pickRequests?.fillRange(0, _pickRequests!.length, null);
    await _nameOperations;
    if (_hasMaterialOverride) {
      await setMaterialOverride(null);
    }
    await withVoidCallback(
      (requestId, cb) => Engine_destroyViewJobThread(_app.jobThreadHandle, _app.engine, view, requestId, cb),
    );
    _viewDestroyed = true;
    _disposePickCallbackIfFinished();
  }

  @override
  Future setViewport(int width, int height) async {
    await withVoidCallback(
      (requestId, cb) => View_setViewportJobThread(_app.jobThreadHandle, view, width, height, requestId, cb),
    );

    await _highlightOverlayManager?.setViewport(width, height);
  }

  @override
  Future setViewportRect(int left, int bottom, int width, int height) async {
    if (left < 0 || bottom < 0 || width < 0 || height < 0) {
      throw ArgumentError(
        'Viewport rectangle values must be non-negative: '
        'left=$left, bottom=$bottom, width=$width, height=$height',
      );
    }
    await withVoidCallback(
      (requestId, cb) =>
          View_setViewportRectJobThread(_app.jobThreadHandle, view, left, bottom, width, height, requestId, cb),
    );

    await _highlightOverlayManager?.setViewportRect(left, bottom, width, height);
  }

  Future<RenderTarget?> getRenderTarget() async {
    return renderTarget;
  }

  @override
  Future setRenderTarget(RenderTarget? renderTarget) async {
    if (renderTarget != null) {
      await withVoidCallback(
        (requestId, cb) =>
            View_setRenderTargetJobThread(_app.jobThreadHandle, view, renderTarget.getNativeHandle(), requestId, cb),
      );
      this.renderTarget = renderTarget;
    } else {
      await withVoidCallback(
        (requestId, cb) => View_setRenderTargetJobThread(_app.jobThreadHandle, view, nullptr, requestId, cb),
      );
      this.renderTarget = null;
    }
  }

  @override
  Future setPresentationRenderTarget(RenderTarget? renderTarget) async {
    final overlay = _highlightOverlayManager;
    if (overlay == null) {
      await setRenderTarget(renderTarget);
      return;
    }

    // Keep both this view and the overlay's edge-detection view targeting the
    // same platform-owned target (or swapchain when null) so the overlay blends
    // directly onto this view's output and both release it before destruction.
    await overlay.setRenderTarget(this, renderTarget);
  }

  @override
  Future setCamera(Camera? camera) async {
    if (camera == null) {
      await withVoidCallback(
        (requestId, cb) => View_setCameraJobThread(_app.jobThreadHandle, view, nullptr, requestId, cb),
      );
    } else {
      await withVoidCallback(
        (requestId, cb) => View_setCameraJobThread(_app.jobThreadHandle, view, camera.getNativeHandle(), requestId, cb),
      );
    }

    // Sync the silhouette view's camera with the main view
    await _highlightOverlayManager?.setCamera(camera);
  }

  @override
  Future<Viewport> getViewport() async {
    return withStackScope(() {
      final vp = View_getViewport(view);
      return Viewport(vp.left, vp.bottom, vp.width, vp.height);
    });
  }

  @override
  Future<Camera?> getCamera() async {
    final cameraPtr = View_getCamera(view);
    return cameraPtr == nullptr ? null : FFICamera(cameraPtr, _app);
  }

  @override
  Future setAntiAliasing(bool msaa, bool fxaa, bool taa) async {
    await withVoidCallback(
      (requestId, cb) => View_setAntiAliasingJobThread(_app.jobThreadHandle, view, msaa, fxaa, taa, requestId, cb),
    );
  }

  @override
  Future setMultiSampleAntiAliasingOptions(MultiSampleAntiAliasingOptions options) async {
    if (options.sampleCount < 0 || options.sampleCount > 255) {
      throw ArgumentError.value(options.sampleCount, 'sampleCount', 'must be between 0 and 255');
    }
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tOptions = StructAllocator.create<TMultiSampleAntiAliasingOptions>();
        tOptions.sampleCount = options.sampleCount;
        tOptions.customResolve = options.customResolve;
        View_setMultiSampleAntiAliasingOptionsJobThread(_app.jobThreadHandle, view, tOptions, requestId, cb);
      }),
    );
  }

  @override
  MultiSampleAntiAliasingOptions getMultiSampleAntiAliasingOptions() {
    return withStackScope(() {
      final tOptions = View_getMultiSampleAntiAliasingOptions(view);
      return MultiSampleAntiAliasingOptions(sampleCount: tOptions.sampleCount, customResolve: tOptions.customResolve);
    });
  }

  @override
  Future setTemporalAntiAliasingOptions(TemporalAntiAliasingOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tOptions = StructAllocator.create<TTemporalAntiAliasingOptions>();
        tOptions.feedback = options.feedback;
        tOptions.sharpness = options.sharpness;
        tOptions.lodBias = options.lodBias;
        tOptions.varianceGamma = options.varianceGamma;
        tOptions.preventFlickering = options.preventFlickering;
        tOptions.boxType = options.boxType.index;
        tOptions.boxClipping = options.boxClipping.index;
        tOptions.jitterPattern = options.jitterPattern.index;
        tOptions.upscaling = options.upscaling;
        tOptions.depthDisocclusion = options.depthDisocclusion;
        View_setTemporalAntiAliasingOptionsJobThread(_app.jobThreadHandle, view, tOptions, requestId, cb);
      }),
    );
  }

  @override
  TemporalAntiAliasingOptions getTemporalAntiAliasingOptions() {
    return withStackScope(() {
      final tOptions = View_getTemporalAntiAliasingOptions(view);
      return TemporalAntiAliasingOptions(
        feedback: tOptions.feedback,
        sharpness: tOptions.sharpness,
        lodBias: tOptions.lodBias,
        varianceGamma: tOptions.varianceGamma,
        preventFlickering: tOptions.preventFlickering,
        boxType: TaaBoxType.values[tOptions.boxType],
        boxClipping: TaaBoxClipping.values[tOptions.boxClipping],
        jitterPattern: TaaJitterPattern.values[tOptions.jitterPattern],
        upscaling: tOptions.upscaling,
        depthDisocclusion: tOptions.depthDisocclusion,
        enabled: tOptions.enabled,
      );
    });
  }

  @override
  Future<void> setMotionVectorsOptions(MotionVectorsOptions options) async {
    await withVoidCallback(
      (requestId, cb) =>
          View_setMotionVectorsOptionsJobThread(_app.jobThreadHandle, view, options.enabled, requestId, cb),
    );
  }

  @override
  MotionVectorsOptions getMotionVectorsOptions() {
    return MotionVectorsOptions(enabled: View_getMotionVectorsEnabled(view));
  }

  @override
  Future setPostProcessing(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setPostProcessingJobThread(_app.jobThreadHandle, view, enabled, requestId, cb),
    );
  }

  @override
  Future setFrustumCullingEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setFrustumCullingEnabledJobThread(_app.jobThreadHandle, view, enabled, requestId, cb),
    );
  }

  @override
  @Deprecated('Resets every other bloom field to the engine default on each call. Use setBloomOptions instead.')
  Future setBloom(bool enabled, double strength) async {
    await withVoidCallback((requestId, cb) {
      View_setBloomJobThread(_app.jobThreadHandle, view, enabled, strength, requestId, cb);
    });
  }

  @override
  Future setBloomOptions(BloomOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tOptions = StructAllocator.create<TBloomOptions>();
        _writeBloomOptions(tOptions, options);
        View_setBloomOptionsJobThread(_app.jobThreadHandle, view, tOptions, requestId, cb);
      }),
    );
  }

  void _writeBloomOptions(TBloomOptions tOptions, BloomOptions options) {
    tOptions.dirt = (options.dirt as FFITexture?)?.pointer ?? nullptr;
    tOptions.dirtStrength = options.dirtStrength;
    tOptions.strength = options.strength;
    tOptions.resolution = options.resolution;
    tOptions.levels = options.levels;
    tOptions.blendMode = options.blendMode.index;
    tOptions.threshold = options.threshold;
    tOptions.enabled = options.enabled;
    tOptions.highlight = options.highlight;
    tOptions.quality = options.quality.index;
    tOptions.lensFlare = options.lensFlare;
    tOptions.starburst = options.starburst;
    tOptions.chromaticAberration = options.chromaticAberration;
    tOptions.ghostCount = options.ghostCount;
    tOptions.ghostSpacing = options.ghostSpacing;
    tOptions.ghostThreshold = options.ghostThreshold;
    tOptions.haloThickness = options.haloThickness;
    tOptions.haloRadius = options.haloRadius;
    tOptions.haloThreshold = options.haloThreshold;
  }

  @override
  Future<BloomOptions> getBloomOptions() async {
    // The struct is filled in on the job thread before the completion callback
    // is dispatched, so it is complete once withSizeCallback returns.
    final out = allocate<TBloomOptions>(sizeOf<TBloomOptions>());
    try {
      await withSizeCallback((callback) => View_getBloomOptionsJobThread(_app.jobThreadHandle, view, out, callback));
      // Indexed access resolves to Pointer's [] natively and to the generated
      // extension's [] on web, where Pointer has no `ref`.
      final tOptions = out[0];
      return BloomOptions(
        dirt: tOptions.dirt == nullptr ? null : FFITexture.borrowed(_app.engine, tOptions.dirt, _app),
        dirtStrength: tOptions.dirtStrength,
        strength: tOptions.strength,
        resolution: tOptions.resolution,
        levels: tOptions.levels,
        blendMode: BloomBlendMode.values[tOptions.blendMode],
        threshold: tOptions.threshold,
        enabled: tOptions.enabled,
        highlight: tOptions.highlight,
        quality: QualityLevel.values[tOptions.quality],
        lensFlare: tOptions.lensFlare,
        starburst: tOptions.starburst,
        chromaticAberration: tOptions.chromaticAberration,
        ghostCount: tOptions.ghostCount,
        ghostSpacing: tOptions.ghostSpacing,
        ghostThreshold: tOptions.ghostThreshold,
        haloThickness: tOptions.haloThickness,
        haloRadius: tOptions.haloRadius,
        haloThreshold: tOptions.haloThreshold,
      );
    } finally {
      free(out);
    }
  }

  @override
  Future<ColorGradingBuilder> createColorGradingBuilder() async {
    final builderPtr = await withPointerCallback<TColorGradingBuilder>(
      (cb) => ColorGradingBuilder_createJobThread(_app.jobThreadHandle, cb),
    );
    if (builderPtr == nullptr) {
      throw Exception('Failed to create ColorGradingBuilder');
    }
    return FFIColorGradingBuilder(builderPtr, _app);
  }

  @override
  Future setColorGrading(ColorGrading? colorGrading) async {
    // Non-owning, like Filament's View::setColorGrading: the caller remains
    // responsible for destroying the grading (after dissociating it from all
    // views) - see [View.setColorGrading].
    await withVoidCallback(
      (requestId, cb) => View_setColorGradingJobThread(
        _app.jobThreadHandle,
        view,
        colorGrading?.getNativeHandle() ?? nullptr,
        requestId,
        cb,
      ),
    );
  }

  @override
  Future<ColorGrading?> getColorGrading() async {
    final colorGradingPtr = View_getColorGrading(view);
    if (colorGradingPtr == nullptr) {
      return null;
    }
    return FFIColorGrading(colorGradingPtr, _app);
  }

  Future setStencilBufferEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setStencilBufferEnabledJobThread(_app.jobThreadHandle, view, enabled, requestId, cb),
    );
  }

  Future<bool> isStencilBufferEnabled() async {
    return View_isStencilBufferEnabled(view);
  }

  Future setDithering(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setDitheringEnabledJobThread(_app.jobThreadHandle, view, enabled, requestId, cb),
    );
  }

  Future<bool> isDitheringEnabled() async {
    return View_isDitheringEnabled(view);
  }

  @override
  Future setRenderQuality(QualityLevel quality) async {
    await withVoidCallback(
      (requestId, cb) => View_setRenderQualityJobThread(_app.jobThreadHandle, view, quality.index, requestId, cb),
    );
  }

  Future setScene(Scene? scene) async {
    await withVoidCallback(
      (requestId, cb) =>
          View_setSceneJobThread(_app.jobThreadHandle, view, scene?.getNativeHandle() ?? nullptr, requestId, cb),
    );
  }

  @override
  Future setLayerVisibility(VisibilityLayers layer, bool visible) async {
    await withVoidCallback(
      (requestId, cb) => View_setLayerEnabledJobThread(_app.jobThreadHandle, view, layer.value, visible, requestId, cb),
    );
  }

  Future setBlendMode(BlendMode blendMode) async {
    await withVoidCallback(
      (requestId, cb) => View_setBlendModeJobThread(_app.jobThreadHandle, view, blendMode.index, requestId, cb),
    );
  }

  FFIScene? _scene;

  @override
  Future<Scene> getScene() async {
    if (_scene == null) {
      _scene = FFIScene(View_getScene(view), _app);
    }
    return _scene!;
  }

  int _pickRequestId = -1;

  static int kMaxPickRequests = 1024;
  List<({void Function(PickResult) handler, int x, int y, int viewportHeight})?>? _pickRequests;

  ///
  ///
  ///
  @override
  Future pick(int x, int y, void Function(PickResult) resultHandler) async {
    if (_destroyRequested) throw StateError('View destruction has started');
    final viewport = await getViewport();
    // Destruction may have started while we awaited the viewport.
    if (_destroyRequested) return;

    final pickRequests = _pickRequests ??=
        List<({void Function(PickResult) handler, int x, int y, int viewportHeight})?>.filled(kMaxPickRequests, null);
    final onPickResultHolder = _onPickResultHolder ??= _onPickResult.asCallback();

    _pickRequestId++;
    var pickRequestId = _pickRequestId;

    pickRequests[pickRequestId % kMaxPickRequests] = (
      handler: resultHandler,
      x: x,
      y: y,
      viewportHeight: viewport.height,
    );

    y = viewport.height - y;
    _pendingPickCount++;
    try {
      // Always on the job thread: View::pick links a query into the list
      // the render job reads twice per frame without a lock, so calling
      // View_pick from the Dart thread could land between the two reads
      // (FrameGraph::assertValid abort on Windows after repeated picks).
      View_pickJobThread(_app.jobThreadHandle, view, pickRequestId, x, y, onPickResultHolder.pointer);
    } catch (_) {
      _pendingPickCount--;
      pickRequests[pickRequestId % kMaxPickRequests] = null;
      rethrow;
    }
  }

  void _onPickResult(
    int requestId,
    ThermionEntity entityId,
    double depth,
    double fragX,
    double fragY,
    double fragZ,
  ) async {
    _pendingPickCount--;
    if (_destroyRequested) {
      _disposePickCallbackIfFinished();
      return;
    }

    final pickRequests = _pickRequests;
    final modRequestId = requestId % kMaxPickRequests;
    if (pickRequests == null || pickRequests[modRequestId] == null) {
      _logger.severe(
        """Warning : pick result received with no matching request ID. """
        """This indicates you're clearing the pick cache too quickly""",
      );
      return;
    }
    final (:handler, :x, :y, :viewportHeight) = pickRequests[modRequestId]!;
    pickRequests[modRequestId] = null;

    handler.call((
      entity: entityId,
      x: x,
      y: y,
      depth: depth,
      fragX: fragX,
      fragY: viewportHeight - fragY,
      fragZ: fragZ,
    ));
  }

  @override
  Future setFogOptions(FogOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tFogOptions = StructAllocator.create<TFogOptions>();

        tFogOptions.distance = options.distance;
        tFogOptions.cutOffDistance = options.cutOffDistance;
        tFogOptions.maximumOpacity = options.maximumOpacity;
        tFogOptions.height = options.height;
        tFogOptions.heightFalloff = options.heightFalloff;
        tFogOptions.density = options.density;
        tFogOptions.inScatteringStart = options.inScatteringStart;
        tFogOptions.inScatteringSize = options.inScatteringSize;
        tFogOptions.fogColorFromIbl = options.fogColorFromIbl;
        tFogOptions.skyColor = (options.skyColor as FFITexture?)?.pointer ?? nullptr;
        tFogOptions.linearColorR = options.linearColor.r;
        tFogOptions.linearColorG = options.linearColor.g;
        tFogOptions.linearColorB = options.linearColor.b;
        tFogOptions.enabled = options.enabled;
        View_setFogOptionsJobThread(_app.jobThreadHandle, this.view, tFogOptions, requestId, cb);
      }),
    );
  }

  @override
  FogOptions getFogOptions() {
    return withStackScope(() {
      final tOptions = View_getFogOptions(view);

      Texture? skyColor;
      if (tOptions.skyColor != nullptr) {
        skyColor = FFITexture(_app.engine, tOptions.skyColor, _app);
      }

      return FogOptions(
        enabled: tOptions.enabled,
        distance: tOptions.distance,
        cutOffDistance: tOptions.cutOffDistance,
        maximumOpacity: tOptions.maximumOpacity,
        height: tOptions.height,
        heightFalloff: tOptions.heightFalloff,
        linearColor: Vector3(tOptions.linearColorR, tOptions.linearColorG, tOptions.linearColorB),
        density: tOptions.density,
        inScatteringStart: tOptions.inScatteringStart,
        inScatteringSize: tOptions.inScatteringSize,
        fogColorFromIbl: tOptions.fogColorFromIbl,
        skyColor: skyColor,
      );
    });
  }

  @override
  Future setAmbientOcclusionOptions(AmbientOcclusionOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tAmbientOcclusionOptions = StructAllocator.create<TAmbientOcclusionOptions>();

        tAmbientOcclusionOptions.aoType = options.aoType.index;
        tAmbientOcclusionOptions.radius = options.radius;
        tAmbientOcclusionOptions.power = options.power;
        tAmbientOcclusionOptions.bias = options.bias;
        tAmbientOcclusionOptions.resolution = options.resolution;
        tAmbientOcclusionOptions.intensity = options.intensity;
        tAmbientOcclusionOptions.bilateralThreshold = options.bilateralThreshold;
        tAmbientOcclusionOptions.quality = options.quality.index;
        tAmbientOcclusionOptions.lowPassFilter = options.lowPassFilter.index;
        tAmbientOcclusionOptions.upsampling = options.upsampling.index;
        tAmbientOcclusionOptions.enabled = options.enabled;
        tAmbientOcclusionOptions.bentNormals = options.bentNormals;
        tAmbientOcclusionOptions.minHorizonAngleRad = options.minHorizonAngleRad;

        // Copy SSCT options
        tAmbientOcclusionOptions.ssct.lightConeRad = options.ssct.lightConeRad;
        tAmbientOcclusionOptions.ssct.shadowDistance = options.ssct.shadowDistance;
        tAmbientOcclusionOptions.ssct.contactDistanceMax = options.ssct.contactDistanceMax;
        tAmbientOcclusionOptions.ssct.intensity = options.ssct.intensity;
        tAmbientOcclusionOptions.ssct.lightDirectionX = options.ssct.lightDirection[0];
        tAmbientOcclusionOptions.ssct.lightDirectionY = options.ssct.lightDirection[1];
        tAmbientOcclusionOptions.ssct.lightDirectionZ = options.ssct.lightDirection[2];
        tAmbientOcclusionOptions.ssct.depthBias = options.ssct.depthBias;
        tAmbientOcclusionOptions.ssct.depthSlopeBias = options.ssct.depthSlopeBias;
        tAmbientOcclusionOptions.ssct.sampleCount = options.ssct.sampleCount;
        tAmbientOcclusionOptions.ssct.rayCount = options.ssct.rayCount;
        tAmbientOcclusionOptions.ssct.enabled = options.ssct.enabled;

        // Copy GTAO options
        tAmbientOcclusionOptions.gtao.sampleSliceCount = options.gtao.sampleSliceCount;
        tAmbientOcclusionOptions.gtao.sampleStepsPerSlice = options.gtao.sampleStepsPerSlice;
        tAmbientOcclusionOptions.gtao.thicknessHeuristic = options.gtao.thicknessHeuristic;
        tAmbientOcclusionOptions.gtao.useVisibilityBitmasks = options.gtao.useVisibilityBitmasks;
        tAmbientOcclusionOptions.gtao.constThickness = options.gtao.constThickness;
        tAmbientOcclusionOptions.gtao.linearThickness = options.gtao.linearThickness;

        View_setAmbientOcclusionOptionsJobThread(_app.jobThreadHandle, view, tAmbientOcclusionOptions, requestId, cb);
      }),
    );
  }

  @override
  AmbientOcclusionOptions getAmbientOcclusionOptions() {
    return withStackScope(() {
      final tOptions = View_getAmbientOcclusionOptions(view);

      return AmbientOcclusionOptions(
        aoType: AmbientOcclusionType.values[tOptions.aoType],
        radius: tOptions.radius,
        power: tOptions.power,
        bias: tOptions.bias,
        resolution: tOptions.resolution,
        intensity: tOptions.intensity,
        bilateralThreshold: tOptions.bilateralThreshold,
        quality: QualityLevel.values[tOptions.quality],
        lowPassFilter: QualityLevel.values[tOptions.lowPassFilter],
        upsampling: QualityLevel.values[tOptions.upsampling],
        enabled: tOptions.enabled,
        bentNormals: tOptions.bentNormals,
        minHorizonAngleRad: tOptions.minHorizonAngleRad,
        ssct: SsctOptions(
          lightConeRad: tOptions.ssct.lightConeRad,
          shadowDistance: tOptions.ssct.shadowDistance,
          contactDistanceMax: tOptions.ssct.contactDistanceMax,
          intensity: tOptions.ssct.intensity,
          lightDirection: [tOptions.ssct.lightDirectionX, tOptions.ssct.lightDirectionY, tOptions.ssct.lightDirectionZ],
          depthBias: tOptions.ssct.depthBias,
          depthSlopeBias: tOptions.ssct.depthSlopeBias,
          sampleCount: tOptions.ssct.sampleCount,
          rayCount: tOptions.ssct.rayCount,
          enabled: tOptions.ssct.enabled,
        ),
        gtao: GtaoOptions(
          sampleSliceCount: tOptions.gtao.sampleSliceCount,
          sampleStepsPerSlice: tOptions.gtao.sampleStepsPerSlice,
          thicknessHeuristic: tOptions.gtao.thicknessHeuristic,
          useVisibilityBitmasks: tOptions.gtao.useVisibilityBitmasks,
          constThickness: tOptions.gtao.constThickness,
          linearThickness: tOptions.gtao.linearThickness,
        ),
      );
    });
  }

  @override
  Future setFrontFaceWindingInverted(bool inverted) async {
    await withVoidCallback(
      (requestId, cb) => View_setFrontFaceWindingInvertedJobThread(_app.jobThreadHandle, view, inverted, requestId, cb),
    );
  }

  Future setShadowsEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setShadowsEnabledJobThread(_app.jobThreadHandle, this.view, enabled, requestId, cb),
    );
  }

  @override
  Future<void> setTighterShadowCasterCullingEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) =>
          View_setTighterShadowCasterCullingEnabledJobThread(_app.jobThreadHandle, view, enabled, requestId, cb),
    );
  }

  @override
  bool isTighterShadowCasterCullingEnabled() => View_isTighterShadowCasterCullingEnabled(view);

  @override
  Future setShadowType(ShadowType shadowType) async {
    await withVoidCallback(
      (requestId, cb) => View_setShadowTypeJobThread(_app.jobThreadHandle, view, shadowType.index, requestId, cb),
    );
  }

  @override
  Future<ShadowType> getShadowType() async {
    final shadowTypeIndex = View_getShadowType(view);
    return ShadowType.values[shadowTypeIndex];
  }

  @override
  Future setSoftShadowOptions(SoftShadowOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tSoftShadowOptions = StructAllocator.create<TSoftShadowOptions>();
        tSoftShadowOptions.penumbraScale = options.penumbraScale;
        tSoftShadowOptions.penumbraRatioScale = options.penumbraRatioScale;
        tSoftShadowOptions.maxPenumbraRatio = options.maxPenumbraRatio;
        tSoftShadowOptions.maxSearchRadius = options.maxSearchRadius;
        View_setSoftShadowOptionsJobThread(_app.jobThreadHandle, view, tSoftShadowOptions, requestId, cb);
      }),
    );
  }

  @override
  SoftShadowOptions getSoftShadowOptions() {
    return withStackScope(() {
      final tSoftShadowOptions = View_getSoftShadowOptions(view);
      return SoftShadowOptions(
        penumbraScale: tSoftShadowOptions.penumbraScale,
        penumbraRatioScale: tSoftShadowOptions.penumbraRatioScale,
        maxPenumbraRatio: tSoftShadowOptions.maxPenumbraRatio,
        maxSearchRadius: tSoftShadowOptions.maxSearchRadius,
      );
    });
  }

  @override
  int getVisibleRenderableCount() => View_getVisibleRenderableCount(view);

  @override
  Future setVsmShadowOptions(VsmShadowOptions options) async {
    await withVoidCallback(
      (requestId, cb) => withStackScope(() {
        final tVsmShadowOptions = StructAllocator.create<TVsmShadowOptions>();
        tVsmShadowOptions.anisotropy = options.anisotropy;
        tVsmShadowOptions.mipmapping = options.mipmapping;
        tVsmShadowOptions.msaaSamples = options.msaaSamples;
        tVsmShadowOptions.highPrecision = options.highPrecision;
        tVsmShadowOptions.minVarianceScale = options.minVarianceScale;
        tVsmShadowOptions.lightBleedReduction = options.lightBleedReduction;
        View_setVsmShadowOptionsJobThread(_app.jobThreadHandle, view, tVsmShadowOptions, requestId, cb);
      }),
    );
  }

  @override
  VsmShadowOptions getVsmShadowOptions() {
    return withStackScope(() {
      final tVsmShadowOptions = View_getVsmShadowOptions(view);
      return VsmShadowOptions(
        anisotropy: tVsmShadowOptions.anisotropy,
        mipmapping: tVsmShadowOptions.mipmapping,
        msaaSamples: tVsmShadowOptions.msaaSamples,
        highPrecision: tVsmShadowOptions.highPrecision,
        minVarianceScale: tVsmShadowOptions.minVarianceScale,
        lightBleedReduction: tVsmShadowOptions.lightBleedReduction,
      );
    });
  }

  HighlightOverlayManager? _highlightOverlayManager;

  HighlightOverlayManager? getHighlightOverlay() {
    return _highlightOverlayManager;
  }

  //
  Future _enableHighlightOverlay() async {
    final rm = _app.renderManager;
    final swapChains = rm.getAttachedSwapChains(this).toList();
    if (swapChains.isEmpty) {
      throw Exception("View must be attached to a swapchain first");
    }

    if (_highlightOverlayManager == null) {
      final vp = await getViewport();
      final width = vp.width > 0 ? vp.width : 1;
      final height = vp.height > 0 ? vp.height : 1;

      // Create manager if not exists
      _highlightOverlayManager = await HighlightOverlayManager.create(_app, width, height);

      // Set the camera - silhouette view shares the main camera
      final camera = await getCamera();
      await _highlightOverlayManager!.setCamera(camera);
    }

    // Configure output: render target (macOS/iOS) or swapchain (web/Android)
    await rm.detach(this, swapChain: swapChains.first);
    await rm.attach(_highlightOverlayManager!.silhouetteView, swapChains.first, renderOrder: 0);
    await rm.attach(this, swapChains.first, renderOrder: 1);
    await rm.attach(_highlightOverlayManager!.overlayView, swapChains.first, renderOrder: 2);

    if (renderTarget != null) {
      await _highlightOverlayManager!.setRenderTarget(this, renderTarget!);
      _logger.fine("Highlight overlay enabled (render target mode)");
    } else {
      await _highlightOverlayManager!.setSwapChain(swapChains.first);
      _logger.fine("Highlight overlay enabled (swapchain mode)");
    }
  }

  //
  Future _disableHighlightOverlay() async {
    if (_highlightOverlayManager == null) {
      return;
    }

    final rm = _app.renderManager;

    await rm.detach(_highlightOverlayManager!.silhouetteView);
    await rm.detach(_highlightOverlayManager!.overlayView);

    // Set to null BEFORE calling destroy so a concurrent
    // setPresentationRenderTarget cannot route to the already-destroyed
    // EdgeDetectionView
    final manager = _highlightOverlayManager;
    _highlightOverlayManager = null;
    await manager!.destroy();

    _logger.info("Highlight overlay disabled");
  }

  @override
  Future setHighlightOverlayEnabled(bool enabled) async {
    if (enabled) {
      await _enableHighlightOverlay();
    } else {
      await _disableHighlightOverlay();
    }
  }

  // Highlights an entity with a screen-space outline.
  //
  // The overlay system must be enabled first via [enableHighlightOverlay].
  //
  // The outline width is specified in pixels and remains constant regardless
  // of camera distance (screen-space expansion).
  //
  // Uses a two-pass post-process rendering approach:
  // 1. Silhouette pass: Render highlighted entities to a texture as white
  //    silhouettes
  // 2. Edge detection pass: Fullscreen shader samples silhouette, draws
  //    outline where edges are detected
  //
  @override
  Future setStencilHighlight(
    ThermionAsset asset, {
    double r = 1.0,
    double g = 0.0,
    double b = 0.0,
    int? entity,
    double scale = 1.05,
    double outlineWidth = 3.0,
    int primitiveIndex = 0,
    ThermionAsset? geometrySource,
  }) async {
    // primitiveIndex parameter is deprecated and ignored
    // The offset is now computed automatically from the entity
    //
    // Without an explicit [entity] every renderable node of [asset] is
    // highlighted. The asset's root node is usually not renderable (and for an
    // instance never is), so highlighting only `asset.entity` would be a
    // silent no-op.
    final targets = entity != null ? <int>[entity] : <int>[asset.entity, ...await asset.getChildEntities()];

    if (_highlightOverlayManager == null) {
      await setHighlightOverlayEnabled(true);
    }

    for (final target in targets) {
      await _addEntityHighlight(target, warnIfMissing: entity != null, outlineWidth: outlineWidth, r: r, g: g, b: b);
    }
  }

  Future<void> _addEntityHighlight(
    int entity, {
    required bool warnIfMissing,
    required double outlineWidth,
    required double r,
    required double g,
    required double b,
  }) async {
    if (!_app.renderableManager.hasComponent(entity)) {
      if (!warnIfMissing) return;
      _logger.warning("Stencil highlight: entity $entity is not renderable.");
      return;
    }

    await _highlightOverlayManager!.addHighlight(target: entity, outlineWidth: outlineWidth, r: r, g: g, b: b);

    _logger.info("Added stencil highlight for entity $entity");
  }

  ///
  /// Removes the stencil highlight from an asset.
  ///
  @override
  Future removeStencilHighlight(ThermionAsset asset) async {
    if (_highlightOverlayManager == null) {
      return;
    }
    final entities = [asset.entity, ...await asset.getChildEntities()];

    for (final entity in entities) {
      await _highlightOverlayManager!.removeHighlight(entity);
    }
  }

  Future setName(String name) => _serializeNameOperation(() async {
    // View_setNameJobThread captures the C string pointer and reads it on the
    // job thread, so heap-allocate across the await rather than using
    // toNativeUtf8() (which allocates on the Emscripten stack on web).
    final encoded = utf8.encode(name);
    final ptr = allocate<Uint8>(encoded.length + 1);
    try {
      final bytes = ptr.asTypedList(encoded.length + 1);
      bytes.setRange(0, encoded.length, encoded);
      bytes[encoded.length] = 0;
      await withVoidCallback(
        (requestId, cb) => View_setNameJobThread(_app.jobThreadHandle, getNativeHandle(), ptr.cast(), requestId, cb),
      );
    } finally {
      free(ptr);
    }
  });

  Future<String?> getName() => _serializeNameOperation(() {
    return readString((buffer, capacity) {
      return withSizeCallback(
        (callback) => View_getNameJobThread(_app.jobThreadHandle, getNativeHandle(), buffer, capacity, callback),
      );
    });
  });

  @override
  Future setMaterialOverride(MaterialInstance? materialInstance) async {
    _hasMaterialOverride = materialInstance != null;
    await withVoidCallback(
      (requestId, cb) => RenderManager_setMaterialOverrideJobThread(
        _app.jobThreadHandle,
        _app.renderManager.getNativeHandle(),
        getNativeHandle(),
        materialInstance == null ? nullptr : materialInstance.getNativeHandle(),
        requestId,
        cb,
      ),
    );
  }

  Future setTransparentPickingEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) =>
          View_setTransparentPickingEnabledJobThread(_app.jobThreadHandle, getNativeHandle(), enabled, requestId, cb),
    );
  }

  Future<bool> isTransparentPickingEnabled() async {
    return View_isTransparentPickingEnabled(getNativeHandle());
  }

  @override
  Future setDynamicLightingOptions(double zLightNear, double zLightFar) async {
    await withVoidCallback(
      (requestId, cb) => View_setDynamicLightingOptionsJobThread(
        _app.jobThreadHandle,
        getNativeHandle(),
        zLightNear,
        zLightFar,
        requestId,
        cb,
      ),
    );
  }

  @override
  Future setScreenSpaceRefractionEnabled(bool enabled) async {
    await withVoidCallback(
      (requestId, cb) => View_setScreenSpaceRefractionEnabledJobThread(
        _app.jobThreadHandle,
        getNativeHandle(),
        enabled,
        requestId,
        cb,
      ),
    );
  }

  @override
  Future<bool> isScreenSpaceRefractionEnabled() async {
    return withBoolCallback(
      (requestId, cb) =>
          View_isScreenSpaceRefractionEnabledJobThread(_app.jobThreadHandle, getNativeHandle(), requestId, cb),
    );
  }

  @override
  Future setDynamicResolutionOptions(DynamicResolutionOptions options) async {
    // Heap-allocate instead of StructAllocator.create: on web that is an
    // unbalanced stackAlloc, leaking stack space on every call. The job
    // thread entry point takes the struct by value, so the buffer can be
    // released once the queued call has completed.
    final cOptionsPtr = allocate<TDynamicResolutionOptions>(sizeOf<TDynamicResolutionOptions>());
    try {
      // Indexed access resolves to Pointer's [] natively and to the generated
      // extension's [] on web, where Pointer has no `ref`.
      final cOptions = cOptionsPtr[0];
      cOptions.minScaleX = options.minScaleX;
      cOptions.minScaleY = options.minScaleY;
      cOptions.maxScaleX = options.maxScaleX;
      cOptions.maxScaleY = options.maxScaleY;
      cOptions.sharpness = options.sharpness;
      cOptions.enabled = options.enabled;
      cOptions.homogeneousScaling = options.homogeneousScaling;
      cOptions.quality = options.quality.index;
      await withVoidCallback(
        (requestId, cb) =>
            View_setDynamicResolutionOptionsJobThread(_app.jobThreadHandle, getNativeHandle(), cOptions, requestId, cb),
      );
    } finally {
      free(cOptionsPtr);
    }
  }

  @override
  Future<DynamicResolutionOptions> getDynamicResolutionOptions() async {
    // The struct is filled in on the job thread before the completion callback
    // is dispatched, so it is complete once withSizeCallback returns.
    final out = allocate<TDynamicResolutionOptions>(sizeOf<TDynamicResolutionOptions>());
    try {
      await withSizeCallback(
        (callback) => View_getDynamicResolutionOptionsJobThread(_app.jobThreadHandle, getNativeHandle(), out, callback),
      );
      // Indexed access resolves to Pointer's [] natively and to the generated
      // extension's [] on web, where Pointer has no `ref`.
      final tOptions = out[0];
      return DynamicResolutionOptions(
        minScaleX: tOptions.minScaleX,
        minScaleY: tOptions.minScaleY,
        maxScaleX: tOptions.maxScaleX,
        maxScaleY: tOptions.maxScaleY,
        sharpness: tOptions.sharpness,
        enabled: tOptions.enabled,
        homogeneousScaling: tOptions.homogeneousScaling,
        quality: QualityLevel.values[tOptions.quality],
      );
    } finally {
      free(out);
    }
  }

  static Future<View> create(FFIFilamentApp app) async {
    final ptr = await withPointerCallback<TView>(
      (cb) => Engine_createViewJobThread(app.jobThreadHandle, app.engine, cb),
    );
    return FFIView(ptr, app);
  }
}
