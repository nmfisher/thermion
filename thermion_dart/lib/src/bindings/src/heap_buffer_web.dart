import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'package:ffigen_js/ffigen_js.dart';

extension type _Heap(NativeLibrary _) implements JSObject {
  external int _malloc(int bytes);
  external void _free(int address);
  external JSUint8Array get HEAPU8;
}

extension type _JSTypedArrayView(JSTypedArray _) implements JSObject {
  external JSArrayBuffer get buffer;
  external int get byteOffset;
  external int get byteLength;
}

@JS('Uint8Array')
extension type _JSUint8ArrayOps(JSUint8Array _) implements JSUint8Array {
  external factory _JSUint8ArrayOps.withLength(int length);
  external factory _JSUint8ArrayOps.view(JSArrayBuffer buffer, int byteOffset, int length);
  external void set(JSUint8Array source, [int offset]);
  external JSUint8Array subarray(int begin, int end);
}

/// Copies [source] into [heapBytes] at [destAddress] using a bulk JS typed-array
/// transfer matching [source]'s native element type.
///
/// Exposed for tests and transfer benchmarks; callers must ensure
/// `destAddress + source.lengthInBytes <= heapBytes.lengthInBytes`.
void copyTypedDataToJsHeap(TypedData source, JSUint8Array heapBytes, int destAddress) {
  final length = source.lengthInBytes;
  if (length == 0) return;

  // Stage through each typed list's own `.toJS` conversion so dart2wasm hits
  // its matching typed-array transfer fast path (and stays zero-copy when the
  // input is already JS-backed). Opaque byte buffers stay on the byte path so
  // arbitrary bit patterns are never interpreted as floats.
  final JSTypedArray jsSource = switch (source) {
    Uint8List v => v.toJS,
    Int8List v => v.toJS,
    Uint8ClampedList v => v.toJS,
    Uint16List v => v.toJS,
    Int16List v => v.toJS,
    Uint32List v => v.toJS,
    Int32List v => v.toJS,
    Float32List v => v.toJS,
    Float64List v => v.toJS,
    _ => source.buffer.asUint8List(source.offsetInBytes, length).toJS,
  };
  final view = _JSTypedArrayView(jsSource);
  final jsBytes = _JSUint8ArrayOps.view(view.buffer, view.byteOffset, view.byteLength);
  _JSUint8ArrayOps(heapBytes).set(jsBytes, destAddress);
}

/// Copies [dest.lengthInBytes] bytes from [heapBytes] at [srcAddress] into
/// [dest] using a bulk transfer matching [dest]'s element type.
///
/// Exposed for tests and transfer benchmarks; callers must ensure
/// `srcAddress + dest.lengthInBytes <= heapBytes.lengthInBytes`.
void copyJsHeapToTypedData(JSUint8Array heapBytes, int srcAddress, TypedData dest) {
  final length = dest.lengthInBytes;
  if (length == 0) return;

  final align = dest.elementSizeInBytes;
  final JSArrayBuffer buffer;
  final int byteOffset;
  if (align <= 1 || (srcAddress & (align - 1)) == 0) {
    final view = _JSTypedArrayView(heapBytes);
    buffer = view.buffer;
    byteOffset = view.byteOffset + srcAddress;
  } else {
    // Stage unaligned heap slices into an aligned JS buffer via TypedArray.set
    // before forming a multi-byte typed view.
    final staged = _JSUint8ArrayOps.withLength(length);
    staged.set(_JSUint8ArrayOps(heapBytes).subarray(srcAddress, srcAddress + length), 0);
    final view = _JSTypedArrayView(staged);
    buffer = view.buffer;
    byteOffset = view.byteOffset;
  }

  final dartBuffer = buffer.toDart;
  switch (dest) {
    case Uint8List v:
      v.setAll(0, dartBuffer.asUint8List(byteOffset, v.length));
    case Int8List v:
      v.setAll(0, dartBuffer.asInt8List(byteOffset, v.length));
    case Uint8ClampedList v:
      v.setAll(0, dartBuffer.asUint8ClampedList(byteOffset, v.length));
    case Uint16List v:
      v.setAll(0, dartBuffer.asUint16List(byteOffset, v.length));
    case Int16List v:
      v.setAll(0, dartBuffer.asInt16List(byteOffset, v.length));
    case Uint32List v:
      v.setAll(0, dartBuffer.asUint32List(byteOffset, v.length));
    case Int32List v:
      v.setAll(0, dartBuffer.asInt32List(byteOffset, v.length));
    case Float32List v:
      v.setAll(0, dartBuffer.asFloat32List(byteOffset, v.length));
    case Float64List v:
      v.setAll(0, dartBuffer.asFloat64List(byteOffset, v.length));
    default:
      dest.buffer.asUint8List(dest.offsetInBytes, length).setAll(0, dartBuffer.asUint8List(byteOffset, length));
  }
}

/// Provides byte views for a callback. Do not retain or return those views.
extension TypedDataPass on TypedData {
  /// Copies this data into a temporary buffer in Filament's Wasm heap.
  ///
  /// Ordinary Dart typed data is outside Filament's Wasm memory. Filament needs
  /// an address in that memory, so we copy the bytes. We use the heap because
  /// large inputs can exhaust the Emscripten stack.
  ///
  /// [operation] receives a byte view of the copy. The allocation stays alive
  /// until the callback and any returned Future finish. It is freed in `finally`,
  /// including when copying or the callback throws.
  ///
  /// Do not retain or return the view or its address.
  Future<T> pass<T>(FutureOr<T> Function(Uint8List data) operation) async {
    final storage = _HeapBuffer(lengthInBytes);
    try {
      storage.writeFrom(this);
      return await operation(storage.data);
    } finally {
      storage.dispose();
    }
  }

  /// Copies completed output here before freeing the Wasm storage.
  Future<T> passOutput<T>(FutureOr<T> Function(Uint8List data) operation) async {
    final storage = _HeapBuffer(lengthInBytes);
    try {
      final result = await operation(storage.data);
      storage.readInto(this);
      return result;
    } finally {
      storage.dispose();
    }
  }
}

/// Callback byte views are borrowed. Do not retain or return them.
extension TypedDataListPass on List<TypedData> {
  /// Allocates all inputs before forming views, then frees them after the callback.
  Future<T> pass<T>(FutureOr<T> Function(List<Uint8List> data) operation) async {
    final storage = <_HeapBuffer>[];
    try {
      for (final source in this) {
        final input = _HeapBuffer(source.lengthInBytes);
        storage.add(input);
        input.writeFrom(source);
      }
      // A later allocation may grow Wasm memory and replace the backing buffer.
      final bytes = [for (final input in storage) input.data];
      return await operation(bytes);
    } finally {
      for (final input in storage) {
        input.dispose();
      }
    }
  }

  /// Allocates and copies all inputs, runs [operation], and frees the Wasm
  /// copies immediately when [operation] returns without awaiting any returned
  /// Future. Use only when [operation] finishes reading the buffers before
  /// returning (for example, native calls that snapshot inputs synchronously).
  T passSync<T>(T Function(List<Uint8List> data) operation) {
    final storage = <_HeapBuffer>[];
    try {
      for (final source in this) {
        final input = _HeapBuffer(source.lengthInBytes);
        storage.add(input);
        input.writeFrom(source);
      }
      // A later allocation may grow Wasm memory and replace the backing buffer.
      final bytes = [for (final input in storage) input.data];
      return operation(bytes);
    } finally {
      for (final input in storage) {
        input.dispose();
      }
    }
  }
}

class _HeapBuffer {
  _HeapBuffer(this.lengthInBytes) : _heap = _Heap(NativeLibrary.instance) {
    _address = _heap._malloc(lengthInBytes == 0 ? 1 : lengthInBytes);
    if (_address == 0) throw StateError('WebAssembly allocation failed');
  }

  final int lengthInBytes;
  final _Heap _heap;
  late final int _address;
  // Refresh the view after allocations that may grow the Wasm memory.
  Uint8List get data => _heap.HEAPU8.toDart.buffer.asUint8List(_address, lengthInBytes);
  void writeFrom(TypedData source) => copyTypedDataToJsHeap(source, _heap.HEAPU8, _address);
  void readInto(TypedData dest) => copyJsHeapToTypedData(_heap.HEAPU8, _address, dest);
  void dispose() {
    _heap._free(_address);
  }
}
