import 'package:test/test.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("view_dynamic_lighting_ssr");
  await testHelper.setup();

  test('screen-space refraction toggles cleanly and dynamic lighting options apply', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;
      expect(await view.isScreenSpaceRefractionEnabled(), isTrue);

      await view.setScreenSpaceRefractionEnabled(false);
      expect(await view.isScreenSpaceRefractionEnabled(), isFalse);

      await view.setScreenSpaceRefractionEnabled(true);
      expect(await view.isScreenSpaceRefractionEnabled(), isTrue);

      await view.setDynamicLightingOptions(0.5, 120.0);
    });
  });
}
