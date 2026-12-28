import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("material_builder");
  await testHelper.setup();

  /// Center RGBA of a float capture (512x512 viewport).
  List<double> centerPixel(Uint8List frame) {
    final floats = Float32List.view(frame.buffer, frame.offsetInBytes, frame.lengthInBytes ~/ 4);
    const size = 512;
    final i = ((size ~/ 2) * size + (size ~/ 2)) * 4;
    return [floats[i], floats[i + 1], floats[i + 2], floats[i + 3]];
  }

  test('MaterialBuilder configures options and enforces single-use lifecycle', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final builder = FilamentApp.instance!.createMaterialBuilder()
        ..shadowSamplingQuality(ShadowSamplingQuality.hard)
        ..sphericalHarmonicsBandCount(1)
        ..uboBatching(UboBatchingMode.disabled)
        ..constantBool('enableFeature', true)
        ..constantInt('mode', 2)
        ..constantFloat('scale', 1.5);

      expect(() => builder.package(Uint8List(0)), throwsFormatException);
      builder.dispose();
      expect(() => builder.shadowSamplingQuality(ShadowSamplingQuality.low), throwsStateError);
    });
  });

  test('build() requires package() and disposes the builder', () async {
    final builder = FilamentApp.instance!.createMaterialBuilder();
    await expectLater(builder.build(), throwsStateError);
    expect(
      () => builder.shadowSamplingQuality(ShadowSamplingQuality.low),
      throwsStateError,
      reason: 'a failed build must still release the native builder',
    );
  });

  test('build() rejects stale and malformed packages like createMaterial', () async {
    final validPackage = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');

    final stale = Uint8List.fromList(validPackage);
    ByteData.sublistView(stale).setUint32(12, 69, Endian.little);
    for (final bytes in [
      stale,
      Uint8List.fromList([1, 2, 3]), // no metadata at all
    ]) {
      final builder = FilamentApp.instance!.createMaterialBuilder()..package(bytes);
      await expectLater(builder.build().timeout(const Duration(seconds: 5)), throwsA(isA<FormatException>()));
      expect(() => builder.dispose(), returnsNormally);
    }
  });

  test('build() takes ownership of the builder while the build is pending', () async {
    final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
    final builder = FilamentApp.instance!.createMaterialBuilder()..package(bytes);
    final pending = builder.build();

    // The builder is consumed synchronously: none of these may reach the
    // native builder the queued build is still using.
    expect(() => builder.package(bytes), throwsStateError);
    expect(() => builder.shadowSamplingQuality(ShadowSamplingQuality.low), throwsStateError);
    await expectLater(builder.build(), throwsStateError);
    expect(() => builder.dispose(), returnsNormally);

    final material = await pending.timeout(const Duration(seconds: 5));
    addTearDown(material.destroy);
    expect(await material.hasParameter('color'), isTrue);
  });

  test('build() creates a usable material from a packaged fixture', () async {
    final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
    final builder = FilamentApp.instance!.createMaterialBuilder()..package(bytes);
    final material = await builder.build().timeout(const Duration(seconds: 5));
    addTearDown(material.destroy);

    expect(await material.hasParameter('color'), isTrue);
    expect(await material.getBlendingMode(), BlendingMode.OPAQUE);
    // build() consumes the builder.
    expect(() => builder.shadowSamplingQuality(ShadowSamplingQuality.low), throwsStateError);

    final instance = await material.createInstance();
    addTearDown(instance.destroy);
    await instance.setParameterFloat4('color', 1, 0, 0, 1);
  });

  test('build() applies specialization constants', () async {
    final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/test_constants.filamat');

    Future<Material> buildWithConstants({required bool enableFeature, required int mode, required double scale}) async {
      final material =
          await (FilamentApp.instance!.createMaterialBuilder()
                ..package(bytes)
                ..constantBool('enableFeature', enableFeature)
                ..constantInt('mode', mode)
                ..constantFloat('scale', scale))
              .build()
              .timeout(const Duration(seconds: 5));
      addTearDown(material.destroy);
      return material;
    }

    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, 3), focus: Vector3.zero()).execute((result) async {
      Future<List<double>> render(Material material) async {
        final instance = await material.createInstance();
        addTearDown(instance.destroy);
        final cube = await result.viewer.createGeometry(
          GeometryUtils.cube(flipUvs: true),
          materialInstances: [instance],
        );
        await result.viewer.addToScene(cube);
        try {
          // Pixel values are asserted directly; no golden image is written.
          final frame = (await testHelper.capture(result.viewer.view, null)).values.single;
          return centerPixel(frame);
        } finally {
          await result.viewer.destroyAsset(cube);
        }
      }

      // test_constants.mat outputs baseColor = (enableFeature ? scale : 0, mode / 10, 0, 1).
      final enabled = await render(await buildWithConstants(enableFeature: true, mode: 5, scale: 0.8));
      final disabled = await render(await buildWithConstants(enableFeature: false, mode: 5, scale: 0.8));
      // Shader default for scale is 1.0, so a value well below both 0.8 and
      // the default verifies constantFloat() is actually applied.
      final lowScale = await render(await buildWithConstants(enableFeature: true, mode: 5, scale: 0.2));

      expect(enabled[0], greaterThan(0.2), reason: 'enableFeature=true, scale=0.8 should light red');
      expect(enabled[1], greaterThan(0.1), reason: 'mode=5 should give mid green');
      expect(enabled[2], lessThan(0.1), reason: 'blue is always zero in the test material');

      expect(disabled[0], lessThan(0.02), reason: 'enableFeature=false should zero red');
      expect(disabled[1], closeTo(enabled[1], 0.02), reason: 'mode is unchanged between the two builds');
      expect(disabled[2], lessThan(0.1));

      expect(lowScale[0], greaterThan(0.02), reason: 'enableFeature=true, scale=0.2 should still light red');
      expect(
        lowScale[0],
        lessThan(enabled[0] * 0.6),
        reason: 'scale=0.2 must render substantially darker red than scale=0.8 (constantFloat applied)',
      );
      expect(lowScale[1], closeTo(enabled[1], 0.02), reason: 'mode is unchanged between the builds');
    });
  });
}
