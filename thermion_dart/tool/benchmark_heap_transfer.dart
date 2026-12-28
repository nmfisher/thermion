// Benchmark for WebAssembly typed-data host transfers (heap_buffer_web.dart).
//
// Compile and run with dart2wasm + Node:
//   dart compile wasm tool/benchmark_heap_transfer.dart -o build/heap_bench.wasm
//   node --input-type=module -e '
//     import {compile} from "./build/heap_bench.mjs";
//     import {readFileSync} from "node:fs";
//     const m = await compile(readFileSync("build/heap_bench.wasm"));
//     (await m.instantiate({})).invokeMain();
//   '
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:thermion_dart/src/bindings/src/heap_buffer_web.dart';

void main() {
  const length = 1000000;
  const warmup = 4;
  const iterations = 20;

  final dartBytes = Uint8List(length);
  for (var i = 0; i < dartBytes.length; i++) {
    dartBytes[i] = (i * 43 + 7) & 0xFF;
  }
  final jsBytes = dartBytes.toJS.toDart;

  final floatsBacking = Float32List(length ~/ 4 + 4);
  for (var i = 0; i < floatsBacking.length; i++) {
    floatsBacking[i] = (i - 99999) / 65536;
  }
  final dartFloatsView = Float32List.sublistView(floatsBacking, 3, floatsBacking.length - 1);
  final jsFloatsView = dartFloatsView.toJS.toDart;

  // Partial final row + non-zero unaligned offset.
  final oddBacking = Uint8List(length + 7);
  for (var i = 0; i < oddBacking.length; i++) {
    oddBacking[i] = (i * 19 + 3) & 0xFF;
  }
  final unalignedBytes = Uint8List.sublistView(oddBacking, 3, 3 + length - 1);

  final fakeHeap = Uint8List(length + 64).toJS;
  final fakeHeapDart = fakeHeap.toDart;
  const heapOffset = 16;

  void benchToHeap(String label, TypedData source) {
    final expected = source.buffer.asUint8List(source.offsetInBytes, source.lengthInBytes);
    final baselineSamples = <int>[];
    final fastSamples = <int>[];

    for (var i = 0; i < warmup + iterations; i++) {
      final watch = Stopwatch()..start();
      fakeHeapDart.buffer
          .asUint8List(heapOffset, source.lengthInBytes)
          .setAll(0, source.buffer.asUint8List(source.offsetInBytes, source.lengthInBytes));
      watch.stop();
      if (i >= warmup) baselineSamples.add(watch.elapsedMicroseconds);
    }

    fakeHeapDart.fillRange(heapOffset, heapOffset + source.lengthInBytes, 0);

    for (var i = 0; i < warmup + iterations; i++) {
      final watch = Stopwatch()..start();
      copyTypedDataToJsHeap(source, fakeHeap, heapOffset);
      watch.stop();
      if (i >= warmup) fastSamples.add(watch.elapsedMicroseconds);
    }

    final actual = fakeHeapDart.buffer.asUint8List(heapOffset, source.lengthInBytes);
    for (var i = 0; i < expected.length; i++) {
      if (actual[i] != expected[i]) {
        throw StateError('$label toHeap mismatch at byte $i: ${actual[i]} != ${expected[i]}');
      }
    }

    baselineSamples.sort();
    fastSamples.sort();
    final baseMs = (baselineSamples[9] + baselineSamples[10]) / 2000.0;
    final fastMs = (fastSamples[9] + fastSamples[10]) / 2000.0;
    final speedup = fastMs > 0 ? baseMs / fastMs : double.infinity;
    print(
      'toHeap   ${label.padRight(24)} baseline=${baseMs.toStringAsFixed(3)} ms  '
      'fast=${fastMs.toStringAsFixed(3)} ms  (${speedup.toStringAsFixed(1)}x)',
    );
  }

  void benchFromHeap(String label, TypedData dest, TypedData sourcePattern) {
    copyTypedDataToJsHeap(sourcePattern, fakeHeap, heapOffset);
    final expected = sourcePattern.buffer.asUint8List(sourcePattern.offsetInBytes, sourcePattern.lengthInBytes);
    final baselineSamples = <int>[];
    final fastSamples = <int>[];

    for (var i = 0; i < warmup + iterations; i++) {
      final watch = Stopwatch()..start();
      dest.buffer
          .asUint8List(dest.offsetInBytes, dest.lengthInBytes)
          .setAll(0, fakeHeapDart.buffer.asUint8List(heapOffset, dest.lengthInBytes));
      watch.stop();
      if (i >= warmup) baselineSamples.add(watch.elapsedMicroseconds);
    }

    dest.buffer.asUint8List(dest.offsetInBytes, dest.lengthInBytes).fillRange(0, dest.lengthInBytes, 0);

    for (var i = 0; i < warmup + iterations; i++) {
      final watch = Stopwatch()..start();
      copyJsHeapToTypedData(fakeHeap, heapOffset, dest);
      watch.stop();
      if (i >= warmup) fastSamples.add(watch.elapsedMicroseconds);
    }

    final actual = dest.buffer.asUint8List(dest.offsetInBytes, dest.lengthInBytes);
    for (var i = 0; i < expected.length; i++) {
      if (actual[i] != expected[i]) {
        throw StateError('$label fromHeap mismatch at byte $i: ${actual[i]} != ${expected[i]}');
      }
    }

    baselineSamples.sort();
    fastSamples.sort();
    final baseMs = (baselineSamples[9] + baselineSamples[10]) / 2000.0;
    final fastMs = (fastSamples[9] + fastSamples[10]) / 2000.0;
    final speedup = fastMs > 0 ? baseMs / fastMs : double.infinity;
    print(
      'fromHeap ${label.padRight(24)} baseline=${baseMs.toStringAsFixed(3)} ms  '
      'fast=${fastMs.toStringAsFixed(3)} ms  (${speedup.toStringAsFixed(1)}x)',
    );
  }

  benchToHeap('Dart Uint8List', dartBytes);
  benchToHeap('JS Uint8List', jsBytes);
  benchToHeap('Dart Float32List view', dartFloatsView);
  benchToHeap('JS Float32List view', jsFloatsView);
  benchToHeap('Dart unaligned odd', unalignedBytes);

  benchFromHeap('Dart Uint8List', Uint8List(length), dartBytes);
  benchFromHeap('JS Uint8List', Uint8List(length).toJS.toDart, dartBytes);
  benchFromHeap(
    'Dart Float32List view',
    Float32List.sublistView(Float32List(length ~/ 4 + 4), 3, length ~/ 4 + 3),
    dartFloatsView,
  );
  benchFromHeap('Dart unaligned odd', Uint8List.sublistView(Uint8List(length + 7), 3, 3 + length - 1), unalignedBytes);
}
