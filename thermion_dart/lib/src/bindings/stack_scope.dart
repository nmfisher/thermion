import 'bindings.dart';

/// Runs a synchronous [body] inside an Emscripten stack save/restore scope on
/// web, and runs [body] directly on native platforms.
///
/// [body] must be synchronous and must never return a value backed by the
/// temporary Wasm stack (e.g. a `make*List` view or `StructAllocator.create`
/// struct). Never hold a stack scope across an `await`: concurrent async calls
/// on web would interleave `stackRestore` and corrupt in-flight buffers.
T withStackScope<T>(T Function() body) {
  if (!FILAMENT_WASM) {
    return body();
  }
  final marker = stackSave();
  try {
    return body();
  } finally {
    stackRestore(marker);
  }
}

/// Converts [value] to a NUL-terminated native UTF-8 string for the duration of
/// one synchronous native call [body], then releases it (`stackRestore` on web,
/// where `toNativeUtf8` allocates on the Emscripten stack, or `free` on native).
///
/// [body] must be synchronous and must not retain the pointer after returning.
T withNativeUtf8<T>(String value, T Function(Pointer<Char> ptr) body) {
  if (FILAMENT_WASM) {
    final marker = stackSave();
    try {
      final ptr = value.toNativeUtf8().cast<Char>();
      return body(ptr);
    } finally {
      stackRestore(marker);
    }
  }
  final ptr = value.toNativeUtf8().cast<Char>();
  try {
    return body(ptr);
  } finally {
    free(ptr);
  }
}
