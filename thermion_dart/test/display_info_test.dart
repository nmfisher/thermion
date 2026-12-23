import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("display_info");
  await testHelper.setup();

  test('setDisplayInfo accepts 120Hz and 0Hz refresh rates', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final app = FilamentApp.instance!;
      await app.setDisplayInfo(refreshRate: 120.0);
      await app.setDisplayInfo(refreshRate: 0.0);
      await app.setDisplayInfo(refreshRate: 60.0);
    });
  });
}
