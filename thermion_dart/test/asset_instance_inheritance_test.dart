import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final helper = TestHelper('asset_instance_inheritance');
  await helper.setup();
  final app = FilamentApp.instance!;
  final rm = app.renderableManager;

  test('geometry instance inherits owner culling and shadow flags', () async {
    final owner = await app.createGeometry(GeometryUtils.cube());
    try {
      // A cube has a non-empty bounding box, so culling starts enabled and
      // shadow flags start disabled.
      expect(rm.getCulling(owner.entity), isTrue);
      expect(rm.isShadowCaster(owner.entity), isFalse);
      expect(rm.isShadowReceiver(owner.entity), isFalse);

      await rm.setCulling(owner.entity, false);
      await rm.setCastShadows(owner.entity, true);
      await rm.setReceiveShadows(owner.entity, true);

      final instance = await owner.createInstance();
      try {
        expect(rm.getCulling(instance.entity), isFalse);
        expect(rm.isShadowCaster(instance.entity), isTrue);
        expect(rm.isShadowReceiver(instance.entity), isTrue);
      } finally {
        await app.destroyAsset(instance);
      }

      // A later instance also inherits the owner's live flags, and the
      // existing instance does not change when the owner flips them.
      final second = await owner.createInstance();
      try {
        await rm.setCulling(owner.entity, true);
        await rm.setCastShadows(owner.entity, false);
        await rm.setReceiveShadows(owner.entity, false);
        expect(rm.getCulling(second.entity), isFalse);
        expect(rm.isShadowCaster(second.entity), isTrue);
        expect(rm.isShadowReceiver(second.entity), isTrue);
      } finally {
        await app.destroyAsset(second);
      }

      final third = await owner.createInstance();
      try {
        expect(rm.getCulling(third.entity), isTrue);
        expect(rm.isShadowCaster(third.entity), isFalse);
        expect(rm.isShadowReceiver(third.entity), isFalse);
      } finally {
        await app.destroyAsset(third);
      }
    } finally {
      await app.destroyAsset(owner);
    }
  });
}
