import 'package:image/image.dart' as img;
import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_ktx1_bundle.dart';
import 'package:thermion_dart/src/utils/src/geometry/utils.dart';
import 'package:thermion_dart/src/viewer/viewer.dart';
import 'package:vector_math/vector_math_64.dart' show Matrix4;
import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("images");
  await testHelper.setup();
  test('decode PNG converts RGB to linear and preserves alpha when requested', () async {
    final png = img.Image(width: 1, height: 1, numChannels: 4);
    png.setPixelRgba(0, 0, 128, 64, 32, 96);
    final encoded = img.encodePng(png);

    for (final alpha in [false, true]) {
      final image = await FilamentApp.instance!.decodeImage(encoded, requireAlpha: alpha);
      try {
        expect(await image.getChannels(), alpha ? 4 : 3);
        expect(
          await image.getData(),
          orderedEquals([
            closeTo(0.215861, 0.001),
            closeTo(0.051269, 0.001),
            closeTo(0.014444, 0.001),
            if (alpha) closeTo(96 / 255, 0.001),
          ]),
        );
      } finally {
        await image.destroy();
      }
    }
  });

  test('decode PNG with srgb: false preserves raw channel values', () async {
    final png = img.Image(width: 1, height: 1, numChannels: 4);
    png.setPixelRgba(0, 0, 128, 64, 32, 96);
    final encoded = img.encodePng(png);

    for (final alpha in [false, true]) {
      final image = await FilamentApp.instance!.decodeImage(encoded, requireAlpha: alpha, srgb: false);
      try {
        expect(await image.getChannels(), alpha ? 4 : 3);
        expect(
          await image.getData(),
          orderedEquals([
            closeTo(128 / 255, 0.001),
            closeTo(64 / 255, 0.001),
            closeTo(32 / 255, 0.001),
            if (alpha) closeTo(96 / 255, 0.001),
          ]),
        );
      } finally {
        await image.destroy();
      }
    }
  });

  test('decode snapshots a sliced input before returning to the caller', () async {
    final png = img.encodePng(img.Image(width: 3, height: 2));
    final storage = Uint8List(65536 + 8)..setRange(8, 8 + png.length, png);
    final bytes = Uint8List.sublistView(storage, 8);
    final pending = FilamentApp.instance!.decodeImage(bytes, name: 'texture.png');
    bytes.fillRange(0, bytes.length, 0);
    final image = await pending;
    try {
      expect(await image.getWidth(), 3);
      expect(await image.getHeight(), 2);
    } finally {
      await image.destroy();
    }
    await expectLater(FilamentApp.instance!.decodeImage(bytes), throwsA(isA<Exception>()));
  });

  test('decode KTX and read spherical harmonics', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final ktx1Data = await loadResourceBytes("${testHelper.assetsDir}/default_env_ibl.ktx");
      final bundle = await FFIKtx1Bundle.create(FilamentApp.instance! as FFIFilamentApp, ktx1Data);
      final harmonics = bundle.getSphericalHarmonics();
      expect(harmonics, hasLength(27));
      expect(harmonics.every((value) => value.isFinite), isTrue);
      expect(harmonics.any((value) => value.abs() > 1e-6), isTrue);
      await bundle.destroy();
    });
  });

  test('set background color', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final scene = await result.viewer.view.getScene();
      final skybox = await FilamentApp.instance!.createColoredSkybox(r: 0, g: 1, b: 0, a: 1);
      await scene.setSkybox(skybox);
      await testHelper.capture(result.viewer.view, "background_green");
      await skybox.setColor(1, 0, 0, 1);
      await testHelper.capture(result.viewer.view, "background_red");
    });
  });

  test('set background image from PNG', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      await result.viewer.setBackgroundImage("file://${testHelper.assetsDir}/cube_texture_512x512.png");
      await testHelper.capture(result.viewer.view, "background_png_image");
    });
  });

  test('depth preview respects visibility and transformed texture bounds', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final viewer = result.viewer;
      await viewer.setBackgroundImage("file://${testHelper.assetsDir}/green_12x12.png");
      final quad = await viewer.getBackgroundImage();
      final instance = await quad.getMaterialInstanceAt();
      await instance.setParameterInt('isDepthTexture', 1);
      await quad.setBackgroundColor(0, 0, 1, 1);

      Future<List<double>> centerRgb() async {
        final buffer = (await testHelper.capture(viewer.view, null)).values.single;
        final viewport = await viewer.view.getViewport();
        final center = ((viewport.height ~/ 2) * viewport.width + viewport.width ~/ 2) * 4;
        final pixels = buffer.buffer.asFloat32List(buffer.offsetInBytes, buffer.lengthInBytes ~/ 4);
        return pixels.sublist(center, center + 3);
      }

      // The green texture has zero red depth, so it appears white.
      expect(await centerRgb(), everyElement(greaterThan(0.95)));
      await quad.setTransform(Matrix4.translationValues(2, 0, 0));
      final outside = await centerRgb();
      expect(outside[0], lessThan(0.05));
      expect(outside[1], lessThan(0.05));
      expect(outside[2], greaterThan(0.95));

      await quad.setTransform(Matrix4.identity());
      await quad.hideImage();
      expect(await centerRgb(), orderedEquals(outside));
    });
  });

  test('move textured quad from near plane to far plane', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      await result.viewer.setBackgroundImage("file://${testHelper.assetsDir}/background.ktx");
      final quad = await result.viewer.getBackgroundImage();
      // add a cube so we can check our depth parameters
      final asset = await result.viewer.createGeometry(GeometryUtils.cube());
      // render image at far plane
      await quad.setDepth(0.0);
      await testHelper.capture(result.viewer.view, "textured_quad_far_plane");
      // render the quad at the near plane
      await quad.setDepth(1.0);
      await testHelper.capture(result.viewer.view, "textured_quad_near_plane");

      // set the clear color so we can confirm it's definitely removed
      await FilamentApp.instance!.setClearOptions(0, 0, 1, 0);
      await result.viewer.clearBackgroundImage(destroy: true);

      await testHelper.capture(result.viewer.view, "textured_quad_removed");
    });
  });
}
