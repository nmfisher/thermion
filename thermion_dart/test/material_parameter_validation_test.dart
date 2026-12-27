@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper('material_parameter_validation');
  await testHelper.setup();

  group('Material parameter schema and opt-in parameter validation', () {
    late FilamentApp app;

    setUp(() {
      app = FilamentApp.instance!;
      app.validateMaterialParameters = false;
    });

    tearDown(() {
      app.validateMaterialParameters = false;
    });

    test('Material.getName and Material.getParameters return declared uniforms and samplers', () async {
      final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
      final material = await app.createMaterial(bytes);
      addTearDown(material.destroy);

      final name = await material.getName();
      expect(name, isNotEmpty);

      final params = await material.getParameters();
      final color = params.firstWhere((p) => p.name == 'color');
      expect(color.isSampler, isFalse);
      expect(color.isSubpass, isFalse);
      expect(color.type, MaterialParameterType.float4);
      expect(color.count, 1);
      expect(color.typeDescription, 'float4');
    });

    test('validateMaterialParameters defaults to false and catches missing parameters when enabled', () async {
      expect(app.validateMaterialParameters, isFalse);

      final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
      final material = await app.createMaterial(bytes);
      final instance = await material.createInstance();
      addTearDown(() async {
        await instance.destroy();
        await material.destroy();
      });

      final materialName = await material.getName();
      app.validateMaterialParameters = true;
      expect(app.validateMaterialParameters, isTrue);

      await expectLater(
        instance.setParameterFloat('glowColor', 1.0),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains(materialName))
              .having((e) => e.message, 'message', contains('glowColor')),
        ),
      );

      // Valid setter works on first use and on repeated cached calls.
      await instance.setParameterFloat4('color', 1.0, 0.5, 0.25, 1.0);
      await instance.setParameterFloat4('color', 0.2, 0.3, 0.4, 1.0);
    });

    test('catches uniform/sampler and scalar/vector/matrix type mismatches with descriptive errors', () async {
      final ubershader = await app.createUbershaderMaterialInstance(
        unlit: true,
        hasBaseColorTexture: true,
        baseColorUV: 0,
      );
      final texture = await app.createTexture(4, 4, textureFormat: TextureFormat.RGBA8);
      final sampler = await app.createTextureSampler();
      addTearDown(() async {
        await ubershader.destroy();
        await sampler.dispose();
        await texture.destroy();
      });

      app.validateMaterialParameters = true;

      // Sampler set as float.
      await expectLater(
        ubershader.setParameterFloat('baseColorMap', 1.0),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains('baseColorMap'))
              .having((e) => e.message, 'message', contains('sampler2d'))
              .having((e) => e.message, 'message', contains('float')),
        ),
      );

      // Float4 uniform set as texture sampler.
      await expectLater(
        ubershader.setParameterTexture('baseColorFactor', texture, sampler),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains('baseColorFactor'))
              .having((e) => e.message, 'message', contains('float4'))
              .having((e) => e.message, 'message', contains('sampler')),
        ),
      );

      // Float4 uniform set as float3 / int / bool / mat3 / mat4.
      await expectLater(
        ubershader.setParameterFloat3('baseColorFactor', 1, 0, 0),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains('float4'))
              .having((e) => e.message, 'message', contains('float3')),
        ),
      );
      await expectLater(
        ubershader.setParameterInt('baseColorFactor', 1),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('int'))),
      );
      await expectLater(
        ubershader.setParameterBool('baseColorFactor', true),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('bool'))),
      );
      await expectLater(
        ubershader.setParameterMat3('baseColorFactor', Matrix3.identity()),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('mat3'))),
      );
      await expectLater(
        ubershader.setParameterMat4('baseColorFactor', Matrix4.identity()),
        throwsA(isA<ArgumentError>().having((e) => e.message, 'message', contains('mat4'))),
      );

      // Valid calls on ubershader pass validation.
      await ubershader.setParameterFloat4('baseColorFactor', 1, 1, 1, 1);
      await ubershader.setParameterInt('baseColorIndex', 0);
      await ubershader.setParameterTexture('baseColorMap', texture, sampler);
    });

    test('destroying a material evicts its cached parameter schema', () async {
      final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
      final first = await app.createMaterial(bytes);
      final firstParams = await first.getParameters();
      expect(firstParams.any((p) => p.name == 'color'), isTrue);
      await first.destroy();

      final second = await app.createMaterial(bytes);
      addTearDown(second.destroy);
      final secondParams = await second.getParameters();
      expect(secondParams.any((p) => p.name == 'color'), isTrue);

      // Works cleanly with built-in materials when validation is on.
      app.validateMaterialParameters = true;
      final sharpEdge = await app.createBuiltInMaterial(BuiltInMaterial.sharpEdge);
      final sharpEdgeInstance = await sharpEdge.createInstance();
      await sharpEdgeInstance.destroy();
      await sharpEdge.destroy();
    });
  });
}
