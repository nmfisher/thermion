import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'src/test_io.dart';

// Run with dart run test/bulk_transforms_benchmark.dart. Include completion
// in both queued timings and precompute input in all three cases.
Future<void> main() async {
  await initTestBindings();
  await FFIFilamentApp.create(
    config: FFIFilamentConfig(backend: defaultTestBackend, loadResource: loadResourceBytes),
  );
  final app = FilamentApp.instance!;
  final tm = app.transformManager;
  final ids = <int>[];
  try {
    for (final count in [10, 100, 1000, 10000]) {
      while (ids.length < count) {
        ids.add(await app.createEntity());
      }
      final entities = Int32List.fromList(ids);
      final packed = Float64List(16 * count);
      final matrices = List.generate(count, (i) => Matrix4.translationValues(i.toDouble(), 2, 3));
      for (var i = 0; i < count; i++) {
        packed.setAll(i * 16, matrices[i].storage);
      }
      final samples = <String, List<int>>{'direct': [], 'queued': [], 'batch': []};
      for (var trial = 0; trial < 9; ++trial) {
        // Every timed path changes the same translation component by one.
        // Prepare the data outside each timer.
        for (final matrix in matrices) {
          matrix.storage[13] = trial * 3.0;
        }
        final clock = Stopwatch()..start();
        for (var i = 0; i < count; i++) {
          tm.setTransform(entities[i], matrices[i]);
        }
        if (trial >= 2) samples['direct']!.add(clock.elapsedMicroseconds);
        for (final matrix in matrices) {
          matrix.storage[13] = trial * 3.0 + 1;
        }
        clock.reset();
        await Future.wait([for (var i = 0; i < count; i++) tm.setTransformAsync(entities[i], matrices[i])]);
        if (trial >= 2) samples['queued']!.add(clock.elapsedMicroseconds);
        for (var i = 0; i < count; i++) {
          packed[i * 16 + 13] = trial * 3.0 + 2;
        }
        clock.reset();
        await tm.setTransformsAsync(entities, packed);
        if (trial >= 2) samples['batch']!.add(clock.elapsedMicroseconds);
      }
      print('$count entities, median us ${samples.map((k, v) => MapEntry(k, (v..sort())[v.length ~/ 2]))}');
    }
  } finally {
    for (final id in ids) {
      await app.destroyEntity(id);
    }
    await app.destroy();
  }
}
