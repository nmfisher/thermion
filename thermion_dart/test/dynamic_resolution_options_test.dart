import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("dynamic_resolution_options");
  await testHelper.setup();

  double f32(double v) => Float32List.fromList([v])[0];

  test('DynamicResolutionOptions set/get round-trips all fields and quality levels', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;

      for (final quality in QualityLevel.values) {
        final opts = DynamicResolutionOptions(
          minScaleX: f32(0.6),
          minScaleY: f32(0.7),
          maxScaleX: f32(0.95),
          maxScaleY: f32(1.0),
          sharpness: f32(0.4),
          enabled: true,
          homogeneousScaling: true,
          quality: quality,
        );
        await view.setDynamicResolutionOptions(opts);
        final read = await view.getDynamicResolutionOptions();
        expect(read, opts, reason: 'quality=$quality');
      }

      const disabled = DynamicResolutionOptions(enabled: false);
      await view.setDynamicResolutionOptions(disabled);
      final readDisabled = await view.getDynamicResolutionOptions();
      expect(readDisabled.enabled, isFalse);
      expect(readDisabled.quality, QualityLevel.LOW);
    });
  });
}
