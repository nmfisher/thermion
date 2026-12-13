@TestOn('js')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/js_interop.dart' as js;
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_ktx1_bundle.dart';
import 'package:thermion_dart/src/filament/src/interface/filament_app.dart' show ThermionFeature;

class _App implements FFIFilamentApp {
  @override
  void checkSupported(ThermionFeature feature, String api) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final app = _App();
  final heap = Uint8List(1024 * 1024);
  final allocations = <int>{};
  late int Function(int, int) construct;

  setUp(() {
    var nextAddress = 16;
    allocations.clear();
    final module = JSObject();
    module.setProperty('HEAPU8'.toJS, heap.toJS);
    module.setProperty(
      '_malloc'.toJS,
      ((int size) {
        final address = nextAddress;
        nextAddress += size;
        allocations.add(address);
        return address;
      }).toJS,
    );
    module.setProperty('_free'.toJS, ((int address) => expect(allocations.remove(address), isTrue)).toJS);
    module.setProperty('_Ktx1Bundle_create'.toJS, ((int address, int length) => construct(address, length)).toJS);
    module.setProperty('_Ktx1Bundle_destroy'.toJS, ((int address) {}).toJS);
    js.NativeLibrary.instance = module as js.NativeLibrary;
  });

  test('KTX construction releases each temporary input while the bundle is still alive', () async {
    final source = Uint8List(64 * 1024 + 2)..fillRange(1, 64 * 1024 + 1, 42);
    final input = Uint8List.sublistView(source, 1, source.length - 1);
    construct = (address, length) {
      expect(allocations, {address});
      expect(heap.sublist(address, address + length), input);
      return 123;
    };
    for (var i = 0; i < 5; i++) {
      final bundle = await FFIKtx1Bundle.create(app, input);
      expect(allocations, isEmpty);
      await bundle.destroy();
    }
  });

  test('a small Wasm-backed input remains owned by its caller', () async {
    final input = Uint8List.sublistView(heap, 512 * 1024, 512 * 1024 + 64)..fillRange(0, 64, 7);
    allocations.add(input.offsetInBytes);
    construct = (address, length) {
      expect(heap.sublist(address, address + length), input);
      return 123;
    };
    final bundle = await FFIKtx1Bundle.create(app, input);
    await bundle.destroy();
    expect(allocations, {input.offsetInBytes});
  });

  test('failed KTX construction also releases the input', () async {
    construct = (_, _) => 0;
    await expectLater(FFIKtx1Bundle.create(app, Uint8List(64 * 1024)), throwsException);
    expect(allocations, isEmpty);
  });
}
