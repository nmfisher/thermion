@Timeout(const Duration(seconds: 120))
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

void main() {
  test('destroying an older engine preserves the default app for new viewers', () async {
    final config = FilamentConfig(backend: Platform.isMacOS ? Backend.METAL : Backend.DEFAULT);
    final first = await FilamentApp.create(config: config);
    late final FilamentApp second;
    try {
      second = await FilamentApp.create(config: config, destroyExisting: false);
      addTearDown(second.destroy);
    } finally {
      await first.destroy();
    }

    expect(FilamentApp.instance, same(second));
    final viewer = await ThermionViewer.create();
    addTearDown(viewer.dispose);
    expect(viewer.app, same(second));
  });

  group('Public thermion_dart barrel exports and entry points', () {
    late FilamentApp app;

    setUpAll(() async {
      app = await FilamentApp.create(
        config: FilamentConfig(
          backend: Platform.isMacOS ? Backend.METAL : Backend.DEFAULT,
          loadResource: (uri) async {
            final path = uri.startsWith('file://') ? Uri.parse(uri).toFilePath() : uri;
            return File(path).readAsBytes();
          },
        ),
      );
    });

    tearDownAll(() async {
      await app.destroy();
    });

    test('FilamentApp.create and ThermionViewer.create work without src/ imports', () async {
      expect(identical(FilamentApp.instance, app), isTrue);

      final viewer = await ThermionViewer.create(app: app);
      addTearDown(viewer.dispose);

      final Scene viewerScene = await viewer.view.getScene();
      expect(viewerScene, isNotNull);

      final Scene standaloneScene = await app.createScene();
      await app.destroyScene(standaloneScene);
    });

    test('TypedDataPass and TypedDataListPass extensions are publicly exported', () async {
      final input = Uint8List.fromList([1, 2, 3, 4]);
      final sum = await input.pass((bytes) => bytes.fold<int>(0, (a, b) => a + b));
      expect(sum, 10);

      final output = Uint8List(4);
      await output.passOutput((bytes) {
        bytes[0] = 9;
        bytes[3] = 42;
      });
      expect(output, [9, 0, 0, 42]);

      final listSum = await <TypedData>[
        Uint8List.fromList([1, 2]),
        Uint8List.fromList([3, 4]),
      ].pass((views) => views.expand((v) => v).fold<int>(0, (a, b) => a + b));
      expect(listSum, 10);
    });

    test('createKtx1Bundle and IndirectLight factories work via public FilamentApp', () async {
      final iblFile = File('../examples/assets/default_env_ibl.ktx');
      expect(iblFile.existsSync(), isTrue);

      final Ktx1Bundle bundle = await app.createKtx1Bundle(await iblFile.readAsBytes());
      expect(bundle.isCubemap(), isTrue);
      final harmonics = bundle.getSphericalHarmonics();
      expect(harmonics.length, 27);

      final reflectionsTexture = await bundle.createTexture();
      await app.flush();
      await bundle.destroy();

      final IndirectLight iblFromHarmonics = await app.createIndirectLightFromIrradianceHarmonics(
        harmonics,
        reflectionsTexture: reflectionsTexture,
        intensity: 20000,
      );
      final Scene scene = await app.createScene();
      await scene.setIndirectLight(iblFromHarmonics);
      expect(await scene.getIndirectLight(), same(iblFromHarmonics));
      await iblFromHarmonics.rotate(Matrix3.identity());
      await scene.setIndirectLight(null);
      await iblFromHarmonics.destroy();

      final irradianceTex = await app.createTexture(
        1,
        1,
        textureSamplerType: TextureSamplerType.SAMPLER_CUBEMAP,
        textureFormat: TextureFormat.RGBA16F,
        flags: {TextureUsage.TEXTURE_USAGE_SAMPLEABLE},
      );
      final IndirectLight iblFromTexture = await app.createIndirectLightFromIrradianceTexture(
        irradianceTex,
        intensity: 15000,
      );
      await scene.setIndirectLight(iblFromTexture);
      expect(await scene.getIndirectLight(), same(iblFromTexture));
      await scene.setIndirectLight(null);
      await iblFromTexture.destroy();
      await app.destroyScene(scene);
    });
  });
}
