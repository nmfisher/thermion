@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper('render_target_ownership');
  await testHelper.setup();

  group('RenderTarget absent depth and attachment ownership', () {
    late FilamentApp app;

    setUp(() {
      app = FilamentApp.instance!;
    });

    test('createDepth: false returns null from getDepthTexture() and caches color wrapper', () async {
      final rt = await app.createRenderTarget(32, 32, createDepth: false);

      expect(await rt.getDepthTexture(), isNull);
      expect(await rt.getDepthTexture(), isNull);

      final c1 = await rt.getColorTexture();
      final c2 = await rt.getColorTexture();
      expect(identical(c1, c2), isTrue);
      expect(await c1.getWidth(), 32);
      expect(await c1.getHeight(), 32);

      await rt.destroy(destroyOwnedTextures: true);
      // Repeated destroy is a safe no-op.
      await rt.destroy(destroyOwnedTextures: true);
    });

    test('auto-created color and depth return identical cached wrappers and honor destroyOwnedTextures', () async {
      final rt = await app.createRenderTarget(16, 16);

      final c1 = await rt.getColorTexture();
      final c2 = await rt.getColorTexture();
      final d1 = await rt.getDepthTexture();
      final d2 = await rt.getDepthTexture();

      expect(identical(c1, c2), isTrue);
      expect(d1, isNotNull);
      expect(identical(d1, d2), isTrue);
      expect(await d1!.getWidth(), 16);

      await rt.destroy(destroyOwnedTextures: true);
      // Calling destroy on an already-destroyed cached texture is a safe no-op.
      await c1.destroy();
      await d1.destroy();
      await app.flush();
    });

    test('destroy(destroyOwnedTextures: true) preserves caller-supplied textures', () async {
      final callerColor = await app.createTexture(
        16,
        16,
        flags: {
          TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
        },
        textureFormat: TextureFormat.RGBA8,
      );
      final callerDepth = await app.createTexture(
        16,
        16,
        flags: {TextureUsage.TEXTURE_USAGE_DEPTH_ATTACHMENT, TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
        textureFormat: TextureFormat.DEPTH32F,
      );

      final rt1 = await app.createRenderTarget(16, 16, color: callerColor, depth: callerDepth);
      expect(identical(await rt1.getColorTexture(), callerColor), isTrue);
      expect(identical(await rt1.getDepthTexture(), callerDepth), isTrue);

      await rt1.destroy(destroyOwnedTextures: true);
      await app.flush();

      // Caller-supplied textures must remain alive and reusable in a new target.
      final rt2 = await app.createRenderTarget(16, 16, color: callerColor, depth: callerDepth);
      expect(await (await rt2.getColorTexture()).getWidth(), 16);
      expect(await (await rt2.getDepthTexture())!.getHeight(), 16);
      await rt2.destroy();
      await callerColor.destroy();
      await callerDepth.destroy();
      await app.flush();
    });

    test('mixed ownership destroys only auto-created depth and preserves caller color', () async {
      final callerColor = await app.createTexture(
        16,
        16,
        flags: {
          TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
        },
        textureFormat: TextureFormat.RGBA8,
      );

      final rt1 = await app.createRenderTarget(16, 16, color: callerColor);
      final autoDepth = await rt1.getDepthTexture();
      expect(autoDepth, isNotNull);
      expect(identical(await rt1.getColorTexture(), callerColor), isTrue);

      // Even if caller manually destroys the auto-created depth first,
      // destroyOwnedTextures: true must not double-free it.
      await rt1.destroy(destroyOwnedTextures: true);
      await autoDepth!.destroy();
      await app.flush();

      // Caller color is still alive and reusable.
      final rt2 = await app.createRenderTarget(16, 16, color: callerColor, createDepth: false);
      expect(await rt2.getDepthTexture(), isNull);
      expect(await (await rt2.getColorTexture()).getWidth(), 16);
      await rt2.destroy(destroyOwnedTextures: true);
      await callerColor.destroy();
      await app.flush();
    });

    test('view.getRenderTarget() preserves absent depth semantics', () async {
      final view = await app.createView();
      final rt = await app.createRenderTarget(16, 16, createDepth: false);
      await view.setRenderTarget(rt);

      final retrieved = await view.getRenderTarget();
      expect(retrieved, isNotNull);
      expect(await retrieved!.getDepthTexture(), isNull);
      expect(identical(await retrieved.getColorTexture(), await rt.getColorTexture()), isTrue);

      await view.setRenderTarget(null);
      await app.destroyView(view);
      await rt.destroy(destroyOwnedTextures: true);
      await app.flush();
    });
  });
}
