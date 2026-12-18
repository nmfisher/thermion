import '../../../bindings/bindings.dart' as bindings;
import 'package:thermion_dart/thermion_dart.dart';

/// Copies column-major [Matrix4] transforms into FFI storage (16 floats each),
/// on the Emscripten heap on web as setBonesFromMat4 does; web callers must
/// free the result once the native side has copied it.
Float32List instanceTransformsToFfi(List<Matrix4> transforms) {
  final floats = makeFloat32List(transforms.length * 16);
  for (var i = 0; i < transforms.length; i++) {
    final storage = transforms[i].storage;
    for (var j = 0; j < 16; j++) {
      floats[i * 16 + j] = storage[j];
    }
  }
  return floats;
}

class FFIInstanceBuffer extends InstanceBuffer {
  final bindings.Pointer<bindings.TInstanceBuffer> _ptr;
  final bindings.Pointer<bindings.TEngine> _engine;
  final bindings.Pointer<bindings.TJobThread> _jobThreadHandle;

  FFIInstanceBuffer(this._ptr, this._engine, this._jobThreadHandle);

  bindings.Pointer<bindings.TInstanceBuffer> getNativeHandle() => _ptr;

  bool isOwnedBy(bindings.Pointer<bindings.TEngine> engine) => _engine == engine;

  @override
  int get instanceCount => bindings.InstanceBuffer_getInstanceCount(_ptr);

  @override
  Future<void> setLocalTransforms(List<Matrix4> transforms, {int offset = 0}) async {
    // The native call only logs (and clamps) an out-of-range write, and a
    // negative offset would wrap to a huge size_t there; reject both here.
    if (offset < 0) {
      throw ArgumentError.value(offset, 'offset', 'must not be negative');
    }
    if (offset + transforms.length > instanceCount) {
      throw ArgumentError(
        'offset $offset + ${transforms.length} transforms exceeds the instance count ($instanceCount)',
      );
    }
    if (transforms.isEmpty) {
      return;
    }
    final transformsPtr = instanceTransformsToFfi(transforms);
    try {
      await withVoidCallback((requestId, cb) {
        bindings.InstanceBuffer_setLocalTransformsJobThread(
          _jobThreadHandle,
          _ptr,
          transformsPtr.address,
          transforms.length,
          offset,
          requestId,
          cb,
        );
      });
    } finally {
      if (FILAMENT_WASM) {
        transformsPtr.free();
      }
    }
  }

  @override
  Future<void> destroy() async {
    await withVoidCallback((requestId, cb) {
      bindings.Engine_destroyInstanceBufferJobThread(_jobThreadHandle, _engine, _ptr, requestId, cb);
    });
  }
}
