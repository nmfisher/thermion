import 'ffi_filament_app.dart';
import 'dart:async';
import 'package:thermion_dart/src/bindings/heap_buffer.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_vertex_buffer.dart';
import 'package:thermion_dart/thermion_dart.dart';

/// Cached parameter schema for a single native `filament::Material`.
class MaterialParameterSchema {
  MaterialParameterSchema({required this.name, required this.parameters})
    : byName = {for (final p in parameters) p.name: p};

  final String name;
  final List<MaterialParameterInfo> parameters;
  final Map<String, MaterialParameterInfo> byName;

  /// `(parameterName, setterKind)` pairs already validated against [byName].
  final Set<(String, MaterialParameterSetterKind)> validated = {};
}

enum MaterialParameterSetterKind {
  float('float', MaterialParameterType.float),
  float2('float2', MaterialParameterType.float2),
  float3('float3', MaterialParameterType.float3),
  float3Array('float3[]', MaterialParameterType.float3),
  float4('float4', MaterialParameterType.float4),
  integer('int', MaterialParameterType.integer),
  boolean('bool', MaterialParameterType.boolean),
  mat3('mat3', MaterialParameterType.mat3),
  mat4('mat4', MaterialParameterType.mat4),
  texture('sampler', null);

  const MaterialParameterSetterKind(this.displayName, this.uniformType);

  final String displayName;
  final MaterialParameterType? uniformType;
}

/// Allocates [name] as a native UTF-8 string for the duration of one
/// synchronous native call, then releases it (free on native, stackRestore on
/// wasm, where toNativeUtf8 is a stack allocation). [body] must be synchronous
/// and must not retain the pointer.
R _withParameterName<R>(String name, R Function(Pointer<Char> ptr) body) {
  late Pointer stackPtr;
  if (FILAMENT_WASM) {
    stackPtr = stackSave();
  }
  final ptr = name.toNativeUtf8().cast<Char>();
  try {
    return body(ptr);
  } finally {
    if (FILAMENT_WASM) {
      stackRestore(stackPtr);
    } else {
      free(ptr);
    }
  }
}

class FFIMaterial extends Material<Pointer<TMaterial>> {
  final Pointer<TMaterial> pointer;

  final FilamentApp _app;

  final BuiltInMaterial? builtIn;

  FFIMaterial(this.pointer, this._app, {this.builtIn});

  @override
  Future<MaterialInstance> createInstance() async {
    var ptr = await withPointerCallback<TMaterialInstance>((cb) {
      Material_createInstanceJobThread((_app as FFIFilamentApp).jobThreadHandle, pointer, cb);
    });
    final instance = FFIMaterialInstance(ptr, _app);
    switch (builtIn) {
      case BuiltInMaterial.unlitFallback:
        // Same default as the gltfio ubershader's unlit variant
        // (UbershaderProvider starts baseColorFactor at opaque white).
        // A .mat uniform parameter is zero-initialised, so an instance
        // handed out untouched would otherwise render transparent black
        // instead of white (hook/materials/unlit_fallback.mat).
        await instance.setParameterFloat4('baseColorFactor', 1, 1, 1, 1);
      case BuiltInMaterial.normalColor:
        await instance.setParameterFloat('opacity', 1.0);
      case BuiltInMaterial.sharpEdge:
        await instance.setParameterFloat4('edgeColor', 1, 1, 1, 1);
        await instance.setParameterFloat4('baseColor', 0.1, 0.1, 0.1, 1);
        await instance.setParameterFloat('edgeWidth', 1);
      default:
        break;
    }
    return instance;
  }

  @override
  Future<void> compile({
    CompilerPriorityQueue priority = CompilerPriorityQueue.low,
    Set<UserVariantFilterBit> variants = UserVariantFilterBit.all,
  }) {
    // The job-thread wrapper flushes the engine after issuing the compile, and
    // Filament posts the completion back to Dart when the last variant links.
    return withVoidCallback((requestId, cb) {
      Material_compileJobThread(
        (_app as FFIFilamentApp).jobThreadHandle,
        _app.engine,
        pointer,
        priority.toFFI(),
        UserVariantFilterBit.maskOf(variants),
        requestId,
        cb,
      );
    });
  }

  Future destroy() async {
    (_app as FFIFilamentApp).evictMaterialParameterSchema(pointer);
    await withVoidCallback((requestId, cb) {
      Engine_destroyMaterialJobThread(_app.jobThreadHandle, _app.engine, pointer, requestId, cb);
    });
  }

  @override
  Future<String> getName() async {
    return (_app as FFIFilamentApp).getMaterialParameterSchema(pointer).name;
  }

  @override
  Future<List<MaterialParameterInfo>> getParameters() async {
    return (_app as FFIFilamentApp).getMaterialParameterSchema(pointer).parameters;
  }

  @override
  Future<bool> hasParameter(String propertyName) async {
    return _withParameterName(propertyName, (ptr) => Material_hasParameter(pointer, ptr));
  }

  @override
  Future<BlendingMode> getBlendingMode() async {
    return BlendingMode.values[Material_getBlendingMode(pointer)];
  }

  @override
  Pointer<TMaterial> getNativeHandle() {
    return pointer;
  }
}

class FFIMaterialInstance extends MaterialInstance<Pointer<TMaterialInstance>> {
  final Pointer<TMaterialInstance> pointer;

  final FilamentApp _app;

  Pointer<TMaterial>? _cachedMaterialPtr;

  FFIMaterialInstance(this.pointer, this._app) {
    if (pointer == nullptr) {
      throw Exception("MaterialInstance not found");
    }
  }

  void _validateParameter(String name, MaterialParameterSetterKind setter, {int? arrayLength}) {
    final ffiApp = _app as FFIFilamentApp;
    if (!ffiApp.validateMaterialParameters) {
      return;
    }
    final materialPtr = _cachedMaterialPtr ??= MaterialInstance_getMaterial(pointer);
    if (materialPtr == nullptr) {
      return;
    }
    final schema = ffiApp.getMaterialParameterSchema(materialPtr);
    final key = (name, setter);
    if (schema.validated.contains(key)) {
      if (arrayLength != null) {
        _validateArrayLength(schema, schema.byName[name]!, arrayLength);
      }
      return;
    }

    final param = schema.byName[name];
    if (param == null) {
      final known = schema.parameters.map((p) => p.name).toList()..sort();
      final hint = known.isEmpty ? ' (material declares no parameters)' : ' (available: ${known.join(', ')})';
      throw ArgumentError('Material "${schema.name}" has no parameter named "$name"$hint.');
    }

    final bool matches;
    if (setter == MaterialParameterSetterKind.texture) {
      matches = param.isSampler;
    } else {
      matches = !param.isSampler && !param.isSubpass && param.type == setter.uniformType;
    }
    if (!matches) {
      throw ArgumentError(
        'Material "${schema.name}" parameter "$name" expects ${param.typeDescription}, '
        'but ${setter.displayName} was supplied.',
      );
    }

    if (arrayLength != null) {
      _validateArrayLength(schema, param, arrayLength);
    }

    schema.validated.add(key);
  }

  static void _validateArrayLength(MaterialParameterSchema schema, MaterialParameterInfo param, int length) {
    if (length <= 0 || length > param.count) {
      throw ArgumentError(
        'Material "${schema.name}" parameter "${param.name}" expects 1 to ${param.count} elements, '
        'but received $length elements.',
      );
    }
  }

  Future setDoubleSided(bool doubleSided) async {
    MaterialInstance_setDoubleSided(this.pointer, doubleSided);
  }

  @override
  Future setDepthCullingEnabled(bool enabled) async {
    MaterialInstance_setDepthCulling(this.pointer, enabled);
  }

  @override
  Future setDepthWriteEnabled(bool enabled) async {
    MaterialInstance_setDepthWrite(this.pointer, enabled);
  }

  @override
  Future setParameterFloat(String name, double value) async {
    _validateParameter(name, MaterialParameterSetterKind.float);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterFloat(pointer, ptr, value));
  }

  @override
  Future setParameterFloat2(String name, double x, double y) async {
    _validateParameter(name, MaterialParameterSetterKind.float2);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterFloat2(pointer, ptr, x, y));
  }

  @override
  Future setParameterFloat3(String name, double x, double y, double z) async {
    _validateParameter(name, MaterialParameterSetterKind.float3);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterFloat3(pointer, ptr, x, y, z));
  }

  @override
  Future setParameterFloat3Array(String name, List<Vector3> array) async {
    _validateParameter(name, MaterialParameterSetterKind.float3Array, arrayLength: array.length);
    final data = Float64List(array.length * 3);
    int i = 0;
    for (final item in array) {
      data[i] = item.x;
      data[i + 1] = item.y;
      data[i + 2] = item.z;
      i += 3;
    }
    _withParameterName(
      name,
      (ptr) => MaterialInstance_setParameterFloat3Array(pointer, ptr, data.address, array.length * 3),
    );

    if (FILAMENT_WASM) {
      data.free();
    }
  }

  @override
  Future setParameterFloat4(String name, double x, double y, double z, double w) async {
    _validateParameter(name, MaterialParameterSetterKind.float4);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterFloat4(pointer, ptr, x, y, z, w));
  }

  @override
  Future setParameterInt(String name, int value) async {
    _validateParameter(name, MaterialParameterSetterKind.integer);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterInt(pointer, ptr, value));
  }

  @override
  Future setDepthFunc(SamplerCompareFunction depthFunc) async {
    MaterialInstance_setDepthFunc(pointer, depthFunc.index);
  }

  @override
  Future setStencilCompareFunction(SamplerCompareFunction func, [StencilFace face = StencilFace.FRONT_AND_BACK]) async {
    MaterialInstance_setStencilCompareFunction(pointer, func.index, face.toFFI());
  }

  @override
  Future setStencilOpDepthFail(StencilOperation op, [StencilFace face = StencilFace.FRONT_AND_BACK]) async {
    MaterialInstance_setStencilOpDepthFail(pointer, op.index, face.toFFI());
  }

  @override
  Future setStencilOpDepthStencilPass(StencilOperation op, [StencilFace face = StencilFace.FRONT_AND_BACK]) async {
    MaterialInstance_setStencilOpDepthStencilPass(pointer, op.index, face.toFFI());
  }

  @override
  Future setStencilOpStencilFail(StencilOperation op, [StencilFace face = StencilFace.FRONT_AND_BACK]) async {
    MaterialInstance_setStencilOpStencilFail(pointer, op.index, face.toFFI());
  }

  @override
  Future setStencilReferenceValue(int value, [StencilFace face = StencilFace.FRONT_AND_BACK]) async {
    MaterialInstance_setStencilReferenceValue(pointer, value, face.toFFI());
  }

  @override
  Future setStencilWriteEnabled(bool enabled) async {
    MaterialInstance_setStencilWrite(pointer, enabled);
  }

  @override
  Future setCullingMode(CullingMode cullingMode) async {
    MaterialInstance_setCullingMode(pointer, cullingMode.index);
    ;
  }

  @override
  Future<bool> isStencilWriteEnabled() async {
    return MaterialInstance_isStencilWriteEnabled(pointer);
  }

  @override
  Future<Set<VertexAttribute>> getRequiredAttributes() async {
    return vertexAttributesFromBitmask(MaterialInstance_getRequiredAttributes(pointer));
  }

  @override
  Future setStencilReadMask(int mask) async {
    MaterialInstance_setStencilReadMask(pointer, mask);
  }

  @override
  Future setStencilWriteMask(int mask) async {
    MaterialInstance_setStencilWriteMask(pointer, mask);
  }

  Future destroy() async {
    await withVoidCallback((requestId, cb) {
      Engine_destroyMaterialInstanceJobThread(
        (_app as FFIFilamentApp).jobThreadHandle,
        _app.engine,
        this.pointer,
        requestId,
        cb,
      );
    });
  }

  @override
  Future setTransparencyMode(TransparencyMode mode) async {
    MaterialInstance_setTransparencyMode(pointer, mode.index);
  }

  @override
  Future<TransparencyMode> getTransparencyMode() async {
    return TransparencyMode.values[MaterialInstance_getTransparencyMode(pointer)];
  }

  @override
  Future setParameterTexture(String name, covariant FFITexture texture, covariant FFITextureSampler sampler) async {
    _validateParameter(name, MaterialParameterSetterKind.texture);
    _withParameterName(
      name,
      (ptr) => MaterialInstance_setParameterTexture(pointer, ptr, texture.pointer, sampler.pointer),
    );
  }

  @override
  Future setParameterBool(String name, bool value) async {
    _validateParameter(name, MaterialParameterSetterKind.boolean);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterBool(pointer, ptr, value));
  }

  @override
  Future setParameterMat3(String name, Matrix3 matrix) async {
    _validateParameter(name, MaterialParameterSetterKind.mat3);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterMat3(pointer, ptr, matrix.storage.address));

    if (FILAMENT_WASM) {
      matrix.storage.free();
    }
  }

  @override
  Future setParameterMat4(String name, Matrix4 matrix) async {
    _validateParameter(name, MaterialParameterSetterKind.mat4);
    _withParameterName(name, (ptr) => MaterialInstance_setParameterMat4(pointer, ptr, matrix.storage.address));
  }

  @override
  Pointer<TMaterialInstance> getNativeHandle() {
    return pointer;
  }
}

extension TCompilerPriorityQueueExt on CompilerPriorityQueue {
  int toFFI() {
    return switch (this) {
      CompilerPriorityQueue.critical => TCompilerPriorityQueue.COMPILER_PRIORITY_CRITICAL,
      CompilerPriorityQueue.high => TCompilerPriorityQueue.COMPILER_PRIORITY_HIGH,
      CompilerPriorityQueue.low => TCompilerPriorityQueue.COMPILER_PRIORITY_LOW,
    };
  }
}

extension TStencilFaceExt on StencilFace {
  int toFFI() {
    return switch (this) {
      StencilFace.FRONT => TStencilFace.STENCIL_FACE_FRONT,
      StencilFace.BACK => TStencilFace.STENCIL_FACE_BACK,
      StencilFace.FRONT_AND_BACK => TStencilFace.STENCIL_FACE_FRONT_AND_BACK,
    };
  }
}

class FFIMaterialBuilder implements MaterialBuilder {
  final FFIFilamentApp _app;
  Pointer<TMaterialBuilder>? _ptr;
  Uint8List? _packageData;
  bool _disposed = false;

  FFIMaterialBuilder(this._app) : _ptr = MaterialBuilder_create();

  Pointer<TMaterialBuilder> get _activePtr {
    if (_disposed || _ptr == null || _ptr == nullptr) {
      throw StateError('MaterialBuilder has already been built or disposed.');
    }
    return _ptr!;
  }

  @override
  MaterialBuilder package(Uint8List data) {
    if (data.isEmpty) {
      throw const FormatException('Material package is empty.');
    }
    _activePtr;
    _packageData = data;
    return this;
  }

  @override
  MaterialBuilder shadowSamplingQuality(ShadowSamplingQuality quality) {
    MaterialBuilder_shadowSamplingQuality(_activePtr, quality.index);
    return this;
  }

  @override
  MaterialBuilder sphericalHarmonicsBandCount(int bandCount) {
    MaterialBuilder_sphericalHarmonicsBandCount(_activePtr, bandCount);
    return this;
  }

  @override
  MaterialBuilder uboBatching(UboBatchingMode mode) {
    MaterialBuilder_uboBatching(_activePtr, mode.index);
    return this;
  }

  @override
  MaterialBuilder constantBool(String name, bool value) {
    _withParameterName(name, (ptr) => MaterialBuilder_constantBool(_activePtr, ptr, value));
    return this;
  }

  @override
  MaterialBuilder constantInt(String name, int value) {
    _withParameterName(name, (ptr) => MaterialBuilder_constantInt(_activePtr, ptr, value));
    return this;
  }

  @override
  MaterialBuilder constantFloat(String name, double value) {
    _withParameterName(name, (ptr) => MaterialBuilder_constantFloat(_activePtr, ptr, value));
    return this;
  }

  @override
  Future<Material> build() async {
    // Take ownership of the native builder synchronously (before the first
    // await) so that dispose(), further configuration or a second build()
    // issued while this build is pending cannot touch or free the pointer
    // the queued job-thread task is still using.
    final ptr = _activePtr;
    final data = _packageData;
    _ptr = null;
    _packageData = null;
    _disposed = true;
    try {
      if (data == null || data.isEmpty) {
        throw StateError('MaterialBuilder.package() must be called before build().');
      }
      final materialPtr = await data.pass<Pointer<TMaterial>>((buffer) async {
        // Same preflight as FilamentApp.createMaterial so a stale or
        // malformed package fails with an actionable FormatException.
        final actualVersion = Material_getPackageVersion(buffer.address, buffer.length).toInt();
        if (actualVersion < 0) {
          throw const FormatException('Invalid material package chunk layout or version metadata.');
        }
        final expectedVersion = _app.materialVersion;
        if (actualVersion != expectedVersion) {
          throw FormatException(
            'Material format version $actualVersion is incompatible with expected '
            'version $expectedVersion. Recompile using matc from the same Filament release as this application.',
          );
        }
        MaterialBuilder_package(ptr, buffer.address.cast(), buffer.length);
        return withPointerCallback<TMaterial>((cb) {
          MaterialBuilder_buildJobThread(_app.jobThreadHandle, ptr, _app.engine, cb);
        });
      });
      if (materialPtr == nullptr) {
        throw StateError('Filament could not create the material.');
      }
      return FFIMaterial(materialPtr, _app);
    } finally {
      MaterialBuilder_destroy(ptr);
    }
  }

  @override
  void dispose() {
    if (!_disposed && _ptr != null && _ptr != nullptr) {
      MaterialBuilder_destroy(_ptr!);
      _ptr = null;
      _packageData = null;
      _disposed = true;
    }
  }
}
