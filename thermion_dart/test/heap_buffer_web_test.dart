@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:thermion_dart/src/bindings/src/heap_buffer_web.dart';
import 'package:thermion_dart/src/bindings/src/thermion_dart_js_interop.g.dart' as js;

import 'src/test_io.dart';

/// Installs a fake Emscripten heap onto `globalThis[name]` and initializes
/// `NativeLibrary.instance` against it, supporting deterministic heap growth
/// and allocation tracking (double-free / leak / OOM checks).
class _FakeHeapHarness {
  _FakeHeapHarness({int initialBytes = 4096, this.growOnAllocationNumber, this.failOnAllocationNumber})
    : _backing = Uint8List(initialBytes).toJS;

  JSUint8Array _backing;
  int _nextOffset = 16;
  int _allocCount = 0;
  final int? growOnAllocationNumber;
  final int? failOnAllocationNumber;
  final Map<int, int> liveAllocations = {};
  final List<int> freedAddresses = [];

  int get heapByteLength => _backing.toDart.lengthInBytes;

  void grow(int extraBytes) {
    final oldBytes = _backing.toDart;
    final next = Uint8List(oldBytes.length + extraBytes).toJS;
    next.toDart.setAll(0, oldBytes);
    _backing = next;
    _jsModule['HEAPU8'] = _backing;
  }

  late final JSObject _jsModule = JSObject();

  void install(String globalName) {
    _jsModule['HEAPU8'] = _backing;
    _jsModule['_malloc'] = ((int bytes) {
      _allocCount++;
      if (failOnAllocationNumber == _allocCount) return 0;
      if (growOnAllocationNumber == _allocCount) {
        grow(bytes + 4096);
      }
      // Align allocations to 8 bytes like Emscripten mimalloc.
      final addr = (_nextOffset + 7) & ~7;
      if (addr + bytes > heapByteLength) {
        grow(addr + bytes - heapByteLength + 4096);
      }
      _nextOffset = addr + (bytes == 0 ? 1 : bytes);
      liveAllocations[addr] = bytes;
      return addr;
    }).toJS;
    _jsModule['_free'] = ((int addr) {
      expect(liveAllocations.remove(addr), isNotNull, reason: 'unexpected or duplicate _free($addr)');
      freedAddresses.add(addr);
    }).toJS;
    globalContext[globalName] = _jsModule;
    js.NativeLibrary.initBindings(globalName);
  }
}

void main() {
  group('copyTypedDataToJsHeap and copyJsHeapToTypedData', () {
    test('round-trips Dart-backed and JS-backed typed views with offsets and partial rows', () {
      final heap = Uint8List(4096).toJS;

      final dartU8Backing = Uint8List.fromList(List.generate(37, (i) => (i * 29 + 11) & 0xFF));
      final dartU8 = Uint8List.sublistView(dartU8Backing, 3, 30); // unaligned offset, odd length 27
      final jsU8 = dartU8.toJS.toDart;

      final dartU16Backing = Uint16List.fromList([0xDEAD, 0x0102, 0x0304, 0xBEEF, 0xCAFE]);
      final dartU16 = Uint16List.sublistView(dartU16Backing, 1, 4);

      final dartI16Backing = Int16List.fromList([-1, -32768, 0, 32767, 42]);
      final dartI16 = Int16List.sublistView(dartI16Backing, 1, 4);

      final dartU32Backing = Uint32List.fromList([0x11111111, 0x7F812345, 0x7FC12345, 0xFFCABCDE, 0x22222222]);
      final dartU32 = Uint32List.sublistView(dartU32Backing, 1, 4);

      final dartF32Backing = Float32List.fromList([99.0, -0.0, 0.0, 1.5, -42.25, 88.0]);
      final dartF32 = Float32List.sublistView(dartF32Backing, 1, 5);
      final jsF32 = dartF32.toJS.toDart;

      final dartByteData = ByteData.sublistView(dartU8Backing, 5, 22);

      final cases = <String, TypedData>{
        'Dart Uint8List unaligned': dartU8,
        'JS Uint8List': jsU8,
        'Dart Uint16List view': dartU16,
        'Dart Int16List view': dartI16,
        'Dart Uint32List NaN bit patterns': dartU32,
        'Dart Float32List view': dartF32,
        'JS Float32List view': jsF32,
        'Dart ByteData view': dartByteData,
        'empty Uint8List': Uint8List(0),
      };

      for (final entry in cases.entries) {
        final src = entry.value;
        final expected = src.buffer.asUint8List(src.offsetInBytes, src.lengthInBytes);
        // Test both aligned and unaligned heap offsets.
        for (final destAddr in [16, 19]) {
          heap.toDart.fillRange(0, heap.toDart.length, 0xAA);
          copyTypedDataToJsHeap(src, heap, destAddr);
          final inHeap = heap.toDart.buffer.asUint8List(destAddr, src.lengthInBytes);
          expect(inHeap, orderedEquals(expected), reason: '${entry.key} toHeap @ $destAddr');
          // Sentinel bytes immediately outside the range must remain untouched.
          expect(heap.toDart[destAddr - 1], 0xAA);
          expect(heap.toDart[destAddr + src.lengthInBytes], 0xAA);

          // Reverse copy into both a Dart Uint8List subview and a same-type view.
          final outBytesBacking = Uint8List(src.lengthInBytes + 8)..fillRange(0, src.lengthInBytes + 8, 0x55);
          final outBytes = Uint8List.sublistView(outBytesBacking, 3, 3 + src.lengthInBytes);
          copyJsHeapToTypedData(heap, destAddr, outBytes);
          expect(outBytes, orderedEquals(expected), reason: '${entry.key} fromHeap -> Uint8List @ $destAddr');
          expect(outBytesBacking[2], 0x55);
          expect(outBytesBacking[3 + src.lengthInBytes], 0x55);
        }
      }
    });

    test('preserves signed zero, subnormals, and NaN payloads across byte and float views', () {
      final heap = Uint8List(256).toJS;

      // Arbitrary binary payload including signaling NaN (0x7F812345), quiet NaN
      // with payload (0x7FC12345), negative NaN (0xFFCABCDE), and -0.0.
      final rawWords = Uint32List.fromList([0x80000000, 0x00000000, 0x7F812345, 0x7FC12345, 0xFFCABCDE, 0x00000001]);
      final rawBytes = rawWords.buffer.asUint8List();
      copyTypedDataToJsHeap(rawBytes, heap, 16);
      final outRawWords = Uint32List(rawWords.length);
      copyJsHeapToTypedData(heap, 16, outRawWords);
      expect(outRawWords, orderedEquals(rawWords));

      // Float32List preserves -0.0, +0.0, subnormals, and quiet NaN payloads.
      final f32 = Float32List(5);
      final f32Words = f32.buffer.asUint32List();
      f32Words.setAll(0, [0x80000000, 0x00000000, 0x7FC12345, 0xFFCABCDE, 0x00000001]);
      final expectedF32Words = Uint32List.fromList(f32Words);

      copyTypedDataToJsHeap(f32, heap, 64);
      final outF32 = Float32List(5);
      copyJsHeapToTypedData(heap, 64, outF32);
      expect(outF32.buffer.asUint32List(), orderedEquals(expectedF32Words));

      // Float64List preserves -0.0 and custom quiet/signaling NaN payloads.
      final f64 = Float64List(3);
      final f64Words = f64.buffer.asUint32List();
      f64Words.setAll(0, [0x00000000, 0x80000000, 0x12345678, 0x7FF8ABCD, 0xDEADBEEF, 0xFFF81234]);
      final expectedF64Words = Uint32List.fromList(f64Words);

      copyTypedDataToJsHeap(f64, heap, 128);
      final outF64 = Float64List(3);
      copyJsHeapToTypedData(heap, 128, outF64);
      expect(outF64.buffer.asUint32List(), orderedEquals(expectedF64Words));
    });
  });

  group('TypedDataPass / TypedDataListPass lifecycle and heap growth', () {
    test('pass, passOutput, and List.pass survive heap growth and free on completion or throw', () async {
      final harness = _FakeHeapHarness(growOnAllocationNumber: 2)..install('__thermionHeapTest1');

      final f32Backing = Float32List.fromList([9.0, -0.0, 1.25, -3.5, 9.0]);
      final f32 = Float32List.sublistView(f32Backing, 1, 4);
      final u8Backing = Uint8List.fromList([0xFF, 1, 2, 3, 4, 5, 0xFF]);
      final u8 = Uint8List.sublistView(u8Backing, 1, 6);

      // List.pass triggers heap growth on the second allocation; both views
      // must reference the post-growth heap buffer with intact contents.
      final seen = await <TypedData>[f32, u8].pass((views) {
        expect(views.length, 2);
        expect(views[0], orderedEquals(f32.buffer.asUint8List(f32.offsetInBytes, f32.lengthInBytes)));
        expect(views[1], orderedEquals(u8));
        return views[1].length;
      });
      expect(seen, 5);
      expect(harness.liveAllocations, isEmpty);

      // passOutput survives heap growth during the async callback.
      final outBacking = Float32List.fromList([77.0, 0.0, 0.0, 77.0]);
      final outView = Float32List.sublistView(outBacking, 1, 3);
      await outView.passOutput((heapBytes) async {
        heapBytes.buffer.asFloat32List(heapBytes.offsetInBytes, 2).setAll(0, [3.25, -0.0]);
        await Future<void>.delayed(Duration.zero);
        harness.grow(4096);
      });
      expect(outBacking[0], 77.0);
      expect(outBacking[1], 3.25);
      expect(outBacking[2].isNegative && outBacking[2] == 0.0, isTrue);
      expect(outBacking[3], 77.0);
      expect(harness.liveAllocations, isEmpty);

      // Exception inside callback frees storage in finally.
      await expectLater(f32.pass<void>((_) => throw StateError('boom')), throwsStateError);
      expect(harness.liveAllocations, isEmpty);

      // Allocation failure mid-batch frees all earlier allocations.
      final oomHarness = _FakeHeapHarness(failOnAllocationNumber: 2)..install('__thermionHeapTest2');
      await expectLater(<TypedData>[f32, u8].pass<void>((_) {}), throwsStateError);
      expect(oomHarness.liveAllocations, isEmpty);
      expect(oomHarness.freedAddresses.length, 1);
    });
  });

  group('live Emscripten heap integration', () {
    setUpAll(initTestBindings);

    test('TypedData.pass and passOutput round-trip on the real module heap', () async {
      final srcBacking = Float32List.fromList([-1.0, 0.5, -0.0, 42.75, -1.0]);
      final src = Float32List.sublistView(srcBacking, 1, 4);
      final expected = src.buffer.asUint8List(src.offsetInBytes, src.lengthInBytes);

      await src.pass<void>((bytes) {
        expect(bytes, orderedEquals(expected));
      });

      final destBacking = Float32List.fromList([99.0, 0.0, 0.0, 0.0, 99.0]);
      final dest = Float32List.sublistView(destBacking, 1, 4);
      await dest.passOutput<void>((bytes) {
        bytes.setAll(0, expected);
      });
      expect(destBacking[0], 99.0);
      expect(dest.buffer.asUint8List(dest.offsetInBytes, dest.lengthInBytes), orderedEquals(expected));
      expect(destBacking[4], 99.0);
    });
  });
}
