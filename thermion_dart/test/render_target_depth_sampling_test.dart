@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'src/test_io.dart';

void main() {
  group('RenderTarget hardware depth sampling', () {
    const size = 64;
    late FilamentApp app;

    setUpAll(() async {
      await FFIFilamentApp.create(
        config: FFIFilamentConfig(backend: defaultTestBackend, loadResource: loadResourceBytes),
      );
      app = FilamentApp.instance!;
    });

    tearDownAll(() => app.destroy());

    test('populates sampleable DEPTH32F gradient with opaque blend mode, 1x MSAA, and postProcessing off', () async {
      final swapChain = await app.createHeadlessSwapChain(size, size);
      final camera = await app.createCamera();
      await camera.setProjection(Projection.Orthographic, -1, 1, -1, 1, 0.1, 10.0);

      // Sloping plane: left edge at z = -2 (closer), right edge at z = -6 (farther).
      // Filament uses reversed-Z (near=1, far=0), so sampled depth is larger on
      // the left than on the right.
      final slopeGeo = Geometry(
        Float32List.fromList([-1, -1, -2, 1, -1, -6, 1, 1, -6, -1, 1, -2]),
        Uint16List.fromList([0, 1, 2, 0, 2, 3]),
        indexType: IndexType.USHORT,
      );
      final slopeMat = await app.createUbershaderMaterial(unlit: true);
      await slopeMat.setBaseColorFactor(1.0, 0.0, 0.0, 1.0);
      await slopeMat.materialInstance.setCullingMode(CullingMode.NONE);
      final slopeAsset = await app.createGeometry(slopeGeo, materialInstances: [slopeMat.materialInstance]);

      final sourceTarget = await app.createRenderTarget(size, size);
      final sourceColor = await sourceTarget.getColorTexture();
      final sourceDepth = (await sourceTarget.getDepthTexture())!;

      final producerView = await app.createView(createScene: true);
      final producerScene = await producerView.getScene();
      await producerView.setCamera(camera);
      await producerView.setViewport(size, size);
      await producerView.setRenderTarget(sourceTarget);
      await producerView.setBlendMode(BlendMode.opaque);
      await producerView.setAntiAliasing(false, false, false);
      await producerView.setPostProcessing(false);
      await producerView.setFrustumCullingEnabled(false);
      await producerScene.add(slopeAsset);

      // Second pass samples the hardware DEPTH32F attachment directly into RGBA8.
      final sampler = await app.createTextureSampler(
        minFilter: TextureMinFilter.NEAREST,
        magFilter: TextureMagFilter.NEAREST,
      );
      final readoutMat = await app.createUbershaderMaterial(unlit: true, hasBaseColorTexture: true, baseColorUV: 0);
      await readoutMat.setBaseColorFactor(1.0, 1.0, 1.0, 1.0);
      await readoutMat.setBaseColorUV(0);
      await readoutMat.setBaseColorTexture(sourceDepth, sampler);
      await readoutMat.materialInstance.setCullingMode(CullingMode.NONE);

      final quadGeo = Geometry(
        Float32List.fromList([-1, -1, -2, 1, -1, -2, 1, 1, -2, -1, 1, -2]),
        Uint16List.fromList([0, 1, 2, 0, 2, 3]),
        uvs: Float32List.fromList([0, 0, 1, 0, 1, 1, 0, 1]),
        indexType: IndexType.USHORT,
      );
      final quadAsset = await app.createGeometry(quadGeo, materialInstances: [readoutMat.materialInstance]);

      final readoutTarget = await app.createRenderTarget(size, size, createDepth: false);
      final readoutColor = await readoutTarget.getColorTexture();

      final consumerView = await app.createView(createScene: true);
      final consumerScene = await consumerView.getScene();
      await consumerView.setCamera(camera);
      await consumerView.setViewport(size, size);
      await consumerView.setRenderTarget(readoutTarget);
      await consumerView.setBlendMode(BlendMode.opaque);
      await consumerView.setAntiAliasing(false, false, false);
      await consumerView.setPostProcessing(false);
      await consumerView.setFrustumCullingEnabled(false);
      await consumerScene.add(quadAsset);

      try {
        await app.renderManager.setAttachments(swapChain, [
          (view: producerView, order: 0),
          (view: consumerView, order: 1),
        ]);
        final buffers = await app.capture(swapChain, pixelDataType: PixelDataType.UBYTE);
        final sourceRgba = buffers.first.$2;
        final readoutRgba = buffers.last.$2;

        int redChannel(Uint8List buf, int x) => buf[(size * (size ~/ 2) + x) * 4];
        int greenChannel(Uint8List buf, int x) => buf[(size * (size ~/ 2) + x) * 4 + 1];

        // Confirm geometry actually drew into the source pass.
        expect(redChannel(sourceRgba, 8), greaterThan(240));
        expect(greenChannel(sourceRgba, 8), lessThan(15));
        expect(redChannel(sourceRgba, 56), greaterThan(240));

        // Confirm sampled hardware depth produces a non-zero monotonic gradient
        // (left is closer than right -> larger reversed-Z value on the left).
        final depthLeft = redChannel(readoutRgba, 8) / 255.0;
        final depthRight = redChannel(readoutRgba, 56) / 255.0;
        expect(depthLeft, greaterThan(0.5), reason: 'nearer side depth should be > 0.5 in reversed-Z');
        expect(depthRight, greaterThan(0.2), reason: 'farther side depth should be non-zero');
        expect(depthLeft, greaterThan(depthRight + 0.15), reason: 'sloping plane must produce a depth gradient');
      } finally {
        await app.renderManager.detachAll(swapChain);
        await producerScene.remove(slopeAsset);
        await consumerScene.remove(quadAsset);
        await app.destroyAsset(slopeAsset);
        await app.destroyAsset(quadAsset);
        await slopeMat.materialInstance.destroy();
        await readoutMat.materialInstance.destroy();
        await sampler.dispose();
        await app.destroyView(producerView);
        await app.destroyView(consumerView);
        await app.destroyScene(producerScene);
        await app.destroyScene(consumerScene);
        await sourceTarget.destroy();
        await readoutTarget.destroy();
        await sourceColor.destroy();
        await sourceDepth.destroy();
        await readoutColor.destroy();
        await camera.destroy();
        await app.destroySwapChain(swapChain);
      }
    });
  });
}
