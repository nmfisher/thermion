import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'helpers.dart';

void main() {
  late FilamentApp app;
  setUpAll(() async {
    await TestHelper('bulk_transforms').setup();
    app = FilamentApp.instance!;
  });
  tearDownAll(() => app.destroy());

  test('a packed job snapshots slices and preserves order across missing components', () async {
    final tm = app.transformManager;
    final a = await app.createEntity();
    final b = await app.createEntity();
    final missing = await app.createEntity(createTransformComponent: false);
    try {
      final ids = Int32List.sublistView(Int32List.fromList([0, a, missing, b, a, 0]), 1, 5);
      final packed = Float64List.sublistView(Float64List(66), 1, 65);
      for (var i = 0; i < ids.length; ++i) {
        packed.setAll(16 * i, Matrix4.translationValues(i.toDouble(), 2, 3).storage);
      }
      final pending = tm.setTransformsAsync(ids, packed);
      ids.fillRange(0, ids.length, 0);
      packed.fillRange(0, packed.length, 0);
      await pending;
      expect(tm.getLocalTransform(a).getTranslation(), Vector3(3, 2, 3));
      expect(tm.getLocalTransform(b).getTranslation(), Vector3(2, 2, 3));
      expect(tm.hasComponent(missing), isFalse);
      await tm.setTransformsAsync(Int32List(0), Float64List(0));
      expect(() => tm.setTransformsAsync(Int32List(0), Float64List(16)), throwsArgumentError);
      expect(() => tm.setTransformsAsync(ids, Float64List(63)), throwsArgumentError);
    } finally {
      for (final entity in [a, b, missing]) {
        await app.destroyEntity(entity);
      }
    }
  });
}
