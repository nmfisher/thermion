import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("material_builder");
  await testHelper.setup();

  test('MaterialBuilder configures options and enforces single-use lifecycle', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final builder = FilamentApp.instance!.createMaterialBuilder()
        ..shadowSamplingQuality(ShadowSamplingQuality.hard)
        ..sphericalHarmonicsBandCount(1)
        ..uboBatching(UboBatchingMode.disabled)
        ..constantBool('enableFeature', true)
        ..constantInt('mode', 2)
        ..constantFloat('scale', 1.5);

      expect(() => builder.package(Uint8List(0)), throwsFormatException);
      builder.dispose();
      expect(() => builder.shadowSamplingQuality(ShadowSamplingQuality.low), throwsStateError);
    });
  });
}
