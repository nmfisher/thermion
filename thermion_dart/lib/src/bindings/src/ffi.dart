export 'thermion_dart_ffi.g.dart';

export 'dart:typed_data';
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'package:thermion_dart/thermion_dart.dart';
import 'callback_registry.dart';
export 'package:ffi/ffi.dart';
export 'dart:ffi' hide Size;

const FILAMENT_SINGLE_THREADED = false;
const FILAMENT_WASM = false;
bool get IS_WINDOWS => Platform.isWindows;

void Thermion_setGLContextAttributes(
  ffi.Pointer<TJobThread> jobThread,
  bool alpha,
  bool depth,
  bool stencil,
  bool antialias,
  bool preserveDrawingBuffer,
  int powerPreference,
) {}

Uint8List? readEmbeddedMaterial(String sectionName) => throw UnsupportedError('Wasm material sections require web.');

Uint8List makeUint8List(int length) {
  return Uint8List(length);
}

Uint32List makeUint32List(int length) {
  return Uint32List(length);
}

Int16List makeInt16List(int length) {
  return Int16List(length);
}

Uint16List makeUint16List(int length) {
  return Uint16List(length);
}

Int32List makeInt32List(int length) {
  return Int32List(length);
}

Float32List makeFloat32List(int length) {
  return Float32List(length);
}

IntPtrList makeIntPtrList(int length) {
  return IntPtrList(length);
}

class NativeLibrary {
  static void initBindings(String name) {
    throw Exception();
  }
}

typedef IntPtrList = Int64List;
typedef Float64 = Double;
typedef PointerClass<T extends NativeType> = Pointer<T>;
typedef VoidPointerClass = Pointer<Void>;
typedef StructAllocator = Struct;

class CallbackHolder<T extends Function> {
  final NativeCallable<T> nativeCallable;

  Pointer<NativeFunction<T>> get pointer => nativeCallable.nativeFunction;

  CallbackHolder(this.nativeCallable);

  void releaseIsolate() {
    nativeCallable.keepIsolateAlive = false;
  }

  void dispose() {
    nativeCallable.close();
  }
}

Pointer<T> allocate<T extends NativeType>(int byteCount) {
  return calloc.allocate<T>(byteCount);
}

void free(Pointer ptr) {
  calloc.free(ptr);
}

Pointer stackSave() {
  throw Exception();
}

void stackRestore(Pointer ptr) {
  throw Exception();
}

class FinalizableUint8List implements Finalizable {
  final Pointer name;
  final Uint8List data;

  FinalizableUint8List(this.name, this.data);
}

CallbackHolder<PickCallbackFunction> makePickCallbackFunctionPointer(DartPickCallbackFunction fn) {
  final nc = NativeCallable<PickCallbackFunction>.listener(fn);
  final cbh = CallbackHolder(nc);
  return cbh;
}

extension VFB on void Function() {
  CallbackHolder<Void Function()> asCallback() {
    var nativeCallable = NativeCallable<Void Function()>.listener(this);
    return CallbackHolder(nativeCallable);
  }
}

extension PCBF on DartPickCallbackFunction {
  CallbackHolder<PickCallbackFunction> asCallback() {
    var nativeCallable = NativeCallable<PickCallbackFunction>.listener(this);
    return CallbackHolder(nativeCallable);
  }
}

final _voidCallbackRegistry = CallbackRegistry.voidCallbacks();

Future<void> withVoidCallback(Function(int, Pointer<NativeFunction<Void Function(Int32)>>) func) =>
    _voidCallbackRegistry.invoke(func);

final _boolCallbackRegistry = CallbackRegistry.boolCallbacks();

/// Waits for one native bool result that native code routes back by
/// request ID through a single long-lived listener, so a per-frame caller
/// does not allocate a [NativeCallable] on every call. [dispatch] must
/// deliver exactly one result or throw before native code accepts the
/// callback.
Future<bool> withRegisteredBoolCallback(
  Function(int requestId, Pointer<NativeFunction<Void Function(Uint32, Bool)>>) dispatch,
) => _boolCallbackRegistry.invoke(dispatch);

Future<Pointer<T>> withPointerCallback<T extends NativeType>(
  Function(Pointer<NativeFunction<Void Function(Pointer<T>)>>) func,
) async {
  final completer = Completer<Pointer<T>>();
  // ignore: prefer_function_declarations_over_variables
  void Function(Pointer<NativeType>) callback = (Pointer<NativeType> ptr) {
    completer.complete(ptr.cast<T>());
  };
  final nativeCallable = NativeCallable<Void Function(Pointer<NativeType>)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one native size_t result and closes the callback on completion.
/// [operation] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<int> withSizeCallback(void Function(Pointer<NativeFunction<Void Function(ffi.Size)>>) operation) async {
  final completer = Completer<int>();
  void callback(int size) => completer.complete(size);
  final nativeCallable = NativeCallable<Void Function(ffi.Size)>.listener(callback);
  try {
    operation(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one native bool result and closes the callback on completion.
/// [func] must deliver exactly one result or throw before native code
/// accepts the callback. Callers that run once per frame should route through
/// [withRegisteredBoolCallback] instead of allocating a listener per call.
Future<bool> withBoolCallback(Function(Pointer<NativeFunction<Void Function(Bool)>>) func) async {
  final completer = Completer<bool>();
  // ignore: prefer_function_declarations_over_variables
  void Function(bool) callback = (bool result) {
    completer.complete(result);
  };
  final nativeCallable = NativeCallable<Void Function(Bool)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one native float result and closes the callback on completion.
/// [func] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<double> withFloatCallback(Function(Pointer<NativeFunction<Void Function(Float)>>) func) async {
  final completer = Completer<double>();
  // ignore: prefer_function_declarations_over_variables
  void Function(double) callback = (double result) {
    completer.complete(result);
  };
  final nativeCallable = NativeCallable<Void Function(Float)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one signed 32-bit result.
///
/// [func] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<int> withInt32Callback(Function(Pointer<NativeFunction<Void Function(Int32)>>) func) async {
  final completer = Completer<int>();
  // ignore: prefer_function_declarations_over_variables
  void Function(int) callback = (int result) {
    completer.complete(result);
  };
  final nativeCallable = NativeCallable<Void Function(Int32)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one unsigned 32-bit result.
///
/// [func] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<int> withUInt32Callback(Function(Pointer<NativeFunction<Void Function(Uint32)>>) func) async {
  final completer = Completer<int>();
  // ignore: prefer_function_declarations_over_variables
  void Function(int) callback = (int result) {
    completer.complete(result);
  };
  final nativeCallable = NativeCallable<Void Function(Uint32)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

/// Waits for one UTF-8 string result.
///
/// [func] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<String> withCharPtrCallback(Function(Pointer<NativeFunction<Void Function(Pointer<Char>)>>) func) async {
  final completer = Completer<String>();
  // ignore: prefer_function_declarations_over_variables
  void Function(Pointer<Char>) callback = (Pointer<Char> result) {
    completer.complete(result.cast<Utf8>().toDartString());
  };
  final nativeCallable = NativeCallable<Void Function(Pointer<Char>)>.listener(callback);
  try {
    func.call(nativeCallable.nativeFunction);
    return await completer.future;
  } finally {
    nativeCallable.close();
  }
}

extension FreeTypedData<T> on TypedData {
  void free() {
    // noop
  }
}

extension DartBigIntExtension on int {
  int get toBigInt {
    return this;
  }
}

extension Float32ListExtension on Float32List {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}

extension Int16ListExtension on Int16List {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}

extension Int32ListExtension on Int32List {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}

extension UInt16ListExtension on Uint16List {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}

extension Uint32ListExtension on Uint32List {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}

extension TypedDataListExtension on TypedData {
  Uint8List asUint8List() {
    return buffer.asUint8List(offsetInBytes, lengthInBytes);
  }
}
