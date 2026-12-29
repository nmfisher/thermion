@TestOn('js')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/js_interop.dart' as js;
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_indirect_light.dart';
import 'package:thermion_dart/thermion_dart.dart';

class _App implements FFIFilamentApp {
  @override
  Pointer<TEngine> get engine => Pointer<TEngine>.fromAddress(1);

  @override
  Pointer<TJobThread> get jobThreadHandle => Pointer<TJobThread>.fromAddress(2);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('rejects invalid coefficient counts before reaching the engine', () async {
    for (final count in [0, 3, 12, 28]) {
      await expectLater(
        FFIIndirectLight.fromIrradianceHarmonics(_App(), Float32List(count)),
        throwsA(isArgumentError.having((error) => error.invalidValue, 'coefficient count', count)),
      );
    }
  });

  test('releases the temporary Wasm copy after the native call snapshots it', () async {
    final module = JSObject();
    final heap = Uint8List(128);
    const address = 16;
    JSFunction? callback;
    var allocationLive = false;
    final input = Float32List.fromList(List.generate(29, (index) => index + 0.5));
    final coefficients = Float32List.sublistView(input, 1, 28);
    List<double>? snapshot;

    void export(String name, JSFunction fn) => module.setProperty(name.toJS, fn);
    module.setProperty('HEAPU8'.toJS, heap.toJS);
    export(
      '_malloc',
      ((int size) {
        expect(size, coefficients.lengthInBytes);
        allocationLive = true;
        return address;
      }).toJS,
    );
    export(
      '_free',
      ((int ptr) {
        expect(ptr, address);
        expect(allocationLive, isTrue);
        allocationLive = false;
        heap.fillRange(address, heap.length, 0xcc);
      }).toJS,
    );
    int rejectStackAllocation(int size) => throw StateError('unexpected Wasm stack allocation');
    export('stackAlloc', rejectStackAllocation.toJS);
    export(
      'addFunction',
      ((JSFunction fn, JSString signature) {
        callback = fn;
        return 1;
      }).toJS,
    );
    export(
      'removeFunction',
      ((int index) {
        expect(index, 1);
        callback = null;
      }).toJS,
    );
    export(
      '_Engine_buildIndirectLightFromIrradianceHarmonicsJobThread',
      ((int job, int engine, int reflections, int data, double intensity, int callbackIndex) {
        expect([job, engine, reflections, data, callbackIndex], [2, 1, 0, address, 1]);
        expect(allocationLive, isTrue);
        snapshot = heap.buffer.asFloat32List(data, coefficients.length).toList();
      }).toJS,
    );
    js.NativeLibrary.instance = module as js.NativeLibrary;

    final creation = FFIIndirectLight.fromIrradianceHarmonics(_App(), coefficients);
    expect(snapshot, coefficients);
    expect(allocationLive, isFalse);
    callback!.callAsFunction(null, 3.toJS);
    expect((await creation).pointer.address, 3);
    expect(callback, isNull);
  });
}
