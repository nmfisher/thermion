import '../../../bindings/stack_scope.dart';
import 'package:thermion_dart/thermion_dart.dart';

class FFIDebugRegistry extends DebugRegistry<Pointer<TDebugRegistry>> {
  final Pointer<TDebugRegistry> debugRegistry;

  @override
  Pointer<TDebugRegistry> getNativeHandle() {
    return debugRegistry;
  }

  FFIDebugRegistry(this.debugRegistry);

  @override
  bool hasProperty(String name) {
    return withNativeUtf8(name, (ptr) => DebugRegistry_hasProperty(debugRegistry, ptr));
  }

  @override
  bool setPropertyBool(String name, bool value) {
    return withNativeUtf8(name, (ptr) => DebugRegistry_setProperty_bool(debugRegistry, ptr, value));
  }

  @override
  bool setPropertyInt(String name, int value) {
    return withNativeUtf8(name, (ptr) => DebugRegistry_setProperty_int(debugRegistry, ptr, value));
  }

  @override
  bool setPropertyFloat(String name, double value) {
    return withNativeUtf8(name, (ptr) => DebugRegistry_setProperty_float(debugRegistry, ptr, value));
  }

  @override
  bool? getPropertyBool(String name) {
    return withNativeUtf8(name, (ptr) {
      final outValue = makeUint8List(1);
      final success = DebugRegistry_getProperty_bool(debugRegistry, ptr, outValue.address.cast());
      if (!success) {
        return null;
      }
      return outValue[0] != 0;
    });
  }

  @override
  int? getPropertyInt(String name) {
    return withNativeUtf8(name, (ptr) {
      final outValue = makeInt32List(1);
      final success = DebugRegistry_getProperty_int(debugRegistry, ptr, outValue.address.cast());
      if (!success) {
        return null;
      }
      return outValue[0];
    });
  }

  @override
  double? getPropertyFloat(String name) {
    return withNativeUtf8(name, (ptr) {
      final outValue = makeFloat32List(1);
      final success = DebugRegistry_getProperty_float(debugRegistry, ptr, outValue.address);
      if (!success) {
        return null;
      }
      return outValue[0];
    });
  }
}
