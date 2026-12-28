import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final helper = TestHelper('asset_instance_inheritance');
  await helper.setup();
  final app = FilamentApp.instance!;
  final rm = app.renderableManager;

  Future<void> setFlags(
    ThermionEntity entity, {
    required bool culling,
    required bool cast,
    required bool receive,
  }) async {
    await rm.setCulling(entity, culling);
    await rm.setCastShadows(entity, cast);
    await rm.setReceiveShadows(entity, receive);
  }

  Future<void> expectFlags(
    ThermionEntity entity, {
    required bool culling,
    required bool cast,
    required bool receive,
    String? reason,
  }) async {
    expect(await rm.getCulling(entity), culling, reason: '$reason: culling');
    expect(rm.isShadowCaster(entity), cast, reason: '$reason: castShadows');
    expect(rm.isShadowReceiver(entity), receive, reason: '$reason: receiveShadows');
  }

  test('geometry instance inherits every combination of owner culling and shadow flags', () async {
    final owner = await app.createGeometry(GeometryUtils.cube());
    try {
      // A cube has a non-empty bounding box, so culling starts enabled and
      // shadow flags start disabled.
      await expectFlags(owner.entity, culling: true, cast: false, receive: false, reason: 'owner defaults');

      for (final culling in [false, true]) {
        for (final cast in [false, true]) {
          for (final receive in [false, true]) {
            final label = 'culling=$culling cast=$cast receive=$receive';
            await setFlags(owner.entity, culling: culling, cast: cast, receive: receive);
            final instance = await owner.createInstance();
            try {
              await expectFlags(instance.entity, culling: culling, cast: cast, receive: receive, reason: label);
            } finally {
              await app.destroyAsset(instance);
            }
          }
        }
      }
    } finally {
      await app.destroyAsset(owner);
    }
  });

  test('instances snapshot owner flags at creation time', () async {
    final owner = await app.createGeometry(GeometryUtils.cube());
    try {
      // castShadows and receiveShadows deliberately differ so a swapped
      // implementation would fail.
      await setFlags(owner.entity, culling: false, cast: true, receive: false);
      final first = await owner.createInstance();
      try {
        // Flipping the owner afterwards must not change the existing
        // instance, while a later instance picks up the new live flags.
        await setFlags(owner.entity, culling: true, cast: false, receive: true);
        await expectFlags(first.entity, culling: false, cast: true, receive: false, reason: 'existing instance');

        final second = await owner.createInstance();
        try {
          await expectFlags(second.entity, culling: true, cast: false, receive: true, reason: 'later instance');
        } finally {
          await app.destroyAsset(second);
        }
      } finally {
        await app.destroyAsset(first);
      }
    } finally {
      await app.destroyAsset(owner);
    }
  });
}
