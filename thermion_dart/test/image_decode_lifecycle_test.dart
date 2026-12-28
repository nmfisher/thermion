import 'package:image/image.dart' as img;
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() {
  test('decodeImage rejects pending and new decodes when the app is destroyed', () async {
    final png = img.encodePng(img.Image(width: 3, height: 2));
    await TestHelper('image_decode_lifecycle').setup();
    final app = FilamentApp.instance!;

    // Start teardown in the same turn, before the decode can deliver its result.
    await Future.wait([expectLater(app.decodeImage(png), throwsStateError), app.destroy()]);

    await expectLater(app.decodeImage(png), throwsStateError);
  });
}
