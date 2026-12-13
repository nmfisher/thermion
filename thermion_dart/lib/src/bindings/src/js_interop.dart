import 'dart:async';
import 'dart:typed_data';

import 'thermion_dart_js_interop.g.dart';
import 'dart:js_interop';

export 'dart:typed_data';

export 'thermion_dart_js_interop.g.dart';
export 'dart:js_interop';
export 'dart:js_interop_unsafe';

const FILAMENT_SINGLE_THREADED = true;
const FILAMENT_WASM = true;
const IS_WINDOWS = false;

extension type _WebMaterialReader(JSObject _) implements JSObject {
  external JSArrayBuffer? readThermionMaterial(String sectionName);
}

Uint8List? readEmbeddedMaterial(String sectionName) =>
    _WebMaterialReader(NativeLibrary.instance).readThermionMaterial(sectionName)?.toDart.asUint8List();

typedef IntPtrList = Int32List;
typedef Utf8 = Char;
typedef Float = Float32;
typedef Double = Float64;
typedef Bool = bool;

class FinalizableUint8List {
  final Pointer name;
  final Uint8List data;

  FinalizableUint8List(this.name, this.data);
}

class CallbackHolder<T extends Function> {
  final Pointer<NativeFunction<T>> pointer;

  CallbackHolder(this.pointer);

  // Web callbacks have no NativeCallable isolate keep-alive to release.
  void releaseIsolate() {}

  void dispose() {
    pointer.dispose();
  }
}

extension DPCF on DartPickCallbackFunction {
  CallbackHolder<DartPickCallbackFunction> asCallback() {
    final ptr = addFunction<DartPickCallbackFunction>(this.toJS, "viiffff");
    final cbh = CallbackHolder(ptr);
    return cbh;
  }
}

extension VFCB on void Function() {
  CallbackHolder<void Function()> asCallback() {
    final ptr = addFunction<void Function()>(this.toJS, "v");
    return CallbackHolder(ptr);
  }
}

int _lastRequestId = 0;
final _completers = <int, Completer>{};
void Function(int) _voidCallback = (int requestId) {
  _completers[requestId]!.complete();
  _completers.remove(requestId);
};

final _voidCallbackPtr = _voidCallback.addFunction();

Future<void> withVoidCallback(Function(int, Pointer<NativeFunction<Void Function(int)>>) func) async {
  final completer = Completer();
  var requestId = _lastRequestId;
  _lastRequestId++;

  _completers[requestId] = completer;

  try {
    func.call(requestId, _voidCallbackPtr.cast());
  } catch (_) {
    _completers.remove(requestId);
    rethrow;
  }
  await completer.future;
}

final _boolCompleters = <int, Completer<bool>>{};
void Function(int, bool) _boolCallback = (int requestId, bool submitted) {
  _boolCompleters[requestId]!.complete(submitted);
  _boolCompleters.remove(requestId);
};

final _boolCallbackPtr = _boolCallback.addFunction();

/// Waits for one native bool result routed back by request ID through a
/// single persistent trampoline, like withRegisteredBoolCallback in ffi.dart.
/// Web callbacks carry no isolate keep-alive to release.
Future<bool> withRegisteredBoolCallback(Function(int, Pointer<NativeFunction<void Function(int, bool)>>) func) async {
  final completer = Completer<bool>();
  var requestId = _lastRequestId;
  _lastRequestId++;

  _boolCompleters[requestId] = completer;

  try {
    func.call(requestId, _boolCallbackPtr.cast());
  } catch (_) {
    _boolCompleters.remove(requestId);
    rethrow;
  }
  return await completer.future;
}

Future<Pointer<T>> withPointerCallback<T extends NativeType>(
  Function(Pointer<NativeFunction<Void Function(Pointer<T>)>>) func,
) async {
  final completer = Completer<Pointer<T>>();
  // ignore: prefer_function_declarations_over_variables
  void Function(Pointer<T>) callback = (Pointer<T> ptr) {
    completer.complete(ptr.cast<T>());
  };

  final onComplete_interopFnPtr = callback.addFunction();

  try {
    func.call(onComplete_interopFnPtr.cast());

    return await completer.future;
  } finally {
    onComplete_interopFnPtr.dispose();
  }
}

/// Waits for one native size_t result and removes the callback on completion.
/// [operation] must deliver exactly one result or throw before native code
/// accepts the callback.
Future<int> withSizeCallback(void Function(Pointer<NativeFunction<Void Function(int)>>) operation) async {
  final completer = Completer<int>();
  void callback(int size) => completer.complete(size);
  final pointer = callback.addFunction();
  try {
    operation(pointer.cast());
    return await completer.future;
  } finally {
    pointer.dispose();
  }
}

Future<bool> withBoolCallback(Function(Pointer<NativeFunction<Void Function(Bool)>>) func) async {
  final completer = Completer<bool>();
  // ignore: prefer_function_declarations_over_variables
  void Function(int) callback = (int result) {
    completer.complete(result == 1);
  };

  final onComplete_interopFnPtr = callback.addFunction();

  try {
    func.call(onComplete_interopFnPtr.cast());

    return await completer.future;
  } finally {
    onComplete_interopFnPtr.dispose();
  }
}

Future<double> withFloatCallback(void Function(Pointer<NativeFunction<void Function(double)>>) func) async {
  final completer = Completer<double>();
  // ignore: prefer_function_declarations_over_variables
  void Function(double) callback = (double result) {
    completer.complete(result);
  };
  var ptr = callback.addFunction();
  try {
    func.call(ptr);
    return await completer.future;
  } finally {
    ptr.dispose();
  }
}

/// Waits for one signed 32-bit result.
Future<int> withInt32Callback(Function(Pointer<NativeFunction<void Function(int)>>) func) async {
  final completer = Completer<int>();
  // ignore: prefer_function_declarations_over_variables
  void Function(int) callback = (int result) {
    completer.complete(result);
  };
  var ptr = callback.addFunction();
  try {
    func.call(ptr);
    return await completer.future;
  } finally {
    ptr.dispose();
  }
}

Pointer<T> allocate<T extends NativeType>(int byteCount) => malloc<T>(byteCount);

Future<int> withUInt32Callback(Function(Pointer<NativeFunction<Void Function(int)>>) func) async {
  final completer = Completer<int>();
  // ignore: prefer_function_declarations_over_variables
  void Function(int) callback = (int result) {
    completer.complete(result);
  };
  final ptr = callback.addFunction();
  try {
    func.call(ptr.cast());
    return await completer.future;
  } finally {
    ptr.dispose();
  }
}

Future<String> withCharPtrCallback(Function(Pointer<NativeFunction<Void Function(Pointer<Char>)>>) func) async {
  throw UnimplementedError();
}

extension DartBigIntExtension on int {
  BigInt get toBigInt {
    return BigInt.from(this);
  }
}

Pointer stackSave() => NativeLibrary.instance.stackSave();

void stackRestore(Pointer ptr) => NativeLibrary.instance.stackRestore(ptr.cast());
