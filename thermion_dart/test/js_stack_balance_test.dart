@TestOn('js')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/js_interop.dart' as js;
import 'package:thermion_dart/src/filament/src/implementation/ffi_asset.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_camera.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_debug_registry.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_indirect_light.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_ktx1_bundle.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_light_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_material.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_renderable_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_transform_manager.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_view.dart';
import 'package:thermion_dart/thermion_dart.dart';

class _TestApp extends FFIFilamentApp {
  _TestApp()
    : super(
        Pointer<TEngine>.fromAddress(1),
        Pointer<TGltfAssetLoader>.fromAddress(2),
        Pointer<TRenderer>.fromAddress(3),
        Pointer<TTransformManager>.fromAddress(4),
        Pointer<TMaterialProvider>.fromAddress(5),
        Pointer<TRenderManager>.fromAddress(6),
        Pointer<TJobThread>.fromAddress(7),
        Pointer<TNameComponentManager>.fromAddress(8),
        null,
        Pointer<TLightManager>.fromAddress(9),
        Pointer<TRenderableManager>.fromAddress(10),
        Pointer<TAnimationManager>.fromAddress(11),
        Pointer<TGltfAnimationManager>.fromAddress(12),
      );
}

void main() {
  const heapSize = 2 * 1024 * 1024;
  const initialStackTop = heapSize;

  final heap = Uint8List(heapSize);
  final heapData = ByteData.view(heap.buffer);
  final allocations = <int, int>{};
  final callbacks = <int, JSFunction>{};
  late final Set<int> permanentCallbacks;
  final pendingCompletions = <void Function()>[];
  final module = JSObject();

  var nextHeapAddr = 64;
  var stackPtr = initialStackTop;
  var nextCallbackId = 0;
  var deferCallbacks = false;

  // Recorded payloads from mocked native calls.
  final capturedBones = <List<double>>[];
  final capturedMorphWeights = <List<double>>[];
  final capturedInstanceTransforms = <List<double>>[];
  final capturedMaterialHandles = <int>[];
  final capturedAabb = <double>[];
  var capturedViewName = '';
  var capturedShadowMapSize = 0;
  var capturedShadowSplit = 0.0;
  var capturedBloomStrength = 0.0;
  var capturedFogDistance = 0.0;
  var capturedAoRadius = 0.0;
  var capturedMsaaSamples = 0;
  var capturedTaaFeedback = 0.0;
  var capturedTaaUpscaling = 0.0;
  var capturedSoftShadowPenumbra = 0.0;
  var capturedVsmAnisotropy = 0;
  var capturedDebugPropertyName = '';
  var capturedHarmonics = <double>[];
  var capturedRotation = <double>[];
  var capturedImageLen = 0;
  var capturedKtx2Len = 0;
  var capturedFloat3Len = 0;
  var throwOnHasProperty = false;

  void export(String name, JSFunction fn) => module.setProperty(name.toJS, fn);

  String readCString(int addr) {
    var end = addr;
    while (heap[end] != 0) {
      end++;
    }
    return utf8.decode(heap.sublist(addr, end));
  }

  void completeVoid(int requestId, int cbId) {
    void fire() => callbacks[cbId]!.callAsFunction(null, requestId.toJS);
    if (deferCallbacks) {
      pendingCompletions.add(fire);
    } else {
      scheduleMicrotask(fire);
    }
  }

  void completeInt(int result, int cbId) {
    void fire() => callbacks[cbId]!.callAsFunction(null, result.toJS);
    if (deferCallbacks) {
      pendingCompletions.add(fire);
    } else {
      scheduleMicrotask(fire);
    }
  }

  void flushPending() {
    while (pendingCompletions.isNotEmpty) {
      pendingCompletions.removeAt(0)();
    }
  }

  late _TestApp app;

  setUpAll(() async {
    module.setProperty('HEAPU8'.toJS, heap.toJS);

    export(
      '_malloc',
      ((int size) {
        final addr = nextHeapAddr;
        nextHeapAddr += (size + 7) & ~7;
        allocations[addr] = size;
        return addr;
      }).toJS,
    );
    export(
      '_free',
      ((int addr) {
        final size = allocations.remove(addr);
        expect(size, isNotNull, reason: 'double-free or free of non-malloc pointer $addr');
        heap.fillRange(addr, addr + size!, 0xcc);
      }).toJS,
    );
    export(
      'stackSave',
      (() {
        return stackPtr;
      }).toJS,
    );
    export(
      'stackAlloc',
      ((int size) {
        final aligned = (size + 15) & ~15;
        stackPtr -= aligned;
        expect(stackPtr, greaterThan(nextHeapAddr), reason: 'Emscripten stack overflowed into heap');
        return stackPtr;
      }).toJS,
    );
    export(
      'stackRestore',
      ((int marker) {
        expect(marker, greaterThanOrEqualTo(stackPtr), reason: 'stackRestore moved pointer deeper');
        // Poison reclaimed stack memory so returning a raw stack-backed view
        // fails loudly when read after the scope exits.
        if (marker > stackPtr) {
          heap.fillRange(stackPtr, marker, 0xdd);
        }
        stackPtr = marker;
      }).toJS,
    );
    export('lengthBytesUTF8', ((JSString s) => utf8.encode(s.toDart).length).toJS);
    export(
      'stringToUTF8',
      ((JSString s, int outPtr, int maxBytes) {
        final encoded = utf8.encode(s.toDart);
        final count = encoded.length < maxBytes - 1 ? encoded.length : maxBytes - 1;
        heap.setRange(outPtr, outPtr + count, encoded);
        heap[outPtr + count] = 0;
      }).toJS,
    );
    export('UTF8ToString', ((int ptr) => readCString(ptr).toJS).toJS);
    export(
      'getValue',
      ((int ptr, JSString type) {
        return switch (type.toDart) {
          'i8' => heapData.getInt8(ptr),
          'i32' || '*' => heapData.getInt32(ptr, Endian.little),
          'float' => heapData.getFloat32(ptr, Endian.little),
          'double' => heapData.getFloat64(ptr, Endian.little),
          final t => throw UnsupportedError('getValue($t)'),
        };
      }).toJS,
    );
    export(
      'setValue',
      ((int ptr, num value, JSString type) {
        switch (type.toDart) {
          case 'i8':
            heapData.setInt8(ptr, value.toInt());
          case 'i32' || '*':
            heapData.setInt32(ptr, value.toInt(), Endian.little);
          case 'float':
            heapData.setFloat32(ptr, value.toDouble(), Endian.little);
          case 'double':
            heapData.setFloat64(ptr, value.toDouble(), Endian.little);
          case final t:
            throw UnsupportedError('setValue($t)');
        }
      }).toJS,
    );
    export(
      'addFunction',
      ((JSFunction fn, JSString sig) {
        callbacks[++nextCallbackId] = fn;
        return nextCallbackId;
      }).toJS,
    );
    export('removeFunction', ((int id) => callbacks.remove(id)).toJS);

    // Core app / constructor helpers
    export('_FrameScheduler_setTargetFps', ((double fps) {}).toJS);
    export('_Thermion_getEnabledFeatures', (() => 0x0f).toJS);
    export('_View_getRenderTarget', ((int view) => 0).toJS);
    export('_Camera_getEntity', ((int cam) => 2).toJS);
    export('_SceneAsset_getEntity', ((int asset) => 1).toJS);

    // RenderableManager hot paths + builder + AABB
    export(
      '_RenderableManager_setBonesFromMat4JobThread',
      ((int jt, int rm, int entity, int ptr, int boneCount, int offset, int reqId, int cb) {
        final copy = Float32List.fromList(heap.buffer.asFloat32List(ptr, boneCount * 16));
        capturedBones.add(copy.toList());
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_RenderableManager_setBonesFromBoneJobThread',
      ((int jt, int rm, int entity, int ptr, int boneCount, int offset, int reqId, int cb) {
        final copy = Float32List.fromList(heap.buffer.asFloat32List(ptr, boneCount * 8));
        capturedBones.add(copy.toList());
        completeVoid(reqId, cb);
      }).toJS,
    );
    export('_RenderableManager_getMorphTargetCount', ((int rm, int entity) => 2).toJS);
    export(
      '_RenderableManager_setMorphWeightsJobThread',
      ((int jt, int rm, int entity, int ptr, int count, int offset, int reqId, int cb) {
        final copy = Float32List.fromList(heap.buffer.asFloat32List(ptr, count));
        capturedMorphWeights.add(copy.toList());
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_RenderableManager_getAxisAlignedBoundingBox',
      ((int outPtr, int rm, int entity) {
        final f = heap.buffer.asFloat32List(outPtr, 6);
        f.setAll(0, [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]);
      }).toJS,
    );
    export(
      '_RenderableManager_getBoundingBox',
      ((int outPtr, int rm, int entity) {
        final f = heap.buffer.asFloat32List(outPtr, 6);
        f.setAll(0, [10.0, 20.0, 30.0, 1.5, 2.5, 3.5]);
      }).toJS,
    );
    export(
      '_RenderableManager_setAxisAlignedBoundingBox',
      ((int rm, int entity, int aabbPtr) {
        capturedAabb
          ..clear()
          ..addAll(heap.buffer.asFloat32List(aabbPtr, 6));
      }).toJS,
    );
    export('_RenderableBuilder_create', ((int count) => 50).toJS);
    export('_RenderableBuilder_destroy', ((int b) {}).toJS);
    export(
      '_RenderableBuilder_boundingBox',
      ((int b, int aabbPtr) {
        capturedAabb
          ..clear()
          ..addAll(heap.buffer.asFloat32List(aabbPtr, 6));
      }).toJS,
    );
    export(
      '_RenderableBuilder_boneIndicesAndWeights',
      ((int b, int prim, int ptr, int count, int bpv) {
        capturedBones.add(heap.buffer.asFloat32List(ptr, count * 2).toList());
      }).toJS,
    );
    export(
      '_RenderableBuilder_buildWithSkinningJobThread',
      ((int jt, int b, int engine, int entity, int boneCount, int ptr, bool isBone, int cb) {
        capturedBones.add(heap.buffer.asFloat32List(ptr, boneCount * (isBone ? 8 : 16)).toList());
        completeInt(0, cb);
      }).toJS,
    );

    // InstanceBuffer
    export('_Engine_getMaxAutomaticInstances', ((int engine) => 256).toJS);
    export('_InstanceBuffer_getInstanceCount', ((int ptr) => 16).toJS);
    export(
      '_InstanceBuffer_setLocalTransformsJobThread',
      ((int jt, int buf, int ptr, int count, int offset, int reqId, int cb) {
        capturedInstanceTransforms.add(heap.buffer.asFloat32List(ptr, count * 16).toList());
        completeVoid(reqId, cb);
      }).toJS,
    );
    export('_InstanceBufferBuilder_create', ((int count) => 60).toJS);
    export('_InstanceBufferBuilder_destroy', ((int b) {}).toJS);
    export(
      '_InstanceBufferBuilder_localTransforms',
      ((int b, int ptr, int count, int offset) {
        capturedInstanceTransforms.add(heap.buffer.asFloat32List(ptr, count * 16).toList());
      }).toJS,
    );
    export('_InstanceBufferBuilder_buildJobThread', ((int jt, int b, int engine, int cb) => completeInt(61, cb)).toJS);

    // createGeometry
    export('_VertexBufferBuilder_create', (() => 70).toJS);
    export('_VertexBufferBuilder_vertexCount', ((int b, int c) {}).toJS);
    export('_VertexBufferBuilder_bufferCount', ((int b, int c) {}).toJS);
    export('_VertexBufferBuilder_attribute', ((int b, int a, int idx, int t, int o, int s) {}).toJS);
    export('_VertexBufferBuilder_normalized', ((int b, int a, bool n) {}).toJS);
    export(
      '_VertexBufferBuilder_getStorageMode',
      ((int b) => TVertexBufferStorageMode.VERTEX_BUFFER_STORAGE_MODE_DIRECT).toJS,
    );
    export('_VertexBufferBuilder_buildJobThread', ((int jt, int b, int engine, int cb) => completeInt(71, cb)).toJS);
    export('_VertexBufferBuilder_destroy', ((int b) {}).toJS);
    export(
      '_VertexBuffer_setBufferAtJobThread',
      ((int jt, int engine, int vb, int idx, int data, int size, int offset, int reqId, int cb) {
        completeVoid(reqId, cb);
      }).toJS,
    );
    export('_IndexBufferBuilder_create', (() => 72).toJS);
    export('_IndexBufferBuilder_indexCount', ((int b, int c) {}).toJS);
    export('_IndexBufferBuilder_bufferType', ((int b, int t) {}).toJS);
    export('_IndexBufferBuilder_buildJobThread', ((int jt, int b, int engine, int cb) => completeInt(73, cb)).toJS);
    export('_IndexBufferBuilder_destroy', ((int b) {}).toJS);
    export(
      '_IndexBuffer_setBufferJobThread',
      ((int jt, int engine, int ib, int data, int size, int offset, int reqId, int cb) {
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_SceneAsset_createFromBuffersJobThread',
      ((int jt, int eng, int vb, int ib, int misPtr, int miCount, int prim, int mode, int aabbPtr, int cb) {
        capturedMaterialHandles
          ..clear()
          ..addAll(heap.buffer.asInt32List(misPtr, miCount));
        capturedAabb
          ..clear()
          ..addAll(heap.buffer.asFloat32List(aabbPtr, 6));
        completeInt(74, cb);
      }).toJS,
    );

    // LightManager
    export(
      '_LightManager_getPosition',
      ((int outPtr, int lm, int e) => heap.buffer.asFloat64List(outPtr, 3).setAll(0, [1.0, 2.0, 3.0])).toJS,
    );
    export(
      '_LightManager_getDirection',
      ((int outPtr, int lm, int e) => heap.buffer.asFloat64List(outPtr, 3).setAll(0, [0.0, -1.0, 0.0])).toJS,
    );
    export(
      '_LightManager_getColor',
      ((int outPtr, int lm, int e) => heap.buffer.asFloat64List(outPtr, 3).setAll(0, [0.25, 0.5, 0.75])).toJS,
    );
    export(
      '_LightManager_setShadowOptionsJobThread',
      ((int jt, int lm, int e, int optsPtr, int reqId, int cb) {
        capturedShadowMapSize = heapData.getInt32(optsPtr, Endian.little);
        capturedShadowSplit = heapData.getFloat32(optsPtr + 8, Endian.little);
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_LightManager_getShadowOptions',
      ((int outPtr, int lm, int e) {
        heap.fillRange(outPtr, outPtr + sizeOf<TShadowOptions>(), 0);
        heapData.setInt32(outPtr, 2048, Endian.little); // mapSize
        heapData.setInt8(outPtr + 4, 2); // shadowCascades
        heapData.setFloat32(outPtr + 8, 0.35, Endian.little); // cascadeSplitPositions[0]
      }).toJS,
    );
    export(
      '_LightManager_computeUniformSplits',
      ((int ptr, int cascades) => heap.buffer.asFloat32List(ptr, cascades - 1).setAll(0, [0.33, 0.66])).toJS,
    );
    export(
      '_LightManager_computeLogSplits',
      ((int ptr, int cascades, double near, double far) => heap.buffer.asFloat32List(ptr, cascades - 1).setAll(0, [
        0.1,
        0.4,
      ])).toJS,
    );
    export(
      '_LightManager_computePracticalSplits',
      ((int ptr, int cascades, double near, double far, double lambda) =>
              heap.buffer.asFloat32List(ptr, cascades - 1).setAll(0, [0.2, 0.5]))
          .toJS,
    );

    // TransformManager
    export(
      '_TransformManager_transformToUnitCube',
      ((int tm, int e, int aabbPtr) {
        capturedAabb
          ..clear()
          ..addAll(heap.buffer.asFloat32List(aabbPtr, 6));
        return 1;
      }).toJS,
    );
    export('_TransformManager_getChildCount', ((int tm, int p) => 3).toJS);
    export(
      '_TransformManager_getChildren',
      ((int tm, int p, int ptr, int count) => heap.buffer.asInt32List(ptr, count).setAll(0, [11, 22, 33])).toJS,
    );

    // Camera
    export(
      '_Camera_getFrustum',
      ((int cam, int ptr) {
        final out = heap.buffer.asFloat64List(ptr, 24);
        for (var i = 0; i < 6; i++) {
          out[i * 4 + 0] = 0.0;
          out[i * 4 + 1] = 1.0;
          out[i * 4 + 2] = 0.0;
          out[i * 4 + 3] = (i + 1).toDouble();
        }
      }).toJS,
    );
    export(
      '_Camera_getViewMatrixInto',
      ((int cam, int ptr) {
        final out = heap.buffer.asFloat64List(ptr, 16);
        out.fillRange(0, 16, 0.0);
        out[0] = out[5] = out[10] = out[15] = 1.0;
      }).toJS,
    );

    // DebugRegistry
    export(
      '_DebugRegistry_hasProperty',
      ((int reg, int namePtr) {
        if (throwOnHasProperty) throw StateError('simulated native failure');
        capturedDebugPropertyName = readCString(namePtr);
        return 1;
      }).toJS,
    );
    export(
      '_DebugRegistry_setProperty_bool',
      ((int reg, int namePtr, bool val) {
        capturedDebugPropertyName = readCString(namePtr);
        return 1;
      }).toJS,
    );
    export(
      '_DebugRegistry_getProperty_bool',
      ((int reg, int namePtr, int outPtr) {
        capturedDebugPropertyName = readCString(namePtr);
        // Native bool* writes only 1 byte; leave adjacent bytes untouched (0xdd
        // from prior stackRestore poisoning) to catch over-wide reads.
        heapData.setUint8(outPtr, 1);
        return 1;
      }).toJS,
    );
    export(
      '_DebugRegistry_getProperty_int',
      ((int reg, int namePtr, int outPtr) {
        capturedDebugPropertyName = readCString(namePtr);
        heapData.setInt32(outPtr, 42, Endian.little);
        return 1;
      }).toJS,
    );
    export(
      '_DebugRegistry_getProperty_float',
      ((int reg, int namePtr, int outPtr) {
        capturedDebugPropertyName = readCString(namePtr);
        heapData.setFloat32(outPtr, 3.5, Endian.little);
        return 1;
      }).toJS,
    );

    // View
    export(
      '_View_getViewport',
      ((int outPtr, int view) {
        heap.buffer.asInt32List(outPtr, 4).setAll(0, [10, 20, 640, 480]);
      }).toJS,
    );
    export(
      '_View_setMultiSampleAntiAliasingOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        final options = js.TMultiSampleAntiAliasingOptions(js.Pointer.fromAddress(optsPtr));
        expect(heapData.getUint8(optsPtr), anyOf(0, 1));
        capturedMsaaSamples = options.sampleCount;
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getMultiSampleAntiAliasingOptions',
      ((int outPtr, int view) {
        final options = js.TMultiSampleAntiAliasingOptions(js.Pointer.fromAddress(outPtr));
        options.enabled = true;
        options.sampleCount = 4;
        options.customResolve = true;
      }).toJS,
    );
    export(
      '_View_setTemporalAntiAliasingOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        final options = js.TTemporalAntiAliasingOptions(js.Pointer.fromAddress(optsPtr));
        capturedTaaFeedback = options.feedback;
        capturedTaaUpscaling = options.upscaling;
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getTemporalAntiAliasingOptions',
      ((int outPtr, int view) {
        heap.fillRange(outPtr, outPtr + sizeOf<TTemporalAntiAliasingOptions>(), 0);
        final options = js.TTemporalAntiAliasingOptions(js.Pointer.fromAddress(outPtr));
        options.feedback = 0.25;
        options.upscaling = 1.5;
        options.enabled = true;
        options.exactLanczosSupport = true;
      }).toJS,
    );
    export(
      '_View_setBloomOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        capturedBloomStrength = heapData.getFloat32(optsPtr + 8, Endian.little);
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_setFogOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        capturedFogDistance = heapData.getFloat32(optsPtr, Endian.little);
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getFogOptions',
      ((int outPtr, int view) {
        heap.fillRange(outPtr, outPtr + sizeOf<TFogOptions>(), 0);
        heapData.setFloat32(outPtr, 12.5, Endian.little);
      }).toJS,
    );
    export(
      '_View_setAmbientOcclusionOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        final options = js.TAmbientOcclusionOptions(js.Pointer.fromAddress(optsPtr));
        capturedAoRadius = options.radius;
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getAmbientOcclusionOptions',
      ((int outPtr, int view) {
        heap.fillRange(outPtr, outPtr + sizeOf<TAmbientOcclusionOptions>(), 0);
        final options = js.TAmbientOcclusionOptions(js.Pointer.fromAddress(outPtr));
        options.radius = 0.75;
      }).toJS,
    );
    export(
      '_View_setSoftShadowOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        capturedSoftShadowPenumbra = heapData.getFloat32(optsPtr, Endian.little);
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getSoftShadowOptions',
      ((int outPtr, int view) {
        heap.buffer.asFloat32List(outPtr, 4).setAll(0, [1.5, 2.0, 3.0, 4.0]);
      }).toJS,
    );
    export(
      '_View_setVsmShadowOptionsJobThread',
      ((int jt, int view, int optsPtr, int reqId, int cb) {
        capturedVsmAnisotropy = heapData.getInt8(optsPtr);
        completeVoid(reqId, cb);
      }).toJS,
    );
    export(
      '_View_getVsmShadowOptions',
      ((int outPtr, int view) {
        heap.fillRange(outPtr, outPtr + sizeOf<TVsmShadowOptions>(), 0);
        heapData.setInt8(outPtr, 8);
      }).toJS,
    );
    export(
      '_View_setNameJobThread',
      ((int jt, int view, int namePtr, int reqId, int cb) {
        // Simulates View_setNameJobThread capturing the raw pointer and reading
        // it when the job actually runs (on completion).
        void runJob() {
          capturedViewName = readCString(namePtr);
          callbacks[cb]!.callAsFunction(null, reqId.toJS);
        }

        if (deferCallbacks) {
          pendingCompletions.add(runJob);
        } else {
          scheduleMicrotask(runJob);
        }
      }).toJS,
    );

    // Ktx1Bundle / Asset / IndirectLight / Texture / Image / Ktx2 / Material / TransformPipeline
    export(
      '_Ktx1Bundle_getSphericalHarmonics',
      ((int bundle, int outPtr) {
        final out = heap.buffer.asFloat32List(outPtr, 27);
        for (var i = 0; i < 27; i++) {
          out[i] = i * 0.5;
        }
      }).toJS,
    );
    export('_SceneAsset_getBoneCount', ((int asset, int skin) => 3).toJS);
    export(
      '_SceneAsset_getBones',
      ((int asset, int skin, int outPtr) => heap.buffer.asInt32List(outPtr, 3).setAll(0, [101, 102, 103])).toJS,
    );
    export('_SceneAsset_getChildEntityCount', ((int asset) => 2).toJS);
    export(
      '_SceneAsset_getChildEntities',
      ((int asset, int outPtr) => heap.buffer.asInt32List(outPtr, 2).setAll(0, [201, 202])).toJS,
    );
    export(
      '_Engine_buildIndirectLightFromIrradianceHarmonicsJobThread',
      ((int jt, int eng, int refl, int ptr, double intensity, int cb) {
        capturedHarmonics = heap.buffer.asFloat32List(ptr, 27).toList();
        completeInt(80, cb);
      }).toJS,
    );
    export(
      '_IndirectLight_setRotation',
      ((int il, int ptr) {
        capturedRotation = heap.buffer.asFloat64List(ptr, 9).toList();
      }).toJS,
    );
    export(
      '_Texture_setImageJobThread',
      ((
            int jt,
            int eng,
            int tex,
            int lvl,
            int ptr,
            int size,
            int x,
            int y,
            int z,
            int w,
            int h,
            int d,
            int fmt,
            int type,
            int requestId,
            int cb,
          ) {
            capturedImageLen = size;
            void fire() => callbacks[cb]!.callAsFunction(null, requestId.toJS, 1.toJS);
            if (deferCallbacks) {
              pendingCompletions.add(fire);
            } else {
              scheduleMicrotask(fire);
            }
          })
          .toJS,
    );
    export(
      '_Image_decodeJobThread',
      ((int jt, int ptr, int len, int namePtr, bool alpha, bool srgb, int cb) {
        capturedImageLen = len;
        capturedDebugPropertyName = readCString(namePtr);
        completeInt(81, cb);
      }).toJS,
    );
    export(
      '_Ktx2Reader_createTextureJobThread',
      ((int jt, int eng, int ptr, int len, int cb) {
        capturedKtx2Len = len;
        completeInt(82, cb);
      }).toJS,
    );
    export(
      '_MaterialInstance_setParameterFloat3Array',
      ((int mi, int namePtr, int dataPtr, int count) {
        capturedDebugPropertyName = readCString(namePtr);
        capturedFloat3Len = count;
      }).toJS,
    );
    export(
      '_MaterialInstance_setParameterMat3',
      ((int mi, int namePtr, int dataPtr) {
        capturedDebugPropertyName = readCString(namePtr);
        capturedRotation = heap.buffer.asFloat64List(dataPtr, 9).toList();
      }).toJS,
    );

    js.NativeLibrary.instance = module as js.NativeLibrary;
    app = _TestApp();
    // Prime the lazily initialized shared callbacks before taking the baseline.
    await withVoidCallback((id, cb) {
      callbacks[cb.address]!.callAsFunction(null, id.toJS);
    });
    await withBoolCallback((id, cb) {
      callbacks[cb.address]!.callAsFunction(null, id.toJS, 1.toJS);
    });
    permanentCallbacks = Set<int>.of(callbacks.keys);
  });

  setUp(() {
    expect(allocations, isEmpty);
    expect(callbacks.keys.toSet(), permanentCallbacks);
    expect(stackPtr, initialStackTop);
    nextHeapAddr = 64;
    deferCallbacks = false;
    pendingCompletions.clear();
    capturedBones.clear();
    capturedMorphWeights.clear();
    capturedInstanceTransforms.clear();
    capturedMaterialHandles.clear();
    capturedAabb.clear();
    capturedViewName = '';
    capturedDebugPropertyName = '';
    capturedHarmonics = [];
    capturedRotation = [];
    capturedImageLen = 0;
    capturedKtx2Len = 0;
    capturedFloat3Len = 0;
    throwOnHasProperty = false;
  });

  tearDown(() {
    flushPending();
    expect(stackPtr, initialStackTop, reason: 'Emscripten stack leaked');
    expect(allocations, isEmpty, reason: 'Wasm heap allocation leaked');
    expect(callbacks.keys.toSet(), permanentCallbacks, reason: 'Emscripten callback leaked');
  });

  test('setBonesFromMat4 and setBonesFromBone restore stack before await and survive concurrent calls', () async {
    final rm = FFIRenderableManager(Pointer<TRenderableManager>.fromAddress(10), app);
    deferCallbacks = true;

    final before = stackSave().address;
    final m1 = Matrix4.translationValues(1, 2, 3);
    final m2 = Matrix4.translationValues(4, 5, 6);
    final f1 = rm.setBonesFromMat4(1, [m1]);
    // Stack must already be restored synchronously before awaiting completion.
    expect(stackSave().address, before);
    final f2 = rm.setBonesFromMat4(2, [m2]);
    expect(stackSave().address, before);
    final f3 = rm.setBonesFromBone(3, [BoneData(translation: Vector3(7, 8, 9), rotation: Quaternion.identity())]);
    expect(stackSave().address, before);

    // Complete in reverse order to prove no interleaved stackRestore corruption.
    while (pendingCompletions.isNotEmpty) {
      pendingCompletions.removeLast()();
    }
    await Future.wait([f1, f2, f3]);

    expect(stackSave().address, before);
    expect(capturedBones[0][12], 1.0);
    expect(capturedBones[1][12], 4.0);
    expect(capturedBones[2][4], 7.0);
  });

  test('setMorphWeights restores stack before await across concurrent calls', () async {
    final rm = FFIRenderableManager(Pointer<TRenderableManager>.fromAddress(10), app);
    deferCallbacks = true;

    final before = stackSave().address;
    final f1 = rm.setMorphWeights(1, [0.25, 0.5]);
    expect(stackSave().address, before);
    final f2 = rm.setMorphWeights(2, [0.75, 1.0]);
    expect(stackSave().address, before);

    pendingCompletions.removeLast()();
    pendingCompletions.removeLast()();
    await Future.wait([f1, f2]);

    expect(stackSave().address, before);
    expect(capturedMorphWeights, [
      [0.25, 0.5],
      [0.75, 1.0],
    ]);
  });

  test('InstanceBuffer setLocalTransforms and createInstanceBuffer use zero stack and free heap', () async {
    final rm = FFIRenderableManager(Pointer<TRenderableManager>.fromAddress(10), app);
    final before = stackSave().address;

    final buf = await rm.createInstanceBuffer(2, localTransforms: [Matrix4.translationValues(2, 3, 4)]);
    expect(stackSave().address, before);
    expect(allocations, isEmpty);

    deferCallbacks = true;
    final f1 = buf.setLocalTransforms([Matrix4.translationValues(10, 20, 30)]);
    final f2 = buf.setLocalTransforms([Matrix4.translationValues(40, 50, 60)], offset: 1);
    expect(stackSave().address, before);
    expect(allocations, hasLength(2));
    flushPending();
    await Future.wait([f1, f2]);

    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedInstanceTransforms[0][12], 2.0);
    expect(capturedInstanceTransforms[1][12], 10.0);
    expect(capturedInstanceTransforms[2][12], 40.0);
  });

  test('createGeometry restores Aabb3 and material pointer list from stack', () async {
    final before = stackSave().address;
    final geometry = Geometry(
      Float32List.fromList([0, 0, 0, 2, 0, 0, 0, 4, 0]),
      Uint16List.fromList([0, 1, 2]),
      indexType: IndexType.USHORT,
      createDummyUvs: false,
      createDummyUvs1: false,
      createDummyColors: false,
    );
    final mi = FFIMaterialInstance(Pointer<TMaterialInstance>.fromAddress(99), app);

    await app.createGeometry(geometry, materialInstances: [mi]);

    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedMaterialHandles, [99]);
    expect(capturedAabb, [1.0, 2.0, 0.0, 1.0, 2.0, 0.0]);
  });

  test('RenderableManager AABB and RenderableBuilder preserve stack', () async {
    final rm = FFIRenderableManager(Pointer<TRenderableManager>.fromAddress(10), app);
    final before = stackSave().address;

    final aabb = rm.getAxisAlignedBoundingBox(1);
    expect(stackSave().address, before);
    expect(aabb.center, Vector3(1, 2, 3));

    final bb = rm.getBoundingBox(1);
    expect(stackSave().address, before);
    expect(bb.center, Vector3(10, 20, 30));

    await rm.setAxisAlignedBoundingBox(1, Aabb3.minMax(Vector3(-1, -2, -3), Vector3(1, 2, 3)));
    expect(stackSave().address, before);
    expect(capturedAabb, [0.0, 0.0, 0.0, 1.0, 2.0, 3.0]);

    final builder = rm.createBuilder(1);
    builder.boundingBox(Aabb3.minMax(Vector3(0, 0, 0), Vector3(4, 6, 8)));
    expect(stackSave().address, before);
    expect(capturedAabb, [2.0, 3.0, 4.0, 2.0, 3.0, 4.0]);

    builder.boneIndicesAndWeights(0, [
      Float32List.fromList([1.0, 0.5]),
    ], 1);
    expect(stackSave().address, before);
    expect(capturedBones.last, [1.0, 0.5]);

    builder.skinning(1, [Matrix4.identity()]);
    expect(await builder.build(1), isTrue);
    expect(stackSave().address, before);
  });

  test('LightManager getters, shadow options, and cascade splits preserve stack and survive poisoning', () async {
    final lm = FFILightManager(Pointer<TLightManager>.fromAddress(9), app);
    final before = stackSave().address;

    expect(lm.getPosition(1), [1.0, 2.0, 3.0]);
    expect(stackSave().address, before);

    expect(lm.getDirection(1), [0.0, -1.0, 0.0]);
    expect(stackSave().address, before);

    expect(lm.getColor(1), [0.25, 0.5, 0.75]);
    expect(stackSave().address, before);

    await lm.setShadowOptions(1, ShadowOptions(mapSize: 1024, shadowCascades: 2, cascadeSplitPositions: [0.5]));
    expect(stackSave().address, before);
    expect(capturedShadowMapSize, 1024);
    expect(capturedShadowSplit, closeTo(0.5, 1e-6));

    final shadowOpts = lm.getShadowOptions(1);
    expect(stackSave().address, before);
    expect(shadowOpts.mapSize, 2048);
    expect(shadowOpts.shadowCascades, 2);
    expect(shadowOpts.cascadeSplitPositions.single, closeTo(0.35, 1e-5));

    final uniform = lm.computeUniformSplits(3);
    expect(stackSave().address, before);
    expect(uniform[0], closeTo(0.33, 1e-5));
    expect(uniform[1], closeTo(0.66, 1e-5));

    final logSplits = lm.computeLogSplits(3, 0.1, 100.0);
    expect(stackSave().address, before);
    expect(logSplits[0], closeTo(0.1, 1e-5));
    expect(logSplits[1], closeTo(0.4, 1e-5));

    final practical = lm.computePracticalSplits(3, 0.1, 100.0, 0.5);
    expect(stackSave().address, before);
    expect(practical[0], closeTo(0.2, 1e-5));
    expect(practical[1], closeTo(0.5, 1e-5));
  });

  test('TransformManager, Camera.getFrustum, and DebugRegistry preserve stack and copy output', () async {
    final tm = FFITransformManager(Pointer<TTransformManager>.fromAddress(4), app);
    final cam = FFICamera(Pointer<TCamera>.fromAddress(20), app);
    final debug = FFIDebugRegistry(Pointer<TDebugRegistry>.fromAddress(21));
    final before = stackSave().address;

    expect(tm.transformToUnitCube(1, Aabb3.minMax(Vector3(-2, -2, -2), Vector3(2, 2, 2))), isTrue);
    expect(stackSave().address, before);

    expect(tm.getChildren(1), [11, 22, 33]);
    expect(stackSave().address, before);

    final frustum = await cam.getFrustum();
    expect(stackSave().address, before);
    expect(frustum.plane0.normal.y, closeTo(1.0, 1e-6));
    expect(frustum.plane0.constant, closeTo(1.0, 1e-6));
    expect(frustum.plane5.constant, closeTo(6.0, 1e-6));

    expect(debug.hasProperty('d.shadow'), isTrue);
    expect(capturedDebugPropertyName, 'd.shadow');
    expect(stackSave().address, before);

    expect(debug.setPropertyBool('d.flag', true), isTrue);
    expect(stackSave().address, before);

    expect(debug.getPropertyBool('d.bool'), isTrue);
    expect(stackSave().address, before);

    expect(debug.getPropertyInt('d.int'), 42);
    expect(stackSave().address, before);

    expect(debug.getPropertyFloat('d.float'), closeTo(3.5, 1e-6));
    expect(stackSave().address, before);

    // Exception inside stack scope still restores the stack pointer.
    throwOnHasProperty = true;
    expect(() => debug.hasProperty('d.boom'), throwsStateError);
    expect(stackSave().address, before);
  });

  test('View getters, options setters, and setName preserve stack and heap', () async {
    final view = FFIView(Pointer<TView>.fromAddress(30), app);
    final before = stackSave().address;

    final vp = await view.getViewport();
    expect(stackSave().address, before);
    expect((vp.left, vp.bottom, vp.width, vp.height), (10, 20, 640, 480));

    await view.setMultiSampleAntiAliasingOptions(const MultiSampleAntiAliasingOptions(sampleCount: 4));
    expect(stackSave().address, before);
    expect(capturedMsaaSamples, 4);
    final msaa = view.getMultiSampleAntiAliasingOptions();
    expect(msaa.enabled, isTrue);
    expect(msaa.sampleCount, 4);
    expect(msaa.customResolve, isTrue);
    expect(stackSave().address, before);

    await view.setTemporalAntiAliasingOptions(const TemporalAntiAliasingOptions(feedback: 0.125, upscaling: 1.25));
    expect(stackSave().address, before);
    expect(capturedTaaFeedback, closeTo(0.125, 1e-6));
    expect(capturedTaaUpscaling, closeTo(1.25, 1e-6));
    final taa = view.getTemporalAntiAliasingOptions();
    expect(taa.feedback, closeTo(0.25, 1e-6));
    expect(taa.upscaling, closeTo(1.5, 1e-6));
    expect(taa.enabled, isTrue);
    expect(taa.exactLanczosSupport, isTrue);
    expect(stackSave().address, before);

    await view.setBloomOptions(BloomOptions(strength: 0.75));
    expect(stackSave().address, before);
    expect(capturedBloomStrength, closeTo(0.75, 1e-6));

    await view.setFogOptions(FogOptions(distance: 25.0));
    expect(stackSave().address, before);
    expect(capturedFogDistance, closeTo(25.0, 1e-6));
    expect(view.getFogOptions().distance, closeTo(12.5, 1e-6));
    expect(stackSave().address, before);

    await view.setAmbientOcclusionOptions(AmbientOcclusionOptions(radius: 0.5));
    expect(stackSave().address, before);
    expect(capturedAoRadius, closeTo(0.5, 1e-6));
    expect(view.getAmbientOcclusionOptions().radius, closeTo(0.75, 1e-6));
    expect(stackSave().address, before);

    await view.setSoftShadowOptions(const SoftShadowOptions(penumbraScale: 2.5));
    expect(stackSave().address, before);
    expect(capturedSoftShadowPenumbra, closeTo(2.5, 1e-6));
    expect(view.getSoftShadowOptions().penumbraScale, closeTo(1.5, 1e-6));
    expect(stackSave().address, before);

    await view.setVsmShadowOptions(const VsmShadowOptions(anisotropy: 4));
    expect(stackSave().address, before);
    expect(capturedVsmAnisotropy, 4);
    expect(view.getVsmShadowOptions().anisotropy, 8);
    expect(stackSave().address, before);

    // View_setNameJobThread reads the C string asynchronously on the job thread,
    // so it must keep a heap copy alive until completion without touching stack.
    deferCallbacks = true;
    final rename = view.setName('main-view');
    // _serializeNameOperation chains on Future.value().then(...), so allow the
    // serialized callback to start and submit View_setNameJobThread.
    await Future<void>.delayed(Duration.zero);
    expect(stackSave().address, before);
    expect(allocations, hasLength(1));
    flushPending();
    await rename;
    expect(capturedViewName, 'main-view');
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
  });

  test('Ktx1Bundle, Asset, IndirectLight, Texture, Material, Image, and Ktx2 preserve stack and heap', () async {
    final before = stackSave().address;

    final bundle = FFIKtx1Bundle(Pointer<TKtx1Bundle>.fromAddress(40), app);
    final sh = bundle.getSphericalHarmonics();
    expect(stackSave().address, before);
    expect(sh.length, 27);
    expect(sh[10], closeTo(5.0, 1e-6));

    final asset = FFIAsset(Pointer<TSceneAsset>.fromAddress(41), app: app);
    expect(await asset.getChildEntities(), [201, 202]);
    expect(stackSave().address, before);
    expect(await asset.getBones(), [101, 102, 103]);
    expect(stackSave().address, before);

    final harmonics = Float32List.fromList(List.generate(27, (i) => i.toDouble()));
    final il = await FFIIndirectLight.fromIrradianceHarmonics(app, harmonics);
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedHarmonics[26], 26.0);

    await il.rotate(Matrix3.identity());
    expect(stackSave().address, before);
    expect(capturedRotation[0], 1.0);

    final tex = FFITexture(Pointer<TEngine>.fromAddress(1), Pointer<TTexture>.fromAddress(42), app);
    await tex.setImage(0, Uint8List(64), 4, 4, PixelDataFormat.RGBA, PixelDataType.UBYTE);
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedImageLen, 64);

    await app.decodeImage(Uint8List(128), name: 'tex.png');
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedImageLen, 128);
    expect(capturedDebugPropertyName, 'tex.png');

    await app.loadKtx2(Uint8List(256));
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedKtx2Len, 256);

    final mi = FFIMaterialInstance(Pointer<TMaterialInstance>.fromAddress(43), app);
    await mi.setParameterFloat3Array('pts', [Vector3(1, 2, 3), Vector3(4, 5, 6)]);
    expect(stackSave().address, before);
    expect(allocations, isEmpty);
    expect(capturedDebugPropertyName, 'pts');
    expect(capturedFloat3Len, 6);

    await mi.setParameterMat3('rot', Matrix3.identity());
    expect(stackSave().address, before);
    expect(capturedDebugPropertyName, 'rot');
    expect(capturedRotation[0], 1.0);
  });
}
