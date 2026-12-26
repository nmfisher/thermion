@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'src/test_io.dart';

TextureMipLevel _solidMip(int size, int r, int g, int b) {
  final bytes = Uint8List(size * size * 4);
  for (var i = 0; i < bytes.length; i += 4) {
    bytes[i] = r;
    bytes[i + 1] = g;
    bytes[i + 2] = b;
    bytes[i + 3] = 255;
  }
  return TextureMipLevel(
    data: bytes,
    width: size,
    height: size,
    format: PixelDataFormat.RGBA,
    type: PixelDataType.UBYTE,
  );
}

void main() {
  group('RenderManager.setPostRenderMipmapGeneration', () {
    const size = 64;
    late FilamentApp app;

    setUpAll(() async {
      await FFIFilamentApp.create(
        config: FFIFilamentConfig(backend: defaultTestBackend, loadResource: loadResourceBytes),
      );
      app = FilamentApp.instance!;
    });

    tearDownAll(() => app.destroy());

    (int r, int g, int b) samplePixel(Uint8List rgba, int x, int y) {
      final offset = (y * size + x) * 4;
      return (rgba[offset], rgba[offset + 1], rgba[offset + 2]);
    }

    test('updates LOD 0 and LOD 2 together on the first frame across render, capture, MSAA, and disable', () async {
      final swapChain = await app.createHeadlessSwapChain(size, size);
      final camera = await app.createCamera();
      await camera.setProjection(Projection.Orthographic, -1, 1, -1, 1, 0.1, 10);

      final mipTexture = await app.createTexture(
        size,
        size,
        levels: 4,
        textureFormat: TextureFormat.RGBA8,
        flags: {
          TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
          TextureUsage.TEXTURE_USAGE_UPLOADABLE,
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
          TextureUsage.TEXTURE_USAGE_BLIT_DST,
          TextureUsage.TEXTURE_USAGE_GEN_MIPMAPPABLE,
        },
      );
      final producerTarget = await app.createRenderTarget(size, size, color: mipTexture, createDepth: false);

      final consumerColor = await app.createTexture(
        size,
        size,
        textureFormat: TextureFormat.RGBA8,
        flags: {
          TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT,
          TextureUsage.TEXTURE_USAGE_SAMPLEABLE,
          TextureUsage.TEXTURE_USAGE_BLIT_SRC,
        },
      );
      final consumerTarget = await app.createRenderTarget(size, size, color: consumerColor, createDepth: false);

      final producerView = await app.createView(createScene: true);
      final producerScene = await producerView.getScene();
      await producerView.setCamera(camera);
      await producerView.setViewport(size, size);
      await producerView.setRenderTarget(producerTarget);
      await producerView.setBlendMode(BlendMode.opaque);
      await producerView.setPostProcessing(false);
      await producerView.setAntiAliasing(false, false, false);

      final consumerView = await app.createView(createScene: true);
      final consumerScene = await consumerView.getScene();
      await consumerView.setCamera(camera);
      await consumerView.setViewport(size, size);
      await consumerView.setRenderTarget(consumerTarget);
      await consumerView.setBlendMode(BlendMode.opaque);
      await consumerView.setPostProcessing(false);
      await consumerView.setAntiAliasing(false, false, false);
      await consumerView.setFrustumCullingEnabled(false);

      final sampler = await app.createTextureSampler(
        minFilter: TextureMinFilter.NEAREST_MIPMAP_NEAREST,
        magFilter: TextureMagFilter.NEAREST,
        wrapS: TextureWrapMode.REPEAT,
        wrapT: TextureWrapMode.REPEAT,
      );
      final ubershader = await app.createUbershaderMaterial(unlit: true, hasBaseColorTexture: true, baseColorUV: 0);
      await ubershader.setBaseColorFactor(1.0, 1.0, 1.0, 1.0);
      await ubershader.setBaseColorUV(0);
      await ubershader.setBaseColorTexture(mipTexture, sampler);
      await ubershader.materialInstance.setCullingMode(CullingMode.NONE);

      // Left half [-1, 0]: 32x64 px sampling U=[0, 0.5], V=[0, 1] => 1 texel/px => LOD 0.
      // Right half [0, 1]: 32x64 px sampling U=[0, 2.0], V=[0, 4.0] => 4 texels/px => LOD 2.
      final splitQuad = Geometry(
        Float32List.fromList([
          // Left quad (LOD 0)
          -1, -1, -2, 0, -1, -2, 0, 1, -2, -1, 1, -2,
          // Right quad (LOD 2)
          0, -1, -2, 1, -1, -2, 1, 1, -2, 0, 1, -2,
        ]),
        Uint16List.fromList([0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7]),
        uvs: Float32List.fromList([0.0, 0.0, 0.5, 0.0, 0.5, 1.0, 0.0, 1.0, 0.0, 0.0, 2.0, 0.0, 2.0, 4.0, 0.0, 4.0]),
        indexType: IndexType.USHORT,
      );
      final quadAsset = await app.createGeometry(splitQuad, materialInstances: [ubershader.materialInstance]);
      await consumerScene.add(quadAsset);

      final redSkybox = await app.createColoredSkybox(r: 1.0, g: 0.0, b: 0.0, a: 1.0);
      final blueSkybox = await app.createColoredSkybox(r: 0.0, g: 0.0, b: 1.0, a: 1.0);
      final greenSkybox = await app.createColoredSkybox(r: 0.0, g: 1.0, b: 0.0, a: 1.0);

      try {
        await app.renderManager.setAttachments(swapChain, [
          (view: producerView, order: 0),
          (view: consumerView, order: 1),
        ]);

        // Prime all mip levels to green so stale LOD 2 is unmistakably green.
        await mipTexture.setMipChain([
          _solidMip(64, 0, 255, 0),
          _solidMip(32, 0, 255, 0),
          _solidMip(16, 0, 255, 0),
          _solidMip(8, 0, 255, 0),
        ]);

        // Control: WITHOUT post-render mipmap generation, LOD 0 is red while LOD 2 stays stale green.
        await producerScene.setSkybox(redSkybox);
        await app.renderManager.render();
        var consumerPixels = (await app.capture(
          swapChain,
          view: consumerView,
          render: false,
          pixelDataType: PixelDataType.UBYTE,
        )).single.$2;
        var left = samplePixel(consumerPixels, 16, 32);
        var right = samplePixel(consumerPixels, 48, 32);
        expect(left.$1, greaterThan(200), reason: 'control LOD 0 should be red');
        expect(right.$2, greaterThan(200), reason: 'control LOD 2 should stay stale green');

        // Enable post-render mipmap generation.
        await app.renderManager.setPostRenderMipmapGeneration(producerView, true);

        // Frame 1 (render() path): switch producer to blue -> BOTH halves update on the very first frame.
        await producerScene.setSkybox(blueSkybox);
        await app.renderManager.render();
        consumerPixels = (await app.capture(
          swapChain,
          view: consumerView,
          render: false,
          pixelDataType: PixelDataType.UBYTE,
        )).single.$2;
        left = samplePixel(consumerPixels, 16, 32);
        right = samplePixel(consumerPixels, 48, 32);
        expect(left.$3, greaterThan(200), reason: 'LOD 0 should switch to blue on first frame');
        expect(left.$1, lessThan(20));
        expect(right.$3, greaterThan(200), reason: 'LOD 2 should switch to blue on first frame');
        expect(right.$1, lessThan(20));
        expect(right.$2, lessThan(20));

        // Frame 2 (single-call capture(render: true) path): switch to red -> both halves switch on first capture.
        await producerScene.setSkybox(redSkybox);
        final captured = await app.capture(swapChain, render: true, pixelDataType: PixelDataType.UBYTE);
        consumerPixels = captured.last.$2;
        left = samplePixel(consumerPixels, 16, 32);
        right = samplePixel(consumerPixels, 48, 32);
        expect(left.$1, greaterThan(200), reason: 'capture path LOD 0 should switch to red');
        expect(right.$1, greaterThan(200), reason: 'capture path LOD 2 should switch to red');
        expect(right.$3, lessThan(20));

        // Frame 3 (4x MSAA resolve on producer): switch to blue -> both halves switch on first frame.
        await producerView.setMultiSampleAntiAliasingOptions(const MultiSampleAntiAliasingOptions(sampleCount: 4));
        await producerView.setAntiAliasing(true, false, false);
        await producerScene.setSkybox(blueSkybox);
        await app.renderManager.render();
        consumerPixels = (await app.capture(
          swapChain,
          view: consumerView,
          render: false,
          pixelDataType: PixelDataType.UBYTE,
        )).single.$2;
        left = samplePixel(consumerPixels, 16, 32);
        right = samplePixel(consumerPixels, 48, 32);
        expect(left.$3, greaterThan(200), reason: 'MSAA LOD 0 should switch to blue');
        expect(right.$3, greaterThan(200), reason: 'MSAA LOD 2 should switch to blue');
        await producerView.setAntiAliasing(false, false, false);

        // Frame 4 (disabled producer): changing skybox to green while non-renderable leaves both halves blue.
        await app.renderManager.setRenderable(producerView, false);
        await producerScene.setSkybox(greenSkybox);
        await app.renderManager.render();
        consumerPixels = (await app.capture(
          swapChain,
          view: consumerView,
          render: false,
          pixelDataType: PixelDataType.UBYTE,
        )).single.$2;
        left = samplePixel(consumerPixels, 16, 32);
        right = samplePixel(consumerPixels, 48, 32);
        expect(left.$3, greaterThan(200), reason: 'disabled producer must keep previous LOD 0');
        expect(right.$3, greaterThan(200), reason: 'disabled producer must keep previous LOD 2');
        expect(right.$2, lessThan(20));
      } finally {
        await app.renderManager.detachAll(swapChain);
        await app.renderManager.setPostRenderMipmapGeneration(producerView, false);
        await producerScene.setSkybox(null);
        await redSkybox.destroy();
        await blueSkybox.destroy();
        await greenSkybox.destroy();
        await consumerScene.remove(quadAsset);
        await app.destroyAsset(quadAsset);
        await ubershader.materialInstance.destroy();
        await sampler.dispose();
        await app.destroyView(producerView);
        await app.destroyView(consumerView);
        await app.destroyScene(producerScene);
        await app.destroyScene(consumerScene);
        await producerTarget.destroy();
        await consumerTarget.destroy();
        await mipTexture.destroy();
        await consumerColor.destroy();
        await camera.destroy();
        await app.destroySwapChain(swapChain);
      }
    });

    test('rejects mipmapped target without GEN_MIPMAPPABLE and skips single-level targets safely', () async {
      final swapChain = await app.createHeadlessSwapChain(16, 16);
      final camera = await app.createCamera();
      final missingFlagTex = await app.createTexture(
        16,
        16,
        levels: 3,
        textureFormat: TextureFormat.RGBA8,
        flags: {TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT, TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
      );
      final singleLevelTex = await app.createTexture(
        16,
        16,
        levels: 1,
        textureFormat: TextureFormat.RGBA8,
        flags: {TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT, TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
      );
      final missingFlagRt = await app.createRenderTarget(16, 16, color: missingFlagTex, createDepth: false);
      final singleLevelRt = await app.createRenderTarget(16, 16, color: singleLevelTex, createDepth: false);
      final view = await app.createView(createScene: true);
      final scene = await view.getScene();
      await view.setCamera(camera);
      await view.setViewport(16, 16);
      await view.setPostProcessing(false);

      try {
        await view.setRenderTarget(missingFlagRt);
        await expectLater(app.renderManager.setPostRenderMipmapGeneration(view, true), throwsStateError);

        // Single-level target is allowed to opt in and safely skipped during render.
        await view.setRenderTarget(singleLevelRt);
        await app.renderManager.setPostRenderMipmapGeneration(view, true);
        await app.renderManager.attach(view, swapChain);
        await app.renderManager.render();
      } finally {
        await app.renderManager.detachAll(swapChain);
        await app.destroyView(view);
        await app.destroyScene(scene);
        await missingFlagRt.destroy();
        await singleLevelRt.destroy();
        await missingFlagTex.destroy();
        await singleLevelTex.destroy();
        await camera.destroy();
        await app.destroySwapChain(swapChain);
      }
    });
  });
}
