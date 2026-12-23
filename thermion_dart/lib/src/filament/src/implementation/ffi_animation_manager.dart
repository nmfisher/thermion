import 'package:logging/logging.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/interface/animation_manager.dart';

class FFIAnimationManager extends AnimationManager<Pointer<TAnimationManager>> {
  final Pointer<TAnimationManager> animationManager;
  final FFIFilamentApp app;

  // Dedicated glTF clip playback handle (TGltfAnimationManager.h), created
  // on the job thread alongside the core TAnimationManager and passed in by
  // FFIFilamentApp; every AnimationManager_*GltfAnimation* call takes it.
  // FFIFilamentApp.destroy frees it before the core manager is destroyed.
  final Pointer<TGltfAnimationManager> gltfAnimationManager;

  FFIAnimationManager(this.animationManager, this.gltfAnimationManager, this.app);

  @override
  Pointer<TAnimationManager> getNativeHandle() => animationManager;

  /// The glTF clip playback APIs drive gltfio's Animator against glTF assets,
  /// so those are unavailable in a `features.gltf: false` build. Their C stubs
  /// (TGltfAnimationManager.cpp) return false/0/null; this turns that into an
  /// actionable error instead.
  /// Deliberately NOT guarded: [update] (a per-frame no-op without gltf) and
  /// the entity-keyed morph APIs — [addMorphAnimationComponent],
  /// [removeMorphAnimationComponent], [setMorphAnimation] and
  /// [clearMorphAnimation]. Those drive the core AnimationManager's morph
  /// buffer, which is gltfio-free and compiled into every build (no C stubs
  /// exist for them); FFIAsset's destroy path also calls
  /// removeMorphAnimationComponent for every asset type, procedural geometry
  /// included.
  void _requireGltf(String api) => app.checkSupported(ThermionFeature.gltf, api);

  @override
  Future<bool> addGltfAnimationComponent(ThermionAsset asset) async {
    _requireGltf('addGltfAnimationComponent');
    if (asset.type != SceneAssetType.gltf) {
      throw Exception("Only supported for glTF assets");
    }

    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    return AnimationManager_addGltfAnimationComponent(gltfAnimationManager, asset.getNativeHandle());
  }

  late final _logger = Logger(this.runtimeType.toString());

  @override
  Future<bool> removeGltfAnimationComponent(ThermionAsset asset) async {
    _requireGltf('removeGltfAnimationComponent');
    if (asset.type != SceneAssetType.gltf) {
      _logger.warning("removeGltfAnimationComponent called on non-glTF asset");
      return false;
    }
    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    return AnimationManager_removeGltfAnimationComponent(gltfAnimationManager, asset.getNativeHandle());
  }

  @override
  void addMorphAnimationComponent(ThermionEntity entityId) {
    AnimationManager_addMorphAnimationComponent(animationManager, entityId);
  }

  @override
  void removeMorphAnimationComponent(ThermionEntity entityId) {
    AnimationManager_removeMorphAnimationComponent(animationManager, entityId);
  }

  @override
  Future<bool> addBoneAnimationComponent(ThermionAsset asset) async {
    _requireGltf('addBoneAnimationComponent');
    return AnimationManager_addBoneAnimationComponent(animationManager, asset.getNativeHandle());
  }

  @override
  Future<bool> removeBoneAnimationComponent(ThermionAsset asset) async {
    _requireGltf('removeBoneAnimationComponent');
    if (!asset.isInstance && asset.type == SceneAssetType.gltf) {
      asset = (await asset.getInstances())[0];
    }
    return AnimationManager_removeBoneAnimationComponent(animationManager, asset.getNativeHandle());
  }

  @override
  bool playGltfAnimation(
    ThermionAsset asset,
    int index, {
    bool loop = false,
    bool reverse = false,
    bool replaceActive = true,
    double crossfade = 0.0,
    double startOffset = 0.0,
    double speed = 1.0,
  }) {
    _requireGltf('playGltfAnimation');
    if (asset.type != SceneAssetType.gltf) {
      throw Exception("Only supported for glTF assets");
    }
    return AnimationManager_playGltfAnimation(
      gltfAnimationManager,
      asset.getNativeHandle(),
      index,
      loop,
      reverse,
      replaceActive,
      crossfade,
      startOffset,
      speed,
    );
  }

  @override
  bool stopGltfAnimation(ThermionAsset asset, int index) {
    _requireGltf('stopGltfAnimation');
    if (asset.type != SceneAssetType.gltf) {
      throw Exception("Only supported for glTF assets");
    }
    return AnimationManager_stopGltfAnimation(gltfAnimationManager, asset.getNativeHandle(), index);
  }

  @override
  Future<void> setGltfAnimationTime(ThermionAsset asset, int animationIndex, double timeInSeconds) async {
    _requireGltf('setGltfAnimationTime');
    if (asset.type != SceneAssetType.gltf) {
      throw Exception("Only supported for glTF assets");
    }
    // Dispatch on the render thread: setGltfAnimationTime applies morph-target
    // channels via the backend CommandStream, which asserts it runs on the
    // render thread. The non-RT variant panicked for morph animations.
    await withVoidCallback(
      (requestId, cb) => AnimationManager_setGltfAnimationTimeJobThread(
        app.jobThreadHandle,
        gltfAnimationManager,
        asset.getNativeHandle(),
        animationIndex,
        timeInSeconds,
        requestId,
        cb,
      ),
    );
  }

  @override
  double getGltfAnimationDuration(ThermionAsset asset, int animationIndex) {
    _requireGltf('getGltfAnimationDuration');
    return AnimationManager_getGltfAnimationDuration(gltfAnimationManager, asset.getNativeHandle(), animationIndex);
  }

  @override
  int getGltfAnimationCount(ThermionAsset asset) {
    _requireGltf('getGltfAnimationCount');
    return AnimationManager_getGltfAnimationCount(gltfAnimationManager, asset.getNativeHandle());
  }

  @override
  String? getGltfAnimationName(ThermionAsset asset, int index) {
    _requireGltf('getGltfAnimationName');
    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    final nameBuffer = allocate<Char>(256); // Allocate buffer for name
    try {
      AnimationManager_getGltfAnimationName(gltfAnimationManager, asset.getNativeHandle(), nameBuffer, index);

      final name = nameBuffer.cast<Utf8>().toDartString();
      return name.isEmpty ? null : name;
    } finally {
      free(nameBuffer);
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  bool setMorphAnimation(
    ThermionEntity entityId,
    List<double> morphData,
    List<int> morphIndices,
    int numMorphTargets,
    int numFrames,
    double frameLengthInMs,
  ) {
    if (numMorphTargets <= 0) {
      throw RangeError.range(numMorphTargets, 1, null, 'numMorphTargets');
    }
    if (numFrames <= 0) {
      throw RangeError.range(numFrames, 1, null, 'numFrames');
    }
    if (!frameLengthInMs.isFinite || frameLengthInMs <= 0) {
      throw ArgumentError.value(frameLengthInMs, 'frameLengthInMs', 'Must be finite and greater than zero');
    }
    if (morphIndices.length != numMorphTargets) {
      throw ArgumentError.value(
        morphIndices.length,
        'morphIndices.length',
        'Must equal numMorphTargets ($numMorphTargets)',
      );
    }
    final expectedValues = numFrames * numMorphTargets;
    if (morphData.length != expectedValues) {
      throw ArgumentError.value(
        morphData.length,
        'morphData.length',
        'Must equal numFrames * numMorphTargets ($expectedValues)',
      );
    }

    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    final morphDataPtr = makeFloat32List(morphData.length);
    final morphIndicesPtr = makeInt32List(morphIndices.length);

    morphDataPtr.setRange(0, morphData.length, morphData);
    morphIndicesPtr.setRange(0, morphIndices.length, morphIndices);

    try {
      return AnimationManager_setMorphAnimation(
        animationManager,
        entityId,
        morphDataPtr.address,
        morphIndicesPtr.address.cast(),
        numMorphTargets,
        numFrames,
        frameLengthInMs,
      );
    } finally {
      morphDataPtr.free();
      morphIndicesPtr.free();
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  bool clearMorphAnimation(ThermionEntity entityId) {
    return AnimationManager_clearMorphAnimation(animationManager, entityId);
  }

  @override
  int getMorphTargetNameCount(ThermionAsset asset, ThermionEntity entityId) {
    _requireGltf('getMorphTargetNameCount');
    return AnimationManager_getMorphTargetNameCount(animationManager, asset.getNativeHandle(), entityId);
  }

  @override
  String? getMorphTargetName(ThermionAsset asset, ThermionEntity entityId, int index) {
    _requireGltf('getMorphTargetName');
    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    final nameBuffer = allocate<Char>(256); // Allocate buffer for name
    try {
      AnimationManager_getMorphTargetName(animationManager, asset.getNativeHandle(), entityId, nameBuffer, index);

      final name = nameBuffer.cast<Utf8>().toDartString();
      return name.isEmpty ? null : name;
    } finally {
      free(nameBuffer);
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  Future<bool> addBoneAnimation(
    ThermionAsset asset,
    int skinIndex,
    int boneIndex,
    List<double> frameData,
    int numFrames,
    double frameLengthInMs, {
    double fadeOutInSecs = 0.0,
    double fadeInInSecs = 0.0,
    double maxDelta = 0.1,
    bool loop = false,
  }) async {
    _requireGltf('addBoneAnimation');
    if (asset.type != SceneAssetType.gltf && asset.type != SceneAssetType.geometry) {
      throw UnimplementedError("TODO");
    }

    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    final frameDataPtr = makeFloat32List(frameData.length);
    frameDataPtr.setRange(0, frameData.length, frameData);

    try {
      return AnimationManager_addBoneAnimation(
        animationManager,
        asset.getNativeHandle(),
        skinIndex,
        boneIndex,
        frameDataPtr.address,
        numFrames,
        frameLengthInMs,
        fadeOutInSecs,
        fadeInInSecs,
        maxDelta,
        loop,
      );
    } finally {
      frameDataPtr.free();
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  Future<List<double>> getRestLocalTransforms(ThermionAsset asset, int skinIndex) async {
    _requireGltf('getRestLocalTransforms');
    if (asset.type != SceneAssetType.gltf && asset.type != SceneAssetType.geometry) {
      throw UnimplementedError("TODO");
    }

    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    final boneCount = await asset.getBoneCount(skinIndex: skinIndex);

    if (boneCount <= 0) {
      return [];
    }

    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    // 16 floats per bone (4x4 matrix)
    final transformsPtr = makeFloat32List(boneCount * 16);
    try {
      AnimationManager_getRestLocalTransforms(
        animationManager,
        asset.getNativeHandle(),
        skinIndex,
        transformsPtr.address,
        boneCount,
      );

      return transformsPtr.toList();
    } finally {
      transformsPtr.free();
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  Future<List<double>> getInverseBindMatrix(ThermionAsset asset, int skinIndex, int boneIndex) async {
    _requireGltf('getInverseBindMatrix');
    if (asset.type != SceneAssetType.gltf && asset.type != SceneAssetType.geometry) {
      throw UnimplementedError("TODO");
    }

    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    late Pointer stackPtr;
    if (FILAMENT_WASM) {
      stackPtr = stackSave();
    }

    final matrixPtr = makeFloat32List(16); // 4x4 matrix
    try {
      AnimationManager_getInverseBindMatrix(
        animationManager,
        asset.getNativeHandle(),
        skinIndex,
        boneIndex,
        matrixPtr.address,
      );

      return matrixPtr.toList();
    } finally {
      matrixPtr.free();
      if (FILAMENT_WASM) {
        stackRestore(stackPtr);
      }
    }
  }

  @override
  Future<bool> updateBoneMatrices(ThermionAsset asset) async {
    _requireGltf('updateBoneMatrices');
    if (asset.type != SceneAssetType.gltf && asset.type != SceneAssetType.geometry) {
      throw UnimplementedError("TODO");
    }
    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    return await withBoolCallback(
      (cb) => AnimationManager_updateBoneMatricesJobThread(
        app.jobThreadHandle,
        animationManager,
        asset.getNativeHandle(),
        cb,
      ),
    );
  }

  @override
  Future resetToRestPose(ThermionAsset asset) async {
    _requireGltf('resetToRestPose');
    if (asset.type != SceneAssetType.gltf && asset.type != SceneAssetType.geometry) {
      throw UnimplementedError("TODO");
    }

    if (!asset.isInstance) {
      asset = (await asset.getInstances())[0];
    }

    await withVoidCallback(
      (requestId, cb) => AnimationManager_resetToRestPoseJobThread(
        app.jobThreadHandle,
        animationManager,
        asset.getNativeHandle(),
        requestId,
        cb,
      ),
    );
  }

  @override
  Future update(int frameTimeInNanos) async {
    await withVoidCallback(
      (requestId, cb) => AnimationManager_updateJobThread(
        app.jobThreadHandle,
        animationManager,
        frameTimeInNanos.toBigInt,
        requestId,
        cb,
      ),
    );
  }

  /// Diagnostic for regression tests: the number of skin uploads
  /// (updateBoneMatrices calls) issued by the most recent [update], across
  /// runtime bone animations and glTF clip playback. Not part of the public
  /// [AnimationManager] interface.
  int getLastUpdateSkinUploadCount() {
    return AnimationManager_getLastUpdateSkinUploadCount(animationManager);
  }
}
