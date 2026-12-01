import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("gltf");

  await testHelper.setup();

  test('sync load/remove glb', () async {
    await ViewerBuilder(testHelper).addSun().execute((result) async {
      var asset = await result.viewer.loadGltf("file://${testHelper.assetsDir}/cube.glb");

      await testHelper.capture(result.viewer.view, "glb_loaded");
      await result.viewer.removeFromScene(asset);
      await testHelper.capture(result.viewer.view, "glb_removed");
    });
  });

  test('sync load/remove gltf from uri', () async {
    await ViewerBuilder(testHelper).addSun().execute((result) async {
      var asset = await result.viewer.loadGltf("file://${testHelper.assetsDir}/cube.gltf");

      await testHelper.capture(result.viewer.view, "gltf_loaded");
      await result.viewer.removeFromScene(asset);
      await testHelper.capture(result.viewer.view, "gltf_removed");
    });
  });

  test('async load/remove gltf from uri', () async {
    await ViewerBuilder(testHelper).addSun().execute((result) async {
      var asset = await result.viewer.loadGltf("file://${testHelper.assetsDir}/cube.gltf", loadAsync: true);
      await testHelper.capture(result.viewer.view, "gltf_async_loaded");
      await result.viewer.removeFromScene(asset);
      await testHelper.capture(result.viewer.view, "gltf_async_removed");
    });
  });

  test('sync load/remove gltf from buffer', () async {
    await ViewerBuilder(testHelper).addSun().execute((result) async {
      var assetData = File("${testHelper.assetsDir}/cube.gltf").readAsBytesSync();
      var asset = await result.viewer.loadGltfFromBuffer(
        assetData,
        resourceUri: "${testHelper.assetsDir}",
        loadResourcesAsync: false,
      );
      await testHelper.capture(result.viewer.view, "gltf_load_from_buffer");
      await result.viewer.removeFromScene(asset);
      await testHelper.capture(result.viewer.view, "gltf_load_from_buffer_removed");
    });
  });

  for (final webp in [false, true]) {
    // Run against the candidate Filament archives with the pubspec WebP
    // setting and the expected result set to the same value.
    test('renders the ${webp ? 'WebP texture' : 'PNG fallback'}', () async {
      final assetPath = testHelper.assetsDir;
      final gltf = jsonDecode(await File('$assetPath/cube.gltf').readAsString()) as Map<String, dynamic>;
      final geometry = base64Encode(await File('$assetPath/cube.bin').readAsBytes());
      gltf['buffers'][0]['uri'] = 'data:application/octet-stream;base64,$geometry';
      gltf['extensionsUsed'] = ['KHR_materials_unlit', 'EXT_texture_webp'];
      gltf['images'] = [
        {
          'uri':
              'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGP8zwACTGCSAQANHQEDgslx/wAAAABJRU5ErkJggg==',
        },
        {'uri': 'data:image/webp;base64,UklGRhwAAABXRUJQVlA4TA8AAAAvAUAAAAfQ/4j+ByKi/wEA'},
      ];
      gltf['textures'] = [
        {
          'source': 0,
          'extensions': {
            'EXT_texture_webp': {'source': 1},
          },
        },
      ];
      gltf['materials'] = [
        {
          'pbrMetallicRoughness': {
            'baseColorTexture': {'index': 0},
          },
          'extensions': {'KHR_materials_unlit': <String, Object>{}},
        },
      ];

      const size = 128;
      await ViewerBuilder(
        testHelper,
      ).setRenderTargetEnabled(true).setViewportDimensions(size, size).setCameraLookAt(Vector3(0, 0, 5)).execute((
        result,
      ) async {
        final viewer = result.viewer;
        await viewer.loadGltfFromBuffer(Uint8List.fromList(utf8.encode(jsonEncode(gltf))), loadResourcesAsync: true);
        final frame = (await testHelper.capture(viewer.view, null, pixelDataType: PixelDataType.UBYTE)).values.first;
        const center = ((size ~/ 2) * size + size ~/ 2) * 4;
        final red = frame[center];
        final green = frame[center + 1];
        expect(webp ? green - red : red - green, greaterThan(40), reason: 'center pixel R=$red G=$green');
      });
    }, skip: Platform.environment['THERMION_TEST_WEBP'] != '$webp');
  }
}
