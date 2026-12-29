import 'dart:async';
import 'dart:convert' show json, utf8;
import 'dart:isolate' show Isolate;
import 'dart:math' as math;

import 'package:thermion_dart/src/frame_profile.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_render_manager.dart';

import '../../../bindings/bindings.dart' as bindings;

import 'package:thermion_dart/src/filament/src/implementation/ffi_animation_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_camera.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_debug_registry.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_index_buffer.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_light_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_renderable_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_surface_orientation.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_transform_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_skybox.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_textured_quad.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_vertex_buffer.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_asset.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_indirect_light.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_ktx1_bundle.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_material.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_render_target.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_scene.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_swapchain.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_view.dart';
import 'package:thermion_dart/src/filament/src/interface/surface_orientation.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:logging/logging.dart';
import 'ffi_frame_info_history.dart' as frame_info_history;
import 'ffi_gltf_mesh_data.dart';
import 'resource_loader.dart';

int _geometryCapabilitiesToNative(Set<SceneAssetGeometryCapability> capabilities) {
  var bits = TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_NONE;
  for (final capability in capabilities) {
    bits |= switch (capability) {
      SceneAssetGeometryCapability.barycentrics =>
        TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_BARYCENTRICS,
      SceneAssetGeometryCapability.writableVertices =>
        TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_WRITABLE_VERTICES,
      SceneAssetGeometryCapability.accessibleGeometryBuffers =>
        TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_ACCESSIBLE_GEOMETRY_BUFFERS,
      SceneAssetGeometryCapability.preservedTopology =>
        TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_PRESERVED_TOPOLOGY,
      SceneAssetGeometryCapability.uniqueTriangleCorners =>
        TSceneAssetGeometryCapability.SCENE_ASSET_GEOMETRY_CAPABILITY_UNIQUE_TRIANGLE_CORNERS,
    };
  }
  return bits;
}

void _validateRequiredGeometryCapabilities(Set<SceneAssetGeometryCapability> capabilities) {
  final requiresUnwelded =
      capabilities.contains(SceneAssetGeometryCapability.barycentrics) ||
      capabilities.contains(SceneAssetGeometryCapability.uniqueTriangleCorners);
  final requiresPreservedTopology =
      capabilities.contains(SceneAssetGeometryCapability.writableVertices) ||
      capabilities.contains(SceneAssetGeometryCapability.preservedTopology);
  if (requiresUnwelded && requiresPreservedTopology) {
    throw ArgumentError.value(
      capabilities,
      'requiredGeometryCapabilities',
      'writableVertices or preservedTopology cannot be combined with '
          'barycentrics or uniqueTriangleCorners',
    );
  }
}

class FFIFilamentConfig extends FilamentConfig {
  FFIFilamentConfig({
    super.loadResource = null,
    super.backend = Backend.DEFAULT,
    super.platform = null,
    super.sharedContext = null,
    super.uberArchivePath = null,
    super.webglContextAttributes = null,
  });
}

class FFIFilamentApp extends FilamentApp<Pointer> {
  final Backend _backend;
  @override
  Backend get backend => _backend;

  final Pointer<TEngine> engine;
  final Pointer<TGltfAssetLoader> gltfAssetLoader;
  Pointer<TRenderer> renderer;

  final Pointer<TJobThread> jobThreadHandle;

  final Pointer<TMaterialProvider> ubershaderMaterialProvider;

  final Pointer<TNameComponentManager> nameComponentManager;

  late final Future<Uint8List> Function(String uri) _loadResource;
  late final FFILightManager lightManager;
  late final FFIRenderableManager renderableManager;
  late final FFITransformManager transformManager;
  late final FFIAnimationManager animationManager;
  late final RenderManager renderManager;

  static final _logger = Logger("FFIFilamentApp");

  /// Feature bitmask reported by the loaded library via
  /// `Thermion_getEnabledFeatures` (c_api/ThermionFeatures.h): bit 0 gltf,
  /// bit 1 ktx, bit 2 image_decoding, bit 3 runtime_materials. Resolved once
  /// per process — the library cannot change underneath a running app.
  static int? _enabledFeatures;

  static int get enabledFeatures => _enabledFeatures ??= _readEnabledFeatures();

  static int _readEnabledFeatures() {
    try {
      return bindings.Thermion_getEnabledFeatures();
    } catch (_) {
      // Legacy engine without the probe (pre-probe web engines). Every such
      // engine was built with all three native opt-outs on; runtime
      // materials keeps its own probe.
      final legacy = 0x7 | (bindings.MaterialCompiler_isSupported() != 0 ? 1 << 3 : 0);
      _logger.warning(
        "Thermion_getEnabledFeatures is not exported by this engine; assuming an "
        "older engine with every feature enabled (runtime materials: ${(legacy >> 3) & 1}).",
      );
      return legacy;
    }
  }

  /// [supports] for callers without an app instance (engine initialization
  /// runs before FilamentApp.instance exists).
  static bool buildSupports(ThermionFeature feature) => (enabledFeatures & (1 << feature.index)) != 0;

  @override
  bool supports(ThermionFeature feature) => buildSupports(feature);

  /// Throws [UnsupportedError] naming the `features.*` key when [feature] is
  /// disabled in this build.
  void checkSupported(ThermionFeature feature, String api) {
    if (!supports(feature)) {
      throw UnsupportedError(
        '$api is not available in this build: $feature is disabled '
        '(features.${_featureKey(feature)}: false in hooks.user_defines.thermion_dart). '
        'Check FilamentApp.instance!.supports(ThermionFeature.${feature.name}) before calling.',
      );
    }
  }

  static String _featureKey(ThermionFeature feature) => switch (feature) {
    ThermionFeature.gltf => 'gltf',
    ThermionFeature.ktx => 'ktx',
    ThermionFeature.imageDecoding => 'image_decoding',
    ThermionFeature.runtimeMaterials => 'runtime_materials',
  };

  FFIFilamentApp(
    this.engine,
    this.gltfAssetLoader,
    this.renderer,
    Pointer<TTransformManager> transformManagerPtr,
    this.ubershaderMaterialProvider,
    Pointer<TRenderManager> renderManager,
    this.jobThreadHandle,
    this.nameComponentManager,
    Future<Uint8List> Function(String uri)? loadResource,
    Pointer<TLightManager> lightManagerPointer,
    Pointer<TRenderableManager> renderableManagerPointer,
    Pointer<TAnimationManager> animationManagerPointer,
    Pointer<TGltfAnimationManager> gltfAnimationManagerPointer, {
    Backend backend = Backend.DEFAULT,
  }) : _backend = backend {
    this._loadResource = loadResource ?? defaultResourceLoader;
    this.lightManager = FFILightManager(lightManagerPointer, this);
    this.renderableManager = FFIRenderableManager(renderableManagerPointer, this);
    this.transformManager = FFITransformManager(transformManagerPtr, this);
    this.animationManager = FFIAnimationManager(animationManagerPointer, gltfAnimationManagerPointer, this);
    this.renderManager = FFIRenderManager(renderManager, this);

    // A new engine starts uncapped. Scheduler stop/start within this engine
    // preserves later user changes, but a cap from an older hot-restarted
    // engine must not leak into this one.
    bindings.FrameScheduler_setTargetFps(0);
  }

  //
  int getMaxAutomaticInstances() {
    return Engine_getMaxAutomaticInstances(engine);
  }

  void setAutomaticInstancingEnabled(bool enabled) {
    Engine_setAutomaticInstancingEnabled(engine, enabled);
  }

  Future<Uint8List> loadResource(String uri) {
    return _loadResource(uri);
  }

  @override
  DebugRegistry getDebugRegistry() {
    final debugRegistryPtr = Engine_getDebugRegistry(engine);
    return FFIDebugRegistry(debugRegistryPtr);
  }

  static Future<FFIFilamentApp> create({
    FilamentConfig? config,
    String? canvasSelector,
    bool destroyExisting = true,
  }) async {
    config ??= FFIFilamentConfig();

    // Multi-engine web (engine per viewer) creates additional engines while
    // an existing one is still rendering. destroyExisting: false leaves the
    // current app untouched — the caller owns it (the web plugin's per-viewer
    // bundle) and must NOT have it torn down underneath its render loop.
    if (destroyExisting && FilamentApp.instance != null) {
      await FilamentApp.instance!.destroy();
    }

    // Web multi-viewer: each engine gets its own JobThread, which
    // transfers its own canvas element to the worker. The selector is the
    // CSS id of that viewer's canvas; native passes null and gets the
    // default thread.
    late final Pointer<TJobThread> jobThreadHandle;
    if (canvasSelector != null) {
      final selectorPtr = canvasSelector.toNativeUtf8().cast<Char>();
      jobThreadHandle = JobThread_createForCanvas(selectorPtr);
      free(selectorPtr);
    } else {
      jobThreadHandle = JobThread_create();
    }

    if (jobThreadHandle == nullptr) {
      throw Exception("Failed to create render thread");
    }

    if (FILAMENT_WASM && config.webglContextAttributes != null) {
      final attrs = config.webglContextAttributes!;
      Thermion_setGLContextAttributes(
        jobThreadHandle,
        attrs.alpha,
        attrs.depth,
        attrs.stencil,
        attrs.antialias,
        attrs.preserveDrawingBuffer,
        attrs.powerPreference.index,
      );
    }

    final engine = await withPointerCallback<TEngine>(
      (cb) => Engine_createJobThread(
        jobThreadHandle,
        config!.backend.value,
        config.platform ?? nullptr,
        config.sharedContext ?? nullptr,
        config.stereoscopicEyeCount,
        config.disableHandleUseAfterFreeCheck,
        cb,
      ),
    ).timeout(Duration(seconds: 30));
    // 30 second timeout is just for CI purposes,
    // in a live Dart app this should return immediately.

    if (engine == nullptr) {
      throw Exception("Failed to create engine");
    }

    final featureLevel = Engine_getSupportedFeatureLevel(engine);
    _logger.info("Created engine with feature level ${featureLevel}");

    final nameComponentManager = NameComponentManager_create();

    // The gltfio loader is also the carrier for the material provider
    // handle. In a `features.gltf: false` build GltfAssetLoader_create's
    // stub returns null, so both handles are null: glTF loading throws
    // UnsupportedError via checkSupported, and createUnlitMaterialInstance
    // builds its precompiled fallback in Dart through
    // Material_createBuiltIn instead of the provider.
    var gltfAssetLoader = await withPointerCallback<TGltfAssetLoader>(
      (cb) => GltfAssetLoader_createJobThread(jobThreadHandle, engine, nullptr, nameComponentManager, cb),
    );
    var ubershaderMaterialProvider = GltfAssetLoader_getMaterialProvider(gltfAssetLoader);
    if (!buildSupports(ThermionFeature.gltf)) {
      _logger.warning(
        "This build has glTF support disabled (features.gltf: false): glTF loading, "
        "glTF animation and ubershader materials are unavailable; createUnlitMaterialInstance "
        "uses the precompiled unlit fallback material.",
      );
    }

    final renderer = await withPointerCallback<TRenderer>(
      (cb) => Engine_createRendererJobThread(jobThreadHandle, engine, cb),
    );

    final transformManager = Engine_getTransformManager(engine);
    final lightManager = Engine_getLightManager(engine);
    final renderableManager = Engine_getRenderableManager(engine);

    final renderManager = RenderManager_create(engine, renderer);

    // On web, rendering is driven by the JobThread's rAF mainLoop via
    // RenderManager::tick(). Wire the two together; no-op on native.
    RenderManager_attachToJobThread(jobThreadHandle, renderManager);

    final animationManager = await withPointerCallback<TAnimationManager>(
      (cb) => AnimationManager_createJobThread(jobThreadHandle, engine, cb),
    );

    // Dedicated glTF clip playback handle, created with the core
    // TAnimationManager and added to its frame tick (addTickable). Runs on
    // the owning thread like the core manager's creation, so the tickable
    // list is never mutated concurrently with a frame tick.
    final gltfAnimationManager = await withPointerCallback<TGltfAnimationManager>(
      (cb) => GltfAnimationManager_createJobThread(jobThreadHandle, animationManager, cb),
    );

    await withVoidCallback(
      (requestId, cb) =>
          RenderManager_addAnimationManagerJobThread(jobThreadHandle, renderManager, animationManager, requestId, cb),
    );

    final app = FFIFilamentApp(
      engine,
      gltfAssetLoader,
      renderer,
      transformManager,
      ubershaderMaterialProvider,
      renderManager,
      jobThreadHandle,
      nameComponentManager,
      config.loadResource,
      lightManager,
      renderableManager,
      animationManager,
      gltfAnimationManager,
      backend: config.backend,
    );
    FilamentApp.instance = app;

    _logger.info("Initialization complete");
    return app;
  }

  @override
  Future<SwapChain> createHeadlessSwapChain(
    int width,
    int height, {
    bool hasStencilBuffer = false,
    bool isMacOS = false,
  }) async {
    var flags = TSWAP_CHAIN_CONFIG_TRANSPARENT | TSWAP_CHAIN_CONFIG_READABLE;

    if (hasStencilBuffer) {
      flags |= TSWAP_CHAIN_CONFIG_HAS_STENCIL_BUFFER;
    }

    if (isMacOS) {
      flags |= TSWAP_CHAIN_CONFIG_APPLE_CVPIXELBUFFER;
    }

    final swapChain = await withPointerCallback<TSwapChain>(
      (cb) => Engine_createHeadlessSwapChainJobThread(jobThreadHandle, this.engine, width, height, flags, cb),
    );
    final sc = FFISwapChain(swapChain, this);
    _swapChains.add(sc);
    return sc;
  }

  //
  @override
  Future<SwapChain> createSwapChain(Pointer window, {bool hasStencilBuffer = false}) async {
    var flags = TSWAP_CHAIN_CONFIG_TRANSPARENT | TSWAP_CHAIN_CONFIG_READABLE;
    if (hasStencilBuffer) {
      flags |= TSWAP_CHAIN_CONFIG_HAS_STENCIL_BUFFER;
    }

    final swapChain = await withPointerCallback<TSwapChain>(
      (cb) => Engine_createSwapChainJobThread(
        jobThreadHandle,
        this.engine,
        Pointer<Void>.fromAddress(window.address),
        flags,
        cb,
      ),
    );
    if (swapChain == nullptr) {
      throw Exception("Failed to create swapchain");
    }
    _logger.info("Created swapchain from window");
    return adoptSwapChain(swapChain.address);
  }

  /// Takes ownership of the swapchain at raw address [swapChainAddress]
  /// (`Pointer.address`), created outside this class as a job on
  /// [jobThreadHandle] — the web-only offscreen entry point in
  /// `package:thermion_dart/thermion_dart_web.dart` — registering it for
  /// teardown like [createSwapChain].
  SwapChain adoptSwapChain(int swapChainAddress) {
    final sc = FFISwapChain(Pointer<TSwapChain>.fromAddress(swapChainAddress), this);
    _swapChains.add(sc);
    return sc;
  }

  //
  Future<View> createView({bool createScene = false}) async {
    final view = await FFIView.create(this);
    await view.setName("unnamed_view");
    await view.setFrustumCullingEnabled(true);
    await view.setBloomOptions(const BloomOptions(enabled: false, strength: 0.0));
    await view.setBlendMode(BlendMode.transparent);
    await view.setShadowsEnabled(false);
    await view.setStencilBufferEnabled(false);
    await view.setAntiAliasing(false, false, false);
    await view.setDithering(false);
    await view.setRenderQuality(QualityLevel.MEDIUM);

    if (createScene) {
      final scene = await this.createScene();
      await view.setScene(scene);
    }
    return view;
  }

  //
  Future<Scene> createScene() async {
    return FFIScene(Engine_createScene(engine), this);
  }

  //
  Future<Camera> createCamera({ThermionEntity? targetEntity}) async {
    targetEntity ??= await createEntity(createTransformComponent: false);
    return FFICamera(
      await withPointerCallback<TCamera>(
        (cb) => Engine_createCameraJobThread(jobThreadHandle, engine, targetEntity!, cb),
      ),
      this,
    );
  }

  /// Serial chain that prevents multiple `destroySwapChain` calls
  /// from running concurrently. Each call awaits `_destroyChain`,
  /// runs detach + flush + destroy + bookkeeping, then completes the
  /// chain so the next destroy can start.
  ///
  /// Why: in multi-viewer apps, mass dispose (e.g. toggling stress-
  /// test viewer count from 8 → 1) triggers eight concurrent
  /// destroySwapChain calls. Each call's flush() drains the backend
  /// at the moment it runs — but if other concurrent destroys are
  /// queueing new commands on the backend at the same time, no
  /// individual flush guarantees the backend is empty afterwards.
  /// Filament's internal Renderer mSwapChain state can end up
  /// pointing at a SwapChain that another destroy is in the middle
  /// of freeing, tripping the `endFrame:490` precondition.
  ///
  /// Serialising destroys gives flush() a stable target: nothing
  /// else is queueing destroy work, so the flush truly drains and
  /// the synchronous engine->destroy can proceed safely.
  static Future<void> _destroyChain = Future.value();

  //
  Future destroySwapChain(SwapChain swapChain) async {
    final completer = Completer<void>();
    final prev = _destroyChain;
    _destroyChain = completer.future;
    await prev;
    try {
      _logger.info("Destroying swapchain");
      await renderManager.detachAll(swapChain);

      // Drain Filament's backend command queue before releasing the
      // SwapChain. `RenderManager::removeSwapChain` (called inside
      // detachAll) takes Thermion's render-manager mutex and finishes
      // synchronously, so no future RenderManager::render iteration
      // will touch this swap chain. But Filament has its own internal
      // command stream that processes BEGIN_FRAME / render / END_FRAME
      // on its backend thread, independently of Thermion's render
      // thread. If a frame's endFrame is still queued on that backend
      // when `engine->destroy(swapChain)` runs synchronously on our
      // thread, the SwapChain memory is freed before endFrame
      // executes — and Filament aborts at Renderer.cpp:490 with
      // "SwapChain must remain valid until endFrame is called."
      //
      // `flushAndWait()` blocks until the backend has processed every
      // command submitted up to this point. Combined with the destroy
      // serialisation above, this guarantees a quiet backend at the
      // moment we synchronously call engine->destroy.
      await flush();

      await withVoidCallback((requestId, callback) {
        Engine_destroySwapChainJobThread(jobThreadHandle, engine, swapChain.getNativeHandle(), requestId, callback);
      });

      _swapChains.remove(swapChain);
      _logger.info("Destroyed swapchain");
    } finally {
      completer.complete();
    }
  }

  // Destroys the specified entity. You must ensure that the entity has already
  // been detached (e.g. if renderable, it has been removed from any scenes,
  // that any camera or animation component has already been removed, etc).
  Future destroyEntity(ThermionEntity entity) async {
    if (renderableManager.hasComponent(entity)) {
      await withVoidCallback(
        (requestId, cb) => RenderableManager_destroyEntityJobThread(
          jobThreadHandle,
          renderableManager.getNativeHandle(),
          entity,
          requestId,
          cb,
        ),
      );
    }
    if (transformManager.hasComponent(entity)) {
      await transformManager.removeComponent(entity);
    }
    await withVoidCallback(
      (requestId, cb) =>
          EntityManager_destroyEntityJobThread(jobThreadHandle, Engine_getEntityManager(engine), entity, requestId, cb),
    );
  }

  bool _destroyStarted = false;

  @override
  Future destroy() async {
    _destroyStarted = true;
    for (final callback in _onBeforeDestroy) {
      await callback.call();
    }
    _onBeforeDestroy.clear();
    await drainRequestFrameHooks();

    for (final swapChain in _swapChains.toList()) {
      await renderManager.detachAll(swapChain);
      await destroySwapChain(swapChain);
    }

    FilamentApp.instance = null;
    // Detachment and destruction run together on the owning thread, after
    // earlier commands and before engine resource teardown.
    await renderManager.destroy();

    // The Dart-side unlit fallback Material (slim builds only) is
    // engine-bound: destroy it before the engine itself.
    final unlitFallback = _unlitFallbackMaterial;
    _unlitFallbackMaterial = null;
    if (unlitFallback != null) {
      await unlitFallback.destroy();
    }

    // Filament's contract is: tear down everything created on top of the
    // Engine before destroying the Engine itself. Order matters — the
    // AssetLoader holds Engine-bound Materials (via its internally-created
    // ubershader MaterialProvider), the AnimationManager wraps gltfio
    // animators bound to the Engine, and NameComponentManager is standalone.
    // The glTF clip playback handle must be removed from the core manager's
    // frame tick and freed before the core manager itself is destroyed.
    // Awaited on the owning thread, after earlier queued work.
    await withVoidCallback(
      (requestId, cb) =>
          GltfAnimationManager_destroyJobThread(jobThreadHandle, animationManager.gltfAnimationManager, requestId, cb),
    );
    await withVoidCallback(
      (requestId, cb) =>
          AnimationManager_destroyJobThread(jobThreadHandle, (animationManager).animationManager, requestId, cb),
    );
    if (gltfAssetLoader != nullptr) {
      await withVoidCallback(
        (requestId, cb) => GltfAssetLoader_destroyJobThread(jobThreadHandle, gltfAssetLoader, requestId, cb),
      );
    }
    NameComponentManager_destroy(nameComponentManager);

    await withVoidCallback(
      (requestId, cb) => Engine_destroyRendererJobThread(jobThreadHandle, engine, renderer, requestId, cb),
    );
    await withVoidCallback((requestId, cb) async {
      Engine_destroyJobThread(jobThreadHandle, engine, requestId, cb);
    });

    JobThread_destroy(jobThreadHandle);
    for (final callback in _onDestroy) {
      await callback.call();
    }

    _onDestroy.clear();
    _materialParameterSchemaCache.clear();
  }

  bool _validateMaterialParameters = false;

  @override
  bool get validateMaterialParameters => _validateMaterialParameters;

  @override
  set validateMaterialParameters(bool enabled) {
    _validateMaterialParameters = enabled;
  }

  final _materialParameterSchemaCache = <int, MaterialParameterSchema>{};

  MaterialParameterSchema? getCachedMaterialParameterSchema(Pointer<TMaterial> materialPtr) {
    return _materialParameterSchemaCache[materialPtr.address];
  }

  MaterialParameterSchema getMaterialParameterSchema(Pointer<TMaterial> materialPtr) {
    final existing = getCachedMaterialParameterSchema(materialPtr);
    if (existing != null) {
      return existing;
    }
    final namePtr = Material_getName(materialPtr);
    final materialName = namePtr == nullptr ? '<unnamed>' : namePtr.cast<Utf8>().toDartString();
    final count = Material_getParameterCount(materialPtr);
    final parameters = <MaterialParameterInfo>[];
    if (count > 0) {
      final out = allocate<TMaterialParameterInfo>(sizeOf<TMaterialParameterInfo>() * count);
      if (out == nullptr) {
        throw StateError('Failed to allocate parameter schema buffer');
      }
      try {
        final written = Material_getParameters(materialPtr, out, count);
        for (var i = 0; i < written; i++) {
          final entry = out[i];
          final paramNamePtr = entry.name;
          final paramName = paramNamePtr == nullptr ? '' : paramNamePtr.cast<Utf8>().toDartString();
          final isSampler = entry.isSampler;
          final isSubpass = entry.isSubpass;
          final rawType = entry.type;
          final rawPrecision = entry.precision;
          parameters.add(
            MaterialParameterInfo(
              name: paramName,
              isSampler: isSampler,
              isSubpass: isSubpass,
              type: (!isSampler && !isSubpass && rawType >= 0 && rawType < MaterialParameterType.values.length)
                  ? MaterialParameterType.values[rawType]
                  : null,
              samplerType: (isSampler && rawType >= 0 && rawType < TextureSamplerType.values.length)
                  ? TextureSamplerType.values[rawType]
                  : null,
              count: entry.count,
              precision: (rawPrecision >= 0 && rawPrecision < MaterialParameterPrecision.values.length)
                  ? MaterialParameterPrecision.values[rawPrecision]
                  : MaterialParameterPrecision.defaultPrecision,
            ),
          );
        }
      } finally {
        free(out);
      }
    }
    final schema = MaterialParameterSchema(
      name: materialName,
      parameters: List<MaterialParameterInfo>.unmodifiable(parameters),
    );
    _materialParameterSchemaCache[materialPtr.address] = schema;
    return schema;
  }

  void evictMaterialParameterSchema(Pointer<TMaterial> materialPtr) {
    _materialParameterSchemaCache.remove(materialPtr.address);
  }

  // If [asset] is actually an instance (i.e. was created via createInstance),
  // its resources may not actually be destroyed until the parent asset is
  // destroyed. It may be marked as unused, and recycled the next time
  // createInstance is called.
  Future<void> destroyAsset(covariant FFIAsset asset) {
    return asset.destroy();
  }

  //
  Future<RenderTarget> createRenderTarget(
    int width,
    int height, {
    Texture? color,
    Texture? depth,
    bool createDepth = true,
  }) async {
    _logger.finest("Creating ${width}x${height} render target");
    final ownsColor = color == null;
    final ownsDepth = depth == null && createDepth;
    try {
      if (ownsColor) {
        _logger.finest("No color texture provided");
        color = await createTexture(
          width,
          height,
          flags: {
            TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
            TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
            TextureUsage.TEXTURE_USAGE_BLIT_SRC,
          },
          textureFormat: TextureFormat.RGBA8,
        );
        _logger.finest("Created ${width}x${height} color texture (TextureFormat.RGBA8)");
      }
      if (ownsDepth) {
        _logger.finest("No depth texture provided");
        depth = await createTexture(
          width,
          height,
          flags: {
            TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
            TextureUsage.TEXTURE_USAGE_DEPTH_ATTACHMENT,
            TextureUsage.TEXTURE_USAGE_BLIT_SRC,
          },
          textureFormat: TextureFormat.DEPTH32F,
        );
        _logger.finest("Created ${width}x${height} depth texture (TextureFormat.DEPTH32F)");
      }

      final colorTexture = color as FFITexture;
      final depthTexture = depth as FFITexture?;
      final renderTarget = await withPointerCallback<TRenderTarget>((cb) {
        RenderTarget_createJobThread(
          jobThreadHandle,
          engine,
          colorTexture.getNativeHandle(),
          depthTexture?.getNativeHandle() ?? nullptr,
          cb,
        );
      });
      if (renderTarget == nullptr) {
        throw Exception("Failed to create RenderTarget");
      }

      return FFIRenderTarget(
        renderTarget,
        this,
        colorTexture: colorTexture,
        depthTexture: depthTexture,
        ownsColor: ownsColor,
        ownsDepth: ownsDepth,
        hasDepth: depthTexture != null,
      );
    } catch (_) {
      try {
        try {
          if (ownsColor) await color?.destroy();
        } finally {
          if (ownsDepth) await depth?.destroy();
        }
      } catch (error, stackTrace) {
        _logger.warning("Failed to release render target attachments after creation failed", error, stackTrace);
      }
      rethrow;
    }
  }

  //
  Future<Texture> createTexture(
    int width,
    int height, {
    int depth = 1,
    int levels = 1,
    Set<TextureUsage> flags = const {TextureUsage.TEXTURE_USAGE_SAMPLEABLE, TextureUsage.TEXTURE_USAGE_UPLOADABLE},
    TextureSamplerType textureSamplerType = TextureSamplerType.SAMPLER_2D,
    TextureFormat textureFormat = TextureFormat.RGBA16F,
    int? importedTextureHandle,
  }) async {
    var bitmask = flags.fold(0, (a, b) => a | b.value);

    final texturePtr = await withPointerCallback<TTexture>((cb) {
      Texture_buildJobThread(
        jobThreadHandle,
        engine,
        width,
        height,
        depth,
        levels,
        bitmask,
        importedTextureHandle ?? 0,
        textureSamplerType.index,
        textureFormat.index,
        cb,
      );
    });
    if (texturePtr == nullptr) {
      throw Exception("Failed to create texture");
    }
    return FFITexture(engine, texturePtr, this);
  }

  Future<void> setExternalImage(Texture texture, int externalImagePtr) async {
    final ffiTexture = texture as FFITexture;
    await withVoidCallback((requestId, cb) {
      Texture_setExternalImageJobThread(
        jobThreadHandle,
        engine,
        ffiTexture.pointer,
        Pointer<Void>.fromAddress(externalImagePtr),
        requestId,
        cb,
      );
    });
  }

  //
  Future<TextureSampler> createTextureSampler({
    TextureMinFilter minFilter = TextureMinFilter.LINEAR,
    TextureMagFilter magFilter = TextureMagFilter.LINEAR,
    TextureWrapMode wrapS = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapT = TextureWrapMode.CLAMP_TO_EDGE,
    TextureWrapMode wrapR = TextureWrapMode.CLAMP_TO_EDGE,
    double anisotropy = 0.0,
    TextureCompareMode compareMode = TextureCompareMode.NONE,
    TextureCompareFunc compareFunc = TextureCompareFunc.LESS_EQUAL,
  }) async {
    final samplerPtr = TextureSampler_create();
    TextureSampler_setMinFilter(samplerPtr, minFilter.index);
    TextureSampler_setMagFilter(samplerPtr, magFilter.index);
    TextureSampler_setWrapModeS(samplerPtr, wrapS.index);
    TextureSampler_setWrapModeT(samplerPtr, wrapT.index);
    TextureSampler_setWrapModeR(samplerPtr, wrapR.index);
    if (anisotropy > 0) {
      TextureSampler_setAnisotropy(samplerPtr, anisotropy);
    }

    TextureSampler_setCompareMode(samplerPtr, compareMode.index, compareFunc.index);

    return FFITextureSampler(samplerPtr, jobThreadHandle);
  }

  // Decodes the image data into a native LinearImage (floating point).
  // If [requireAlpha] is true, the decoded image will always contain an
  // alpha channel (even if the original image did not contain one).
  //
  Future<LinearImage> decodeImage(Uint8List data, {String name = "image", bool requireAlpha = false}) async {
    checkSupported(ThermionFeature.imageDecoding, 'decodeImage');
    if (_destroyStarted) throw StateError('Cannot decode an image after FilamentApp.destroy() has started');
    final Pointer<TLinearImage> ptr;
    if (FILAMENT_WASM) {
      // The worker borrows both pointers until its callback. A stack-allocated
      // UTF-8 name could be overwritten by the next animation frame.
      ptr = await [data, utf8.encode('$name\u0000')].pass((buffers) {
        return withPointerCallback<TLinearImage>((cb) {
          Image_decodeJobThread(
            jobThreadHandle,
            buffers[0].address,
            data.length,
            buffers[1].address.cast<Char>(),
            requireAlpha,
            cb,
          );
        });
      });
    } else {
      // Copy once before yielding. The decoder runs independently of the UI
      // and render threads, and a non-leaf FFI call needs stable native bytes.
      final bytes = allocate<Uint8>(data.isEmpty ? 1 : data.length);
      try {
        bytes.asTypedList(data.length).setAll(0, data);
        final address = await _decodeNative(bytes.address, data.length, name, requireAlpha);
        ptr = Pointer<TLinearImage>.fromAddress(address);
      } finally {
        free(bytes);
      }
    }
    if (_destroyStarted) {
      // The job thread may already be gone. The decoded pixels are owned by
      // the image alone, so we can release them directly without the engine.
      if (ptr != nullptr) Image_destroy(ptr);
      throw StateError('FilamentApp.destroy() started while decoding an image');
    }
    if (ptr == nullptr) {
      throw Exception("Failed to decode image");
    }
    return FFILinearImage(ptr, jobThreadHandle);
  }

  // Only send values across the isolate boundary, never the app or FFI pointers.
  static Future<int> _decodeNative(int bytesAddress, int length, String name, bool requireAlpha) {
    return Isolate.run(() {
      final namePtr = name.toNativeUtf8().cast<Char>();
      try {
        return Image_decode(Pointer<Uint8>.fromAddress(bytesAddress), length, namePtr, requireAlpha).address;
      } finally {
        free(namePtr);
      }
    });
  }

  //
  // Creates an (empty) imge with the given dimensions.
  //
  Future<LinearImage> createImage(int width, int height, int channels) async {
    final ptr = Image_createEmpty(width, height, channels);
    return FFILinearImage(ptr, jobThreadHandle);
  }

  @override
  Future<Material> createGizmoMaterial() async {
    _gizmoMaterial ??= await createBuiltInMaterial(BuiltInMaterial.gizmo);
    return _gizmoMaterial!;
  }

  FFIMaterial? _gizmoMaterial;

  FFIMaterial? _boneOverlayMaterial;

  @override
  Future<Material> createBoneOverlayMaterial() async {
    _boneOverlayMaterial ??= await createBuiltInMaterial(BuiltInMaterial.boneOverlay);
    return _boneOverlayMaterial!;
  }

  @override
  Future<FFIMaterial> createBuiltInMaterial(BuiltInMaterial material) async {
    // unlit_fallback is not a materials.* key: the hook links it only into
    // features.gltf: false builds, to back createUnlitMaterialInstance
    // (which owns the cached material and builds it through
    // _createBuiltInMaterial). Reject direct requests in every build,
    // pointing at that API instead of a materials.unlit_fallback setting
    // that does not exist (and would be rejected by the hook).
    if (material == BuiltInMaterial.unlitFallback) {
      throw StateError(
        'BuiltInMaterial.unlitFallback is an internal fallback, not a materials.* option. '
        'Use createUnlitMaterialInstance() instead.',
      );
    }
    return _createBuiltInMaterial(material);
  }

  Future<FFIMaterial> _createBuiltInMaterial(BuiltInMaterial material) async {
    final unavailable = StateError(
      'BuiltInMaterial.${material.name} requires materials.${material.key}: true in this build.',
    );
    if (FILAMENT_WASM) {
      final bytes = bindings.readEmbeddedMaterial(material.wasmSectionName);
      if (bytes == null) throw unavailable;
      return _createMaterial(bytes, builtIn: material);
    }
    late final bool included;
    final ptr = await withPointerCallback<TMaterial>((cb) {
      included = Material_createBuiltInJobThread(jobThreadHandle, engine, material.nativeId, cb);
    });
    if (!included) {
      throw unavailable;
    }
    if (ptr == nullptr) {
      throw StateError('Filament could not build the ${material.key} material.');
    }
    return FFIMaterial(ptr, this, builtIn: material);
  }

  @override
  int get materialVersion => Material_getSupportedVersion();

  @override
  Future<Material> createMaterial(Uint8List data) => _createMaterial(data);

  @override
  MaterialBuilder createMaterialBuilder() => FFIMaterialBuilder(this);

  Future<FFIMaterial> _createMaterial(Uint8List data, {BuiltInMaterial? builtIn}) async {
    if (data.isEmpty) {
      throw const FormatException('Material package is empty.');
    }
    // Web uses one scoped heap copy, avoiding stack allocation for package
    // bytes. Native borrows the Dart storage. The render-thread entry point
    // snapshots synchronously; keep the scope until its completion callback.
    return data.pass((buffer) async {
      final actualVersion = Material_getPackageVersion(buffer.address, buffer.length).toInt();
      if (actualVersion < 0) {
        throw const FormatException('Invalid material package chunk layout or version metadata.');
      }
      final expectedVersion = materialVersion;
      if (actualVersion != expectedVersion) {
        throw FormatException(
          'Material format version $actualVersion is incompatible with expected '
          'version $expectedVersion. Recompile using matc from the same Filament release as this application.',
        );
      }
      final ptr = await withPointerCallback<TMaterial>((cb) {
        Engine_buildMaterialJobThread(jobThreadHandle, engine, buffer.address, buffer.length, cb);
      });
      if (ptr == nullptr) {
        throw StateError('Filament could not create the material.');
      }
      return FFIMaterial(ptr, this, builtIn: builtIn);
    });
  }

  @override
  bool get runtimeMaterialsSupported => bindings.MaterialCompiler_isSupported() != 0;

  @override
  Future<Material> compileMaterialSource(
    String name,
    String source, {
    MaterialShading shading = MaterialShading.lit,
  }) async {
    _checkRuntimeMaterialsSupported();
    if (source.isEmpty) {
      throw ArgumentError.value(source, 'source', 'Material source must not be empty.');
    }
    final nativeShading = switch (shading) {
      MaterialShading.unlit => bindings.TShading.SHADING_UNLIT,
      MaterialShading.lit => bindings.TShading.SHADING_LIT,
      MaterialShading.subsurface => bindings.TShading.SHADING_SUBSURFACE,
      MaterialShading.cloth => bindings.TShading.SHADING_CLOTH,
      MaterialShading.specularGlossiness => bindings.TShading.SHADING_SPECULAR_GLOSSINESS,
    };
    // Web UTF-8 conversion uses the Wasm stack; free() cannot reclaim it.
    final stack = FILAMENT_WASM ? stackSave() : null;
    var namePtr = nullptr.cast<Char>();
    var sourcePtr = nullptr.cast<Char>();
    final Pointer<TMaterialCompilerPackage> package;
    try {
      namePtr = name.toNativeUtf8().cast<Char>();
      sourcePtr = source.toNativeUtf8().cast<Char>();
      // The synchronous native entry point dispatches to the engine's job
      // thread and blocks until compilation finishes.
      package = bindings.MaterialCompiler_compileMaterialSourceWithDiagnostics(
        jobThreadHandle,
        engine,
        namePtr,
        sourcePtr,
        nativeShading,
      );
    } finally {
      if (stack != null) {
        stackRestore(stack);
      } else {
        if (namePtr != nullptr) free(namePtr);
        if (sourcePtr != nullptr) free(sourcePtr);
      }
    }
    return _materialFromCompiledPackage(package, name);
  }

  @override
  Future<Material> compileMaterialPackage(String name, String source, {Map<String, String>? includes}) async {
    _checkRuntimeMaterialsSupported();
    if (source.isEmpty) {
      throw ArgumentError.value(source, 'source', 'Material source must not be empty.');
    }
    // Encode before allocating native inputs so encoding failures need no cleanup.
    final includesJson = includes == null || includes.isEmpty ? null : json.encode(includes);
    final stack = FILAMENT_WASM ? stackSave() : null;
    var namePtr = nullptr.cast<Char>();
    var sourcePtr = nullptr.cast<Char>();
    var includesPtr = nullptr.cast<Char>();
    final Pointer<TMaterialCompilerPackage> package;
    try {
      namePtr = name.toNativeUtf8().cast<Char>();
      sourcePtr = source.toNativeUtf8().cast<Char>();
      if (includesJson != null) includesPtr = includesJson.toNativeUtf8().cast<Char>();
      // Includes are a flat name-to-source map; resolution never reads files.
      package = bindings.MaterialCompiler_compileMaterialPackageWithDiagnostics(
        jobThreadHandle,
        engine,
        namePtr,
        sourcePtr,
        includesPtr,
      );
    } finally {
      if (stack != null) {
        stackRestore(stack);
      } else {
        if (namePtr != nullptr) free(namePtr);
        if (sourcePtr != nullptr) free(sourcePtr);
        if (includesPtr != nullptr) free(includesPtr);
      }
    }
    return _materialFromCompiledPackage(package, name);
  }

  void _checkRuntimeMaterialsSupported() {
    if (!runtimeMaterialsSupported) {
      throw UnsupportedError(
        'Runtime material compilation is not available in this build. Rebuild '
        'with the runtime_materials user define (hooks.user_defines.thermion_dart '
        'in your pubspec.yaml; on web this selects the filamat-enabled engine '
        'variant) or precompile a '
        '.filamat package with matc and load it with createMaterial.',
      );
    }
  }

  /// Validates a package returned by MaterialCompiler_compileMaterial*,
  /// copies its bytes out of native/wasm memory, creates a [Material] from
  /// them and destroys the native payload. Throws [StateError] when the
  /// compile failed (null package) or produced no bytes.
  Future<Material> _materialFromCompiledPackage(Pointer<TMaterialCompilerPackage> package, String name) async {
    if (package == nullptr) {
      throw StateError(
        'Runtime material compilation failed for material "$name". Check the '
        'Filament logs for shader compile diagnostics.',
      );
    }
    try {
      final diagnostic = bindings.MaterialCompiler_getPackageError(package);
      if (diagnostic != nullptr) {
        throw StateError(
          'Runtime material compilation failed for material "$name": '
          '${diagnostic.cast<Utf8>().toDartString()}',
        );
      }
      final size = bindings.MaterialCompiler_getPackageSize(package);
      if (size == 0) {
        throw StateError('Runtime material compilation produced an empty package for "$name".');
      }
      // The package bytes are an OUTPUT buffer. On web, no typed-data
      // borrow ffigen_js provides can act as one: `buffer.address` copies
      // the (still-empty) Dart bytes INTO a fresh wasm allocation and never
      // copies back, so passOutput delivered zeros (the FormatException this
      // branch used to throw). Read the compiled bytes straight out of the
      // wasm heap through the payload pointer instead — the same typed-array
      // view mechanism the readPixels/readString paths use — then hand the
      // copy to createMaterial. Native keeps the zero-copy borrow: a Dart
      // Uint8List's `.address` pins its own storage, so the memcpy lands
      // directly in `bytes`.
      final Uint8List bytes;
      if (FILAMENT_WASM) {
        final packagePtr = bindings.MaterialCompiler_getPackagePtr(package);
        if (packagePtr == nullptr) {
          throw StateError('Runtime material compilation returned no package buffer for "$name".');
        }
        bytes = Uint8List.fromList(packagePtr.asTypedList(size));
      } else {
        bytes = Uint8List(size);
        await bytes.passOutput((buffer) {
          final copied = bindings.MaterialCompiler_getPackageBytes(package, buffer.address, size);
          if (copied != size) {
            throw StateError('Material package read truncated: $copied of $size bytes.');
          }
        });
      }
      return await createMaterial(bytes);
    } finally {
      bindings.MaterialCompiler_destroyPackage(package);
    }
  }

  //
  Future<MaterialInstance> createUbershaderMaterialInstance({
    bool doubleSided = false,
    bool unlit = false,
    bool hasVertexColors = false,
    bool hasBaseColorTexture = false,
    bool hasNormalTexture = false,
    bool hasOcclusionTexture = false,
    bool hasEmissiveTexture = false,
    bool useSpecularGlossiness = false,
    AlphaMode alphaMode = AlphaMode.OPAQUE,
    bool enableDiagnostics = false,
    bool hasMetallicRoughnessTexture = false,
    int metallicRoughnessUV = 0,
    bool hasSpecularGlossiness = false,
    int specularGlossinessUV = 0,
    int baseColorUV = 0,
    bool hasClearCoatTexture = false,
    int clearCoatUV = 0,
    bool hasClearCoatRoughnessTexture = false,
    int clearCoatRoughnessUV = 0,
    bool hasClearCoatNormalTexture = false,
    int clearCoatNormalUV = 0,
    bool hasClearCoat = false,
    bool hasTransmission = false,
    bool hasTextureTransforms = false,
    int emissiveUV = 0,
    int aoUV = 0,
    int normalUV = 0,
    bool hasTransmissionTexture = false,
    int transmissionUV = 0,
    bool hasSheenColorTexture = false,
    int sheenColorUV = 0,
    bool hasSheenRoughnessTexture = false,
    int sheenRoughnessUV = 0,
    bool hasVolumeThicknessTexture = false,
    int volumeThicknessUV = 0,
    bool hasSheen = false,
    bool hasIOR = false,
    bool hasVolume = false,
  }) async {
    checkSupported(ThermionFeature.gltf, 'createUbershaderMaterialInstance');
    return _createMaterialInstance(
      doubleSided: doubleSided,
      unlit: unlit,
      hasVertexColors: hasVertexColors,
      hasBaseColorTexture: hasBaseColorTexture,
      hasNormalTexture: hasNormalTexture,
      hasOcclusionTexture: hasOcclusionTexture,
      hasEmissiveTexture: hasEmissiveTexture,
      useSpecularGlossiness: useSpecularGlossiness,
      alphaMode: alphaMode,
      enableDiagnostics: enableDiagnostics,
      hasMetallicRoughnessTexture: hasMetallicRoughnessTexture,
      metallicRoughnessUV: metallicRoughnessUV,
      hasSpecularGlossiness: hasSpecularGlossiness,
      specularGlossinessUV: specularGlossinessUV,
      baseColorUV: baseColorUV,
      hasClearCoatTexture: hasClearCoatTexture,
      clearCoatUV: clearCoatUV,
      hasClearCoatRoughnessTexture: hasClearCoatRoughnessTexture,
      clearCoatRoughnessUV: clearCoatRoughnessUV,
      hasClearCoatNormalTexture: hasClearCoatNormalTexture,
      clearCoatNormalUV: clearCoatNormalUV,
      hasClearCoat: hasClearCoat,
      hasTransmission: hasTransmission,
      hasTextureTransforms: hasTextureTransforms,
      emissiveUV: emissiveUV,
      aoUV: aoUV,
      normalUV: normalUV,
      hasTransmissionTexture: hasTransmissionTexture,
      transmissionUV: transmissionUV,
      hasSheenColorTexture: hasSheenColorTexture,
      sheenColorUV: sheenColorUV,
      hasSheenRoughnessTexture: hasSheenRoughnessTexture,
      sheenRoughnessUV: sheenRoughnessUV,
      hasVolumeThicknessTexture: hasVolumeThicknessTexture,
      volumeThicknessUV: volumeThicknessUV,
      hasSheen: hasSheen,
      hasIOR: hasIOR,
      hasVolume: hasVolume,
    );
  }

  /// Shared FFI call for [createUbershaderMaterialInstance] and
  /// [createUnlitMaterialInstance] on builds with glTF support. In a
  /// `features.gltf: false` build there is no provider at all:
  /// MaterialProvider_createMaterialInstance's stub returns null and
  /// [createUnlitMaterialInstance] takes its Dart-side built-in branch
  /// instead.
  Future<MaterialInstance> _createMaterialInstance({
    bool doubleSided = false,
    bool unlit = false,
    bool hasVertexColors = false,
    bool hasBaseColorTexture = false,
    bool hasNormalTexture = false,
    bool hasOcclusionTexture = false,
    bool hasEmissiveTexture = false,
    bool useSpecularGlossiness = false,
    AlphaMode alphaMode = AlphaMode.OPAQUE,
    bool enableDiagnostics = false,
    bool hasMetallicRoughnessTexture = false,
    int metallicRoughnessUV = 0,
    bool hasSpecularGlossiness = false,
    int specularGlossinessUV = 0,
    int baseColorUV = 0,
    bool hasClearCoatTexture = false,
    int clearCoatUV = 0,
    bool hasClearCoatRoughnessTexture = false,
    int clearCoatRoughnessUV = 0,
    bool hasClearCoatNormalTexture = false,
    int clearCoatNormalUV = 0,
    bool hasClearCoat = false,
    bool hasTransmission = false,
    bool hasTextureTransforms = false,
    int emissiveUV = 0,
    int aoUV = 0,
    int normalUV = 0,
    bool hasTransmissionTexture = false,
    int transmissionUV = 0,
    bool hasSheenColorTexture = false,
    int sheenColorUV = 0,
    bool hasSheenRoughnessTexture = false,
    int sheenRoughnessUV = 0,
    bool hasVolumeThicknessTexture = false,
    int volumeThicknessUV = 0,
    bool hasSheen = false,
    bool hasIOR = false,
    bool hasVolume = false,
  }) async {
    final materialInstance = await withPointerCallback<TMaterialInstance>((cb) {
      MaterialProvider_createMaterialInstanceJobThread(
        jobThreadHandle,
        ubershaderMaterialProvider,
        doubleSided,
        unlit,
        hasVertexColors,
        hasBaseColorTexture,
        hasNormalTexture,
        hasOcclusionTexture,
        hasEmissiveTexture,
        useSpecularGlossiness,
        alphaMode.index,
        enableDiagnostics,
        hasMetallicRoughnessTexture,
        metallicRoughnessUV,
        hasSpecularGlossiness,
        specularGlossinessUV,
        baseColorUV,
        hasClearCoatTexture,
        clearCoatUV,
        hasClearCoatRoughnessTexture,
        clearCoatRoughnessUV,
        hasClearCoatNormalTexture,
        clearCoatNormalUV,
        hasClearCoat,
        hasTransmission,
        hasTextureTransforms,
        emissiveUV,
        aoUV,
        normalUV,
        hasTransmissionTexture,
        transmissionUV,
        hasSheenColorTexture,
        sheenColorUV,
        hasSheenRoughnessTexture,
        sheenRoughnessUV,
        hasVolumeThicknessTexture,
        volumeThicknessUV,
        hasSheen,
        hasIOR,
        hasVolume,
        cb,
      );
    });

    if (FILAMENT_WASM) {
      //stackRestore(stackPtr);
    }
    if (materialInstance == nullptr) {
      throw Exception("Failed to create material instance");
    }

    var instance = FFIMaterialInstance(materialInstance, this);
    return instance;
  }

  /// An unlit, opaque material instance for procedural code: explicit
  /// materials passed to [createGeometry], the bounding-box helpers and
  /// TextureProjection. ([createGeometry] without `materialInstances` does
  /// not come through here; it renders with Filament's engine default
  /// material.)
  ///
  /// With glTF support this is the gltfio ubershader's unlit variant.
  /// Without it (features.gltf: false) there is no provider — this branch
  /// builds the small precompiled package the hook compiled for exactly
  /// this case (hook/materials/unlit_fallback.mat, UNLIT_FALLBACK_ENABLED)
  /// through Material_createBuiltIn(BUILT_IN_UNLIT_FALLBACK). Both
  /// variants have the same semantics: `baseColorFactor` starts at opaque
  /// white (set it on the instance to colour the material) and vertex
  /// colours are ignored (`hasVertexColors: false`). In a slim build only
  /// the explicit ubershader request ([createUbershaderMaterialInstance],
  /// for any `unlit` value) throws [UnsupportedError].
  @override
  Future<MaterialInstance> createUnlitMaterialInstance() async {
    if (!supports(ThermionFeature.gltf)) {
      _unlitFallbackMaterial ??= await _createBuiltInMaterial(BuiltInMaterial.unlitFallback);
      return _unlitFallbackMaterial!.createInstance();
    }
    return _createMaterialInstance(unlit: true, hasVertexColors: false);
  }

  /// Cached fallback Material for [createUnlitMaterialInstance] in
  /// `features.gltf: false` builds; destroyed with the app before the
  /// engine (instances handed out are the callers' responsibility, the
  /// same contract as the ubershader provider's materials).
  FFIMaterial? _unlitFallbackMaterial;

  @override
  Future<WireframeMaterialInstance> createWireframeMaterialInstance() async {
    final material = await createBuiltInMaterial(BuiltInMaterial.wireframe);
    return WireframeMaterialInstance(await material.createInstance());
  }

  //
  Future<MaterialInstance> getMaterialInstanceAt(ThermionEntity entity, int index) async {
    final instance = await renderableManager.getMaterialInstanceAt(entity, index);
    if (instance == null) {
      throw Exception("No material instance at index $index");
    }
    return instance;
  }

  //
  Future setMaterialInstanceAt(ThermionEntity entity, int index, MaterialInstance materialInstance) async {
    await renderableManager.setMaterialInstanceAt(entity, index, materialInstance);
  }

  final _swapChains = <SwapChain>[];

  //
  Future<Iterable<SwapChain>> getSwapChains() async {
    // Return a snapshot, not the live list. Returning the live list lets
    // mutations from concurrent createSwapChain / destroySwapChain calls
    // leak back to callers — which is exactly what happened in
    // thermion_flutter's Android `createTextureAndBindToView`:
    //
    //   final swapChains = await FilamentApp.instance!.getSwapChains();
    //   final swapChain  = await FilamentApp.instance!.createSwapChain(...);
    //   if (swapChains.isNotEmpty) {
    //     await FilamentApp.instance!.destroySwapChain(swapChains.first);
    //   }
    //
    // The intent was "snapshot existing chains, create the new one,
    // tear down the old one", but `swapChains` aliased `_swapChains`,
    // so after `createSwapChain` appended, `swapChains.first` was the
    // *new* swap chain. The plugin then destroyed it and attached the
    // view to a freed pointer — the next render hit Filament's
    // "SwapChain must remain valid until endFrame is called" assert
    // and the process aborted on every viewer mount on Android.
    //
    // Returning an unmodifiable snapshot fixes this at the API layer
    // and makes the function safe regardless of how callers are
    // structured.
    return List<SwapChain>.unmodifiable(_swapChains);
  }

  // Replace the set on edits so a running loop can finish iterating its original
  // set. Before calling each hook, the loop checks whether it is still registered.
  var _hooks = <Future Function()>{};
  final _activeHookPasses = <Object>{};
  Completer<void>? _hooksIdle;

  @override
  Future registerRequestFrameHook(Future Function() hook) async {
    if (!_hooks.contains(hook)) _hooks = {..._hooks, hook};
  }

  @override
  Future unregisterRequestFrameHook(Future Function() hook) async {
    if (_hooks.contains(hook)) _hooks = {..._hooks}..remove(hook);
    // An active hook pass would deadlock waiting for itself. Callers outside
    // an active pass wait for all passes so they can safely dispose hook resources.
    if (!_activeHookPasses.contains(Zone.current[this])) await drainRequestFrameHooks();
  }

  Future<void> drainRequestFrameHooks() {
    if (_activeHookPasses.isEmpty) return Future<void>.value();
    return (_hooksIdle ??= Completer<void>()).future;
  }

  @override
  Future<bool?> render({int? frameTimeInNanos}) => renderTrackingViews(null, frameTimeInNanos: frameTimeInNanos);

  /// Runs the same full pass as [render]. Native callers can track which
  /// view and render target pairs were submitted by this specific pass.
  /// The boolean still describes the entire pass.
  Future<bool?> renderTrackingViews(ViewSubmissionTracker? tracker, {int? frameTimeInNanos}) async {
    final profiler = profileFrames ? FrameProfiler.of(this) : null;
    final inputUs = profiler?.consumeInputTimestamp();
    if (_hooks.isNotEmpty) {
      final pass = Object();
      _activeHookPasses.add(pass);
      try {
        // The zone carries this app's pass token across awaits inside a hook.
        // An unrelated caller can run while the hook is suspended, but its
        // zone has no token for this pass.
        await runZoned(() async {
          for (final hook in _hooks) {
            if (!_hooks.contains(hook)) continue;
            if (profiler == null) {
              await hook();
            } else {
              final startUs = FrameProfiler.nowUs;
              try {
                await hook();
              } finally {
                profiler.recordHook(hook, FrameProfiler.nowUs - startUs);
              }
            }
          }
        }, zoneValues: {this: pass});
      } catch (err) {
        _logger.severe(err);
      } finally {
        _activeHookPasses.remove(pass);
        if (_activeHookPasses.isEmpty) {
          _hooksIdle?.complete();
          _hooksIdle = null;
        }
      }
    }

    if (inputUs != null) profiler!.record('input-to-render-request', FrameProfiler.nowUs - inputUs);
    final manager = renderManager;
    if (tracker != null && manager is FFIRenderManager) {
      return manager.renderTrackingViews(tracker, frameTimeInNanos: frameTimeInNanos);
    }
    return await manager.render(frameTimeInNanos: frameTimeInNanos) as bool?;
  }

  @override
  Future<void> skipFrame({SkipFrameHint hint = SkipFrameHint.idle, int frameTimeInNanos = 0}) async {
    await withVoidCallback(
      (requestId, cb) =>
          Renderer_skipFrameJobThread(jobThreadHandle, renderer, frameTimeInNanos.toBigInt, hint.index, requestId, cb),
    );
  }

  int _targetFramerate = 0;

  /// The render-loop cap requested through [setTargetFramerate]. Zero means
  /// unlimited. Native admission is process-wide; each web engine applies its
  /// own limit on the worker as well as pacing Dart's request-frame hooks.
  int get targetFramerate => _targetFramerate;

  //
  @override
  Future<List<FrameTimingInfo>> getFrameInfoHistory({int count = 1}) async {
    if (count < 1) {
      throw RangeError.range(count, 1, null, 'count');
    }
    return frame_info_history.getFrameInfoHistory(jobThreadHandle, renderer, count);
  }

  @override
  Future<void> setDisplayInfo({required double refreshRate}) async {
    await withVoidCallback(
      (requestId, cb) => Renderer_setDisplayInfoJobThread(jobThreadHandle, renderer, refreshRate, requestId, cb),
    );
  }

  //
  @override
  void setTargetFramerate(int fps) {
    _targetFramerate = fps > 0 ? fps : 0;
    // Web must limit actual worker drawing as well as Dart's hook loop.
    // Native platforms pace display-link dispatch and Linux's Flutter ticks.
    if (FILAMENT_SINGLE_THREADED) {
      bindings.RenderManager_setTargetFps(renderManager.getNativeHandle(), _targetFramerate);
    } else {
      bindings.FrameScheduler_setTargetFps(_targetFramerate);
    }
  }

  //
  @override
  Future setParent(ThermionEntity child, ThermionEntity? parent, {bool preserveScaling = false}) async {
    await transformManager.setParent(child, parent ?? FILAMENT_ENTITY_NULL, preserveScaling: preserveScaling);
  }

  //
  @override
  Future<ThermionEntity?> getParent(ThermionEntity child) async {
    var parent = transformManager.getParent(child);
    if (parent == FILAMENT_ASSET_ERROR) {
      return null;
    }
    return parent;
  }

  //
  @override
  Future<ThermionEntity?> getAncestor(ThermionEntity child) async {
    var parent = transformManager.getAncestor(child);
    if (parent == FILAMENT_ASSET_ERROR) {
      return null;
    }
    return parent;
  }

  //
  @override
  String? getNameForEntity(ThermionEntity entity) {
    final result = NameComponentManager_getName(nameComponentManager, entity);
    if (result == nullptr) {
      return null;
    }
    return result.cast<Utf8>().toDartString();
  }

  Material? _imageMaterial;

  int _captureChannelCount(PixelDataFormat pixelDataFormat) {
    return switch (pixelDataFormat) {
      PixelDataFormat.RGBA => 4,
      PixelDataFormat.RGB => 3,
      PixelDataFormat.R => 1,
      _ => throw UnsupportedError(pixelDataFormat.toString()),
    };
  }

  int _captureTypeByteSize(PixelDataType pixelDataType) {
    return switch (pixelDataType) {
      PixelDataType.FLOAT => sizeOf<Float>(),
      PixelDataType.UBYTE || PixelDataType.BYTE => 1,
      _ => throw UnsupportedError(pixelDataType.toString()),
    };
  }

  SwapChain _resolveCaptureSwapChain(SwapChain? swapChain) {
    if (swapChain != null) {
      return swapChain;
    }
    if (_swapChains.isEmpty) {
      throw Exception("No swapchains registered");
    }
    if (_swapChains.length > 1) {
      throw Exception(
        """When multiple swapchains have been registered, """
        """you must pass the swapchain you wish to capture.""",
      );
    }
    return _swapChains.first;
  }

  Future<
    ({
      View view,
      RenderTarget? renderTarget,
      int width,
      int height,
      PixelDataType readType,
      bool inflateFromUByte,
      int numBytes,
    })
  >
  _prepareCaptureViewSpec(
    View view, {
    required bool captureRenderTarget,
    required PixelDataFormat pixelDataFormat,
    required PixelDataType pixelDataType,
  }) async {
    final numChannels = _captureChannelCount(pixelDataFormat);
    _captureTypeByteSize(pixelDataType);

    final viewport = await view.getViewport();
    if (viewport.width <= 0 || viewport.height <= 0) {
      throw Exception(
        """Invalid viewport dimensions: ${viewport.width}x${viewport.height} """
        """for ${view.getNativeHandle()}""",
      );
    }

    final renderTarget = await view.getRenderTarget();
    _logger.finest(
      """Capturing view ${view.getNativeHandle()} (renderTarget: """
      """${renderTarget != null ? 'yes' : 'no'})""",
    );
    if (captureRenderTarget && renderTarget == null) {
      _logger.warning(
        """captureRenderTarget is true but the specified view has no"""
        """ render target. Falling back to swapchain capture""",
      );
    }

    // WebGL/ANGLE constrains the format/type combo for readPixels by the
    // bound framebuffer's color format:
    //   - RGBA8 (swapchain / RGBA8 RT)  → only UBYTE is allowed
    //   - FLOAT RT (RGBA16F / RGBA32F)  → only FLOAT is allowed
    // Read FLOAT requests from RGBA8 as UBYTE and inflate in the return so
    // callers still get the FLOAT buffer they asked for. Keep FLOAT when
    // the RT itself is FLOAT, otherwise WebGL throws INVALID_OPERATION.
    var rtIsFloat = false;
    if (renderTarget != null) {
      final colorTex = await renderTarget.getColorTexture();
      rtIsFloat = _isFloatTextureFormat(await colorTex.getFormat());
    }
    final inflateFromUByte = FILAMENT_SINGLE_THREADED && pixelDataType == PixelDataType.FLOAT && !rtIsFloat;
    final readType = inflateFromUByte ? PixelDataType.UBYTE : pixelDataType;
    final readChannelSize = _captureTypeByteSize(readType);
    final numBytes = viewport.width * viewport.height * numChannels * readChannelSize;

    return (
      view: view,
      renderTarget: renderTarget,
      width: viewport.width,
      height: viewport.height,
      readType: readType,
      inflateFromUByte: inflateFromUByte,
      numBytes: numBytes,
    );
  }

  Future<List<(View, Uint8List)>> _captureViewsNative(
    SwapChain swapChain, {
    required bool render,
    required PixelDataFormat pixelDataFormat,
    required List<
      ({
        View view,
        RenderTarget? renderTarget,
        int width,
        int height,
        PixelDataType readType,
        bool inflateFromUByte,
        int numBytes,
      })
    >
    specs,
  }) async {
    final count = specs.length;
    final requestsPtr = allocate<TCaptureViewRequest>(count * sizeOf<TCaptureViewRequest>());

    for (var i = 0; i < count; i++) {
      final spec = specs[i];
      requestsPtr[i].view = spec.view.getNativeHandle();
      requestsPtr[i].renderTarget = spec.renderTarget == null ? nullptr : spec.renderTarget!.getNativeHandle();
      requestsPtr[i].width = spec.width;
      requestsPtr[i].height = spec.height;
      requestsPtr[i].format = pixelDataFormat.value;
      requestsPtr[i].type = spec.readType.value;
    }

    late final Pointer<TCaptureResult> resultPtr;
    try {
      const maxBeginFrameRetries = 10;
      Pointer<TCaptureResult> captured = nullptr;
      for (var attempt = 0; attempt < maxBeginFrameRetries; attempt++) {
        if (attempt > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 16));
        }
        captured = await withPointerCallback<TCaptureResult>(
          (cb) => RenderManager_captureJobThread(
            jobThreadHandle,
            renderManager.getNativeHandle(),
            swapChain.getNativeHandle(),
            0.toBigInt,
            render,
            requestsPtr,
            count,
            cb,
          ),
        );
        if (captured != nullptr) {
          break;
        }
      }
      resultPtr = captured;
    } finally {
      free(requestsPtr);
    }

    if (resultPtr == nullptr) {
      throw Exception("Failed to begin frame");
    }

    try {
      final pixelBuffers = <(View, Uint8List)>[];
      for (var i = 0; i < count; i++) {
        final spec = specs[i];
        final nativePixelsPtr = CaptureResult_getPixels(resultPtr, i);
        final byteLength = CaptureResult_getByteLength(resultPtr, i);
        if (nativePixelsPtr == nullptr || byteLength != spec.numBytes) {
          throw Exception(
            "Invalid native capture buffer for view $i: "
            "expected ${spec.numBytes} bytes, got $byteLength",
          );
        }
        final raw = nativePixelsPtr.asTypedList(spec.numBytes);
        final Uint8List out;
        if (spec.inflateFromUByte) {
          // Inflate the 8-bit readback to the float buffer callers expect:
          // one float32 in [0,1] per source byte.
          final floats = Float32List(raw.length);
          for (var j = 0; j < raw.length; j++) {
            floats[j] = raw[j] / 255.0;
          }
          out = floats.buffer.asUint8List(floats.offsetInBytes, floats.lengthInBytes);
        } else {
          out = Uint8List.fromList(raw);
        }
        pixelBuffers.add((spec.view, out));
      }
      return pixelBuffers;
    } finally {
      CaptureResult_destroy(resultPtr);
    }
  }

  //
  Future<List<(View, Uint8List)>> capture(
    SwapChain? swapChain, {
    View? view,
    bool captureRenderTarget = false,
    PixelDataFormat pixelDataFormat = PixelDataFormat.RGBA,
    PixelDataType pixelDataType = PixelDataType.FLOAT,
    Future Function(View)? beforeRender,
    bool render = true,
  }) async {
    _captureChannelCount(pixelDataFormat);
    _captureTypeByteSize(pixelDataType);

    final targetSwapChain = _resolveCaptureSwapChain(swapChain);

    // Snapshot renderable attachments once before submitting native capture work.
    // An explicitly requested view is always captured even if currently marked
    // non-renderable on the swapchain.
    final viewAttachments = renderManager.getViewAttachments(targetSwapChain);
    final views = view != null
        ? <View>[view]
        : viewAttachments
              .where((attachment) => attachment.renderable)
              .map((attachment) => attachment.view)
              .toList(growable: false);

    if (views.isEmpty) {
      return <(View, Uint8List)>[];
    }

    // Workaround: Filament's WebGPU blitter unconditionally enables blending,
    // which fails on non-blendable formats (e.g. RGBA32Float).  If the
    // requested pixel type doesn't match the source texture format, the blitter
    // tries to create a conversion pipeline against a non-blendable destination
    // and the entire command encoder is invalidated, yielding all-zero pixels.
    // Force UBYTE when reading from the headless swapchain (RGBA8Unorm) to
    // avoid the conversion blit.  See docs/upstream.md for details.
    // TODO: remove this once the upstream blitter disables blending for non-blendable formats.
    if (backend == Backend.WEBGPU && pixelDataType == PixelDataType.FLOAT && !captureRenderTarget) {
      _logger.info("WebGPU readPixels: forcing UBYTE to avoid format-conversion blit");
      pixelDataType = PixelDataType.UBYTE;
    }

    final initialSpecs =
        <
          ({
            View view,
            RenderTarget? renderTarget,
            int width,
            int height,
            PixelDataType readType,
            bool inflateFromUByte,
            int numBytes,
          })
        >[];
    for (final v in views) {
      initialSpecs.add(
        await _prepareCaptureViewSpec(
          v,
          captureRenderTarget: captureRenderTarget,
          pixelDataFormat: pixelDataFormat,
          pixelDataType: pixelDataType,
        ),
      );
    }

    _logger.finest("Starting capture for ${views.length} views");

    if (beforeRender == null) {
      return _captureViewsNative(
        targetSwapChain,
        render: render,
        pixelDataFormat: pixelDataFormat,
        specs: initialSpecs,
      );
    }

    final pixelBuffers = <(View, Uint8List)>[];
    for (final v in views) {
      await beforeRender(v);
      final spec = await _prepareCaptureViewSpec(
        v,
        captureRenderTarget: captureRenderTarget,
        pixelDataFormat: pixelDataFormat,
        pixelDataType: pixelDataType,
      );
      final captured = await _captureViewsNative(
        targetSwapChain,
        render: render,
        pixelDataFormat: pixelDataFormat,
        specs: [spec],
      );
      pixelBuffers.addAll(captured);
    }
    return pixelBuffers;
  }

  //
  Future setClearOptions(
    double r,
    double g,
    double b,
    double a, {
    int clearStencil = 0,
    bool discard = false,
    bool clear = true,
  }) async {
    Renderer_setClearOptions(renderer, r, g, b, a, clearStencil, clear, discard);
  }

  //
  Future<ThermionAsset> loadGltfFromBuffer(
    Uint8List data, {
    int initialInstances = 1,
    bool releaseSourceData = false,
    bool loadResourcesAsync = false,
    Set<SceneAssetGeometryCapability> requiredGeometryCapabilities = const {},
    String? resourceUri,
  }) async {
    checkSupported(ThermionFeature.gltf, 'loadGltfFromBuffer');
    final geometryRequirements = Set<SceneAssetGeometryCapability>.unmodifiable(requiredGeometryCapabilities);
    if (initialInstances <= 0) {
      throw Exception("initialInstances must be at least 1");
    }
    _validateRequiredGeometryCapabilities(geometryRequirements);
    _logger.info(
      "Loading glTF from buffer (${data.lengthInBytes} bytes)"
      " with resourceUri ${resourceUri}",
    );
    final resources = <FinalizableUint8List>[];

    if (resourceUri != null && !resourceUri.endsWith("/")) {
      resourceUri = "${resourceUri}/";
    }

    try {
      if (FILAMENT_SINGLE_THREADED) {
        loadResourcesAsync = true;
      }

      var gltfResourceLoader = await withPointerCallback<TGltfResourceLoader>(
        (cb) => GltfResourceLoader_createJobThread(jobThreadHandle, engine, cb),
      );

      var filamentAsset = await withPointerCallback<TFilamentAsset>(
        (cb) => GltfAssetLoader_loadJobThread(
          jobThreadHandle,
          engine,
          gltfAssetLoader,
          data.address,
          data.length,
          initialInstances,
          cb,
        ),
      );

      if (filamentAsset == nullptr) {
        throw Exception("An error occurred loading the asset");
      }

      var resourceUris = FilamentAsset_getResourceUris(filamentAsset);
      var resourceUriCount = FilamentAsset_getResourceUriCount(filamentAsset);

      for (int i = 0; i < resourceUriCount; i++) {
        final resourceUriDart = resourceUris[i].cast<Utf8>().toDartString();

        // glTF URIs are percent-encoded (e.g. "City%20Atlas.png"), decode
        // for the filesystem so the OS file API finds the real filename.
        var resolvedResourceUri = "${resourceUri ?? ""}${Uri.decodeFull(resourceUriDart)}";

        final resourceData = await loadResource(resolvedResourceUri);

        _logger.info(
          """Adding ${resourceData.lengthInBytes} bytes """
          """for resource ${resourceUriDart} """
          """(resolved to $resolvedResourceUri)""",
        );

        resources.add(FinalizableUint8List(resourceUris[i], resourceData));

        await withVoidCallback(
          (requestId, cb) => GltfResourceLoader_addResourceDataJobThread(
            jobThreadHandle,
            gltfResourceLoader,
            resourceUris[i],
            resourceData.address,
            resourceData.lengthInBytes,
            requestId,
            cb,
          ),
        );
      }

      if (loadResourcesAsync) {
        final result = await withBoolCallback(
          (requestId, cb) => GltfResourceLoader_asyncBeginLoadJobThread(
            jobThreadHandle,
            gltfResourceLoader,
            filamentAsset,
            requestId,
            cb,
          ),
        );
        if (!result) {
          throw Exception("Failed to begin async loading");
        }

        GltfResourceLoader_asyncUpdateLoadJobThread(jobThreadHandle, gltfResourceLoader);

        var progress = await withFloatCallback(
          (cb) => GltfResourceLoader_asyncGetLoadProgressJobThread(jobThreadHandle, gltfResourceLoader, cb),
        );
        while (progress < 1.0) {
          // Callbacks in main-thread mode can complete synchronously. Yield
          // to decoder tasks and browser events between progress polls.
          if (FILAMENT_WASM) {
            await Future<void>.delayed(Duration.zero);
          }
          GltfResourceLoader_asyncUpdateLoadJobThread(jobThreadHandle, gltfResourceLoader);
          progress = await withFloatCallback(
            (cb) => GltfResourceLoader_asyncGetLoadProgressJobThread(jobThreadHandle, gltfResourceLoader, cb),
          );
        }
      } else {
        _logger.info("Loading glTF resources synchronously");
        final result = await withBoolCallback(
          (requestId, cb) => GltfResourceLoader_loadResourcesJobThread(
            jobThreadHandle,
            gltfResourceLoader,
            filamentAsset,
            requestId,
            cb,
          ),
        );

        if (!result) {
          throw Exception("Failed to load resources");
        }
      }

      _logger.info("glTF resources loaded");

      final asset = await withPointerCallback<TSceneAsset>(
        (cb) => SceneAsset_createFromFilamentAssetJobThread(
          jobThreadHandle,
          engine,
          gltfAssetLoader,
          nameComponentManager,
          filamentAsset,
          _geometryCapabilitiesToNative(geometryRequirements),
          cb,
        ),
      );

      await withVoidCallback(
        (requestId, cb) =>
            GltfResourceLoader_destroyJobThread(jobThreadHandle, engine, gltfResourceLoader, requestId, cb),
      );

      if (asset == nullptr) {
        throw StateError(
          'Failed to load a glTF asset satisfying the required geometry '
          'capabilities: $geometryRequirements. See native logs for details.',
        );
      }

      final ffiAsset = FFIAsset(asset, app: this);
      if (!ffiAsset.geometryCapabilities.containsAll(geometryRequirements)) {
        await withVoidCallback((requestId, cb) => SceneAsset_destroyJobThread(jobThreadHandle, asset, requestId, cb));
        throw StateError(
          'The loaded asset does not provide all required geometry '
          'capabilities. Required: $geometryRequirements; provided: '
          '${ffiAsset.geometryCapabilities}.',
        );
      }
      if (releaseSourceData) {
        await ffiAsset.releaseSourceData();
      }
      return ffiAsset;
    } finally {
      if (FILAMENT_WASM) {
        //stackRestore(stackPtr);
        data.free();
        for (final resource in resources) {
          resource.data.free();
        }
      }
    }
  }

  Future destroyView(View view) async {
    await renderManager.detach(view);
    await (view as FFIView).destroy();
  }

  Future destroyScene(covariant FFIScene scene) async {
    await withVoidCallback(
      (requestId, cb) => Engine_destroySceneJobThread(jobThreadHandle, engine, scene.scene, requestId, cb),
    );
  }

  /// Creates a procedural geometry asset.
  ///
  /// Vertex buffer slot 0 is always `POSITION` (`FLOAT3`). Optional attribute
  /// slots are packed densely in order when present: `TANGENTS` (normalized
  /// `SHORT4`, if `geometry.hasNormals`), `UV0` (`FLOAT2`, if
  /// `geometry.hasUVs`), `UV1` (`FLOAT2`, if `geometry.hasUVs1`), `COLOR`
  /// (`FLOAT4`, if `geometry.hasColors`), and `CUSTOM0` (`FLOAT4`, if
  /// `geometry.hasAttribute0`). Setting `createDummy*: false` on [Geometry]
  /// omits those slots and shifts subsequent buffer indices.
  @override
  Future<ThermionAsset> createGeometry(
    Geometry geometry, {
    List<MaterialInstance>? materialInstances,
    bool addToScene = true,
  }) async {
    final vertexCount = geometry.vertices.length ~/ 3;
    final vertexBufferBuilder = FFIVertexBufferBuilder(engine, jobThreadHandle);
    vertexBufferBuilder.vertexCount(vertexCount);

    final TypedData indexTypedData = switch (geometry.indexType) {
      IndexType.UINT =>
        geometry.indices is Uint32List
            ? geometry.indices as Uint32List
            : (Uint32List(geometry.indices.length)..setRange(0, geometry.indices.length, geometry.indices)),
      IndexType.USHORT =>
        geometry.indices is Uint16List
            ? geometry.indices as Uint16List
            : (Uint16List(geometry.indices.length)..setRange(0, geometry.indices.length, geometry.indices)),
    };

    Int16List? tangentQuaternions;
    if (geometry.hasNormals) {
      // Generate tangent space quaternions using SurfaceOrientationBuilder
      final orientationBuilder = FFISurfaceOrientationBuilder();
      orientationBuilder.vertexCount(vertexCount);
      orientationBuilder.positions(geometry.vertices);
      orientationBuilder.normals(geometry.normals);

      // Add UVs if available for better tangent generation
      if (geometry.hasUVs) {
        orientationBuilder.uvs(geometry.uvs);
      }

      // Set triangle indices
      orientationBuilder.triangleCount(geometry.indices.length ~/ 3);
      if (geometry.indexType == IndexType.UINT) {
        orientationBuilder.trianglesUint32(indexTypedData as Uint32List);
      } else {
        orientationBuilder.trianglesUint16(indexTypedData as Uint16List);
      }

      // Build the surface orientation
      final surfaceOrientation = await orientationBuilder.build();

      // Extract quaternions in normalized SHORT4 format (8 bytes/vert vs 16 for FLOAT4)
      tangentQuaternions = await surfaceOrientation.getQuats(QuaternionFormat.SHORT4, vertexCount) as Int16List;

      await surfaceOrientation.destroy();
    }

    // Single source of truth for buffer declarations, uploads, and tests.
    final slots = <(VertexAttribute, VertexAttributeType, bool, TypedData)>[
      (VertexAttribute.POSITION, VertexAttributeType.FLOAT3, false, geometry.vertices),
      if (tangentQuaternions != null) (VertexAttribute.TANGENTS, VertexAttributeType.SHORT4, true, tangentQuaternions),
      if (geometry.hasUVs) (VertexAttribute.UV0, VertexAttributeType.FLOAT2, false, geometry.uvs),
      if (geometry.hasUVs1) (VertexAttribute.UV1, VertexAttributeType.FLOAT2, false, geometry.uvs1),
      if (geometry.hasColors) (VertexAttribute.COLOR, VertexAttributeType.FLOAT4, false, geometry.colors),
      if (geometry.hasAttribute0) (VertexAttribute.CUSTOM0, VertexAttributeType.FLOAT4, false, geometry.attribute0),
    ];

    vertexBufferBuilder.bufferCount(slots.length);
    for (var i = 0; i < slots.length; i++) {
      final (attr, type, normalized, _) = slots[i];
      vertexBufferBuilder.attribute(attr, i, type);
      if (normalized) {
        vertexBufferBuilder.normalized(attr);
      }
    }

    final vertexBuffer = await vertexBufferBuilder.build() as FFIVertexBuffer;

    for (var i = 0; i < slots.length; i++) {
      await vertexBuffer.setBufferAt(i, slots[i].$4);
    }

    // Build index buffer
    final indexBufferBuilder = FFIIndexBufferBuilder(engine, jobThreadHandle);
    indexBufferBuilder.indexCount(geometry.indices.length);

    indexBufferBuilder.bufferType(geometry.indexType);

    final indexBuffer = await indexBufferBuilder.build() as FFIIndexBuffer;
    await indexBuffer.setBuffer(indexTypedData);

    // Calculate bounding box from vertices
    double minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    double maxX = double.negativeInfinity, maxY = double.negativeInfinity, maxZ = double.negativeInfinity;

    for (int i = 0; i < geometry.vertices.length; i += 3) {
      final x = geometry.vertices[i];
      final y = geometry.vertices[i + 1];
      final z = geometry.vertices[i + 2];

      minX = math.min(minX, x);
      minY = math.min(minY, y);
      minZ = math.min(minZ, z);
      maxX = math.max(maxX, x);
      maxY = math.max(maxY, y);
      maxZ = math.max(maxZ, z);
    }

    final centerX = (minX + maxX) / 2.0;
    final centerY = (minY + maxY) / 2.0;
    final centerZ = (minZ + maxZ) / 2.0;
    final halfExtentX = (maxX - minX) / 2.0;
    final halfExtentY = (maxY - minY) / 2.0;
    final halfExtentZ = (maxZ - minZ) / 2.0;

    // Convert Aabb3 to C struct format
    final cAabb = bindings.StructAllocator.create<bindings.Aabb3>();

    cAabb.centerX = centerX;
    cAabb.centerY = centerY;
    cAabb.centerZ = centerZ;
    cAabb.halfExtentX = halfExtentX;
    cAabb.halfExtentY = halfExtentY;
    cAabb.halfExtentZ = halfExtentZ;

    // Prepare material instance pointers
    final ptrList = makeIntPtrList(materialInstances?.length ?? 0);
    if (materialInstances != null) {
      ptrList.setRange(
        0,
        materialInstances.length,
        materialInstances.cast<FFIMaterialInstance>().map((mi) => mi.pointer.address).toList(),
      );
    }

    // Create the scene asset from buffers
    var assetPtr = await withPointerCallback<TSceneAsset>((callback) {
      var ptr = SceneAsset_createFromBuffersJobThread(
        jobThreadHandle,
        engine,
        vertexBuffer.getNativeHandle(),
        indexBuffer.getNativeHandle(),
        ptrList.address.cast(),
        ptrList.length,
        geometry.primitiveType.index,
        vertexBufferStorageModeToNative(vertexBuffer.storageMode),
        cAabb,
        callback,
      );
      return ptr;
    });

    geometry.dispose();

    ptrList.free();
    tangentQuaternions?.free();

    if (FILAMENT_WASM) {
      //stackRestore(stackPtr);
    }

    if (assetPtr == nullptr) {
      throw Exception("Failed to create geometry");
    }

    return FFIAsset(assetPtr, app: this);
  }

  //
  Future<ThermionEntity> createDirectLight(DirectLight directLight) async {
    var entity = lightManager.createLight(directLight.type);

    // Set color using either color temperature or RGB values
    if (directLight.colorTemperature != null) {
      lightManager.setColorTemperature(entity, directLight.colorTemperature!);
    } else {
      lightManager.setColor(entity, directLight.color.r, directLight.color.g, directLight.color.b);
    }

    lightManager.setIntensity(entity, directLight.intensity);
    lightManager.setPosition(entity, directLight.position.x, directLight.position.y, directLight.position.z);
    lightManager.setDirection(entity, directLight.direction.x, directLight.direction.y, directLight.direction.z);
    lightManager.setFalloff(entity, directLight.falloffRadius);
    lightManager.setSpotLightCone(entity, directLight.spotLightConeInner, directLight.spotLightConeOuter);

    // Note: Sun-specific properties (angular radius, halo size, halo falloff)
    // are not currently exposed in the Dart LightManager interface
    await lightManager.setShadowCaster(entity, directLight.castShadows);

    return entity;
  }

  @override
  Future<void> collectGarbage() async {
    await withVoidCallback((requestId, cb) => Engine_gcJobThread(jobThreadHandle, engine, requestId, cb));
  }

  //
  Future flush() async {
    if (FILAMENT_SINGLE_THREADED) {
      await withVoidCallback((requestId, cb) => Engine_executeJobThread(jobThreadHandle, engine, requestId, cb));
    } else {
      await withVoidCallback((requestId, cb) => Engine_flushAndWaitJobThread(jobThreadHandle, engine, requestId, cb));
    }
  }

  final _onBeforeDestroy = <Future Function()>[];
  final _onDestroy = <Future Function()>[];

  //
  @override
  void onBeforeDestroy(Future Function() callback) {
    _onBeforeDestroy.add(callback);
  }

  //
  @override
  void onDestroy(Future Function() callback) {
    _onDestroy.add(callback);
  }

  //
  Future<ThermionEntity> createEntity({bool createTransformComponent = true}) async {
    final entity = await withInt32Callback(
      (cb) => EntityManager_createEntityJobThread(jobThreadHandle, Engine_getEntityManager(engine), cb),
    );
    if (createTransformComponent) {
      await transformManager.createComponent(entity);
    }
    return entity;
  }

  //
  Future setTransform(ThermionEntity entity, Matrix4 transform) async {
    transformManager.setTransform(entity, transform);
  }

  //
  Future<Matrix4> getLocalTransform(ThermionEntity entity) async {
    return transformManager.getLocalTransform(entity);
  }

  //
  Future<Matrix4> getWorldTransform(ThermionEntity entity) async {
    return transformManager.getWorldTransform(entity);
  }

  //
  @override
  Future setPriority(ThermionEntity entity, int priority) async {
    await renderableManager.setPriority(entity, priority);
  }

  //
  Future<int> getPrimitiveCount(ThermionEntity entity) async {
    return renderableManager.getPrimitiveCount(entity);
  }

  //
  Future<Aabb3> getBoundingBox(ThermionEntity entity) async {
    return renderableManager.getBoundingBox(entity);
  }

  // Builds an (empty) [Skybox] instance. This will not be attached to any scene until
  // [setSkybox] is called.
  //
  Future<Skybox> buildSkybox({
    Texture? texture = null,
    bool showSun = false,
    double? intensity,
    int priority = 7,
  }) async {
    final ptr = await withPointerCallback<TSkybox>((cb) {
      Engine_buildSkyboxJobThread(
        jobThreadHandle,
        engine,
        (texture as FFITexture?)?.pointer ?? nullptr,
        showSun,
        intensity ?? -1.0,
        priority,
        cb,
      );
    });
    return FFISkybox(ptr, this);
  }

  // Creates a [Skybox] with a solid color. This will not be attached to any
  // scene until [setSkybox] is called.
  //
  // This is useful for clearing render targets with a specific color
  // (including fully transparent for overlay passes).
  Future<Skybox> createColoredSkybox({
    required double r,
    required double g,
    required double b,
    required double a,
    bool showSun = false,
    double? intensity,
    int priority = 7,
  }) async {
    final ptr = await withPointerCallback<TSkybox>((cb) {
      Engine_buildColoredSkyboxJobThread(jobThreadHandle, engine, r, g, b, a, showSun, intensity ?? -1.0, priority, cb);
    });
    return FFISkybox(ptr, this);
  }

  //
  Future<bool> isRenderable(ThermionEntity entity) async {
    return renderableManager.isRenderable(entity);
  }

  @override
  Future<bool> isTextureFormatSupported(TextureFormat format) => withBoolCallback(
    (requestId, cb) => Texture_isFormatSupportedJobThread(jobThreadHandle, engine, format.index, requestId, cb),
  );

  //
  Future<Texture> loadKtx2(Uint8List data) async {
    checkSupported(ThermionFeature.ktx, 'loadKtx2');
    _logger.info("Loading KTX2 from ${data.length} bytes");
    // Ktx2Reader internally calls Texture::Builder().build, which on web must
    // happen on the engine's render thread; routing through the *JobThread
    // variant avoids the abort.
    final texturePtr = await withPointerCallback<TTexture>(
      (cb) => Ktx2Reader_createTextureJobThread(jobThreadHandle, engine, data.address, data.length, cb),
    );
    if (texturePtr == nullptr) {
      throw Exception("Failed to load KTX2 texture");
    }
    return FFITexture(engine, texturePtr, this);
  }

  @override
  Future<Ktx1Bundle> createKtx1Bundle(Uint8List data) {
    return FFIKtx1Bundle.create(this, data);
  }

  @override
  Future<IndirectLight> createIndirectLightFromIrradianceTexture(
    Texture irradianceTexture, {
    Texture? reflectionsTexture,
    double intensity = 30000,
  }) {
    return FFIIndirectLight.fromIrradianceTexture(
      this,
      irradianceTexture,
      reflectionsTexture: reflectionsTexture,
      intensity: intensity,
    );
  }

  @override
  Future<IndirectLight> createIndirectLightFromIrradianceHarmonics(
    Float32List irradianceHarmonics, {
    Texture? reflectionsTexture,
    double intensity = 30000,
  }) {
    return FFIIndirectLight.fromIrradianceHarmonics(
      this,
      irradianceHarmonics,
      reflectionsTexture: reflectionsTexture,
      intensity: intensity,
    );
  }

  @override
  Future<TexturedQuad> createTexturedQuad() async {
    _imageMaterial ??= await createBuiltInMaterial(BuiltInMaterial.image);
    var mi = await _imageMaterial!.createInstance() as FFIMaterialInstance;

    var quad = await createGeometry(GeometryUtils.fullscreenQuad());
    // The image material uses vertexDomain: device, so its world-space
    // bounding box does not match the clip-space fullscreen triangle.
    await renderableManager.setCulling(quad.entity, false);
    await mi.setParameterInt("isCubeMap", 0);
    await mi.setParameterInt("showImage", 0);
    var transform = Matrix4.identity();

    await mi.setParameterMat4("transform", transform);

    await quad.setMaterialInstanceAt(mi);
    return FFITexturedQuad(asset: quad, mi: mi, app: this);
  }

  //
  Future<GltfMeshData> parseGltf(Uint8List data, {String? meshName}) async {
    // parseGltf is part of the gltf feature: its native parser (cgltf via
    // gltfio_core) is only compiled/linked when features.gltf is enabled;
    // GltfParser_parseBuffer is a plain failure stub otherwise. async so the
    // guard's UnsupportedError surfaces as a rejected Future, like the other
    // checkSupported-guarded APIs.
    checkSupported(ThermionFeature.gltf, 'parseGltf');
    return FFIGltfMeshData.parse(data, meshName: meshName);
  }
}

bool _isFloatTextureFormat(TextureFormat f) {
  switch (f) {
    case TextureFormat.R16F:
    case TextureFormat.RG16F:
    case TextureFormat.RGB16F:
    case TextureFormat.RGBA16F:
    case TextureFormat.R32F:
    case TextureFormat.RG32F:
    case TextureFormat.RGB32F:
    case TextureFormat.RGBA32F:
    case TextureFormat.R11F_G11F_B10F:
    case TextureFormat.RGB9_E5:
      return true;
    default:
      return false;
  }
}
