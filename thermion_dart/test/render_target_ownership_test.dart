@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_render_target.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_texture.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper('render_target_ownership');
  await testHelper.setup();
  final app = FilamentApp.instance! as FFIFilamentApp;
  tearDownAll(app.destroy);

  group('RenderTarget absent depth and attachment ownership', () {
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

    test('uncached attachments are borrowed and an unresolved depth texture is looked up', () async {
      final owner = await app.createRenderTarget(16, 16) as FFIRenderTarget;
      addTearDown(() => owner.destroy(destroyOwnedTextures: true));
      final alias = FFIRenderTarget(owner.renderTarget, app, hasDepth: true);

      final color = await alias.getColorTexture();
      final depth = await alias.getDepthTexture();
      expect(depth, isNotNull);
      expect(await alias.getColorTexture(), same(color));
      expect(await alias.getDepthTexture(), same(depth));
      expect(color.getNativeHandle(), (await owner.getColorTexture()).getNativeHandle());
      expect(depth!.getNativeHandle(), (await owner.getDepthTexture())!.getNativeHandle());

      await color.destroy();
      await depth.destroy();
      expect(await (await owner.getColorTexture()).getWidth(), 16);
      expect(await (await owner.getDepthTexture())!.getHeight(), 16);
    });

    test('uncached getters fail as soon as target destruction starts', () async {
      final original = await app.createRenderTarget(16, 16, createDepth: false) as FFIRenderTarget;
      final color = await original.getColorTexture();
      addTearDown(color.destroy);
      // Take over destruction of this target through a wrapper with no cached attachments.
      final target = FFIRenderTarget(original.renderTarget, app);
      final completion = target.destroy();
      expect(target.destroy(), same(completion));
      await expectLater(target.getColorTexture(), throwsStateError);
      await expectLater(target.getDepthTexture(), throwsStateError);
      await completion;
    });

    test('owned texture cleanup can be requested after destroying the target', () async {
      final original = await app.createRenderTarget(16, 16) as FFIRenderTarget;
      final color = await original.getColorTexture() as FFITexture;
      final depth = (await original.getDepthTexture())! as FFITexture;
      addTearDown(color.destroy);
      addTearDown(depth.destroy);
      final trackedColor = _TrackingTexture(app, texture: color);
      final trackedDepth = _TrackingTexture(app, texture: depth);
      final target = FFIRenderTarget(
        original.renderTarget,
        app,
        colorTexture: trackedColor,
        depthTexture: trackedDepth,
        ownsColor: true,
        ownsDepth: true,
      );

      await target.destroy();
      expect(trackedColor.destroyCalls, 0);
      expect(trackedDepth.destroyCalls, 0);

      final cleanup = target.destroy(destroyOwnedTextures: true);
      expect(target.destroy(destroyOwnedTextures: true), same(cleanup));
      expect(target.destroy(), same(cleanup));
      expect(trackedColor.destroyCalls, 0);
      await cleanup;
      expect(trackedColor.destroyCalls, 1);
      expect(trackedDepth.destroyCalls, 1);
    });

    test('texture destruction shares completion with concurrent callers', () async {
      final texture = await app.createTexture(16, 16);
      final completion = texture.destroy();
      expect(texture.destroy(), same(completion));
      await completion;
    });

    test('failed creation rolls back both auto-created attachments', () async {
      final error = StateError('could not get the depth handle');
      final color = _TrackingTexture(app);
      final depth = _TrackingTexture(app, handleError: error);
      final failingApp = _RenderTargetCreationApp(app, color, depth);

      await expectLater(failingApp.createRenderTarget(16, 16), throwsA(same(error)));
      expect(color.destroyCalls, 1);
      expect(depth.destroyCalls, 1);
    });

    test('null target result rolls back only auto-created attachments', () async {
      final color = _TrackingTexture(app);
      final callerDepth = _TrackingTexture(app);
      final failingApp = _RenderTargetCreationApp(app, color, callerDepth);

      await expectLater(
        failingApp.createRenderTarget(16, 16, depth: callerDepth),
        throwsA(
          isA<Exception>().having((error) => error.toString(), 'message', contains('Failed to create RenderTarget')),
        ),
      );
      expect(color.destroyCalls, 1);
      expect(callerDepth.destroyCalls, 0);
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

class _TrackingTexture extends FFITexture {
  _TrackingTexture(FFIFilamentApp app, {this.texture, this.handleError})
    : super.borrowed(app.engine, texture?.pointer ?? nullptr, app);

  final FFITexture? texture;
  final Object? handleError;
  int destroyCalls = 0;

  @override
  Pointer<TTexture> getNativeHandle() {
    if (handleError case final error?) throw error;
    return pointer;
  }

  @override
  Future<void> destroy() async {
    destroyCalls++;
    await texture?.destroy();
  }
}

/// Runs the normal creation code against test texture wrappers.
class _RenderTargetCreationApp extends FFIFilamentApp {
  _RenderTargetCreationApp(FFIFilamentApp app, this.color, this.depth)
    : super(
        app.engine,
        nullptr,
        app.renderer,
        nullptr,
        nullptr,
        nullptr,
        app.jobThreadHandle,
        nullptr,
        null,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
      );

  final _TrackingTexture color;
  final _TrackingTexture depth;

  @override
  Future<Texture> createTexture(
    int width,
    int height, {
    int depth = 1,
    int levels = 1,
    Set<TextureUsage> flags = const {TextureUsage.TEXTURE_USAGE_SAMPLEABLE, TextureUsage.TEXTURE_USAGE_UPLOADABLE},
    TextureSamplerType textureSamplerType = TextureSamplerType.SAMPLER_2D,
    TextureFormat textureFormat = TextureFormat.RGBA16F,
    int? importedTextureHandle,
  }) async => textureFormat == TextureFormat.DEPTH32F ? this.depth : color;
}
