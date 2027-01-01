@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_material.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper('material_parameter_validation');
  await testHelper.setup();
  tearDownAll(FilamentApp.instance!.destroy);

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
      final material = await app.createBuiltInMaterial(BuiltInMaterial.image);
      addTearDown(material.destroy);

      final name = await material.getName();
      expect(name, 'Image');

      final params = await material.getParameters();
      final color = params.singleWhere((p) => p.name == 'backgroundColor');
      expect(color.isSampler, isFalse);
      expect(color.isSubpass, isFalse);
      expect(color.type, MaterialParameterType.float4);
      expect(color.count, 1);
      expect(color.typeDescription, 'float4');

      final sampler = params.singleWhere((p) => p.name == 'image');
      expect(sampler.isSampler, isTrue);
      expect(sampler.isSubpass, isFalse);
      expect(sampler.samplerType, TextureSamplerType.SAMPLER_2D);
      expect(sampler.type, isNull);
      expect(sampler.typeDescription, 'sampler2d');
    });

    test('float3 array metadata and bounds are checked on first use and after caching', () async {
      final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/interactive_snow.filamat');
      final material = await app.createMaterial(bytes);
      addTearDown(material.destroy);
      final instance = await material.createInstance();
      addTearDown(instance.destroy);

      final param = (await material.getParameters()).singleWhere((p) => p.name == 'footprints');
      expect(param.isSampler, isFalse);
      expect(param.type, MaterialParameterType.float3);
      expect(param.count, 12);
      expect(param.typeDescription, 'float3[12]');

      app.validateMaterialParameters = true;
      final value = Vector3.zero();
      final fullArray = List.filled(param.count, value);
      final overflow = [...fullArray, value];
      for (final cached in [false, true]) {
        if (cached) {
          await instance.setParameterFloat3Array(param.name, fullArray);
        }
        for (final array in [overflow, <Vector3>[]]) {
          await expectLater(
            instance.setParameterFloat3Array(param.name, array),
            throwsA(
              isA<ArgumentError>()
                  .having((e) => e.message, 'message', contains(param.name))
                  .having((e) => e.message, 'message', contains('received ${array.length} elements')),
            ),
          );
        }
      }
      await instance.setParameterFloat3Array(param.name, [value]);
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

    test('typed ubershader emissive setters use the declared parameter types', () async {
      final ubershader = await app.createUbershaderMaterial();
      addTearDown(ubershader.materialInstance.destroy);

      app.validateMaterialParameters = true;

      // Confirm the guard is active: emissiveFactor is float3, not float4.
      await expectLater(
        ubershader.materialInstance.setParameterFloat4('emissiveFactor', 1, 0, 0, 1),
        throwsA(
          isA<ArgumentError>()
              .having((e) => e.message, 'message', contains('emissiveFactor'))
              .having((e) => e.message, 'message', contains('float3'))
              .having((e) => e.message, 'message', contains('float4')),
        ),
      );

      // The old typed wrapper failed here by sending float4 to emissiveFactor.
      // The fourth argument now maps to the separate emissiveStrength float.
      await ubershader.setEmissiveFactor(0.8, 0.12, 0.02, 2.0);
    });

    test('destroying a material evicts its cached parameter schema', () async {
      final ffiApp = app as FFIFilamentApp;
      final bytes = await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat');
      final first = await app.createMaterial(bytes) as FFIMaterial;
      final firstHandle = first.getNativeHandle();
      final firstParams = await first.getParameters();
      final cachedParams = await first.getParameters();
      await first.destroy();

      expect(firstParams.any((p) => p.name == 'color'), isTrue);
      expect(cachedParams, same(firstParams));
      // The cache lookup uses the handle as a key and does not dereference it.
      expect(ffiApp.getCachedMaterialParameterSchema(firstHandle), isNull);

      final second = await app.createBuiltInMaterial(BuiltInMaterial.image);
      addTearDown(second.destroy);
      final secondParams = await second.getParameters();
      expect(secondParams, isNot(same(firstParams)));
      expect(secondParams.any((p) => p.name == 'image'), isTrue);
    });

    test('built-in material instance defaults pass validation', () async {
      app.validateMaterialParameters = true;
      final sharpEdge = await app.createBuiltInMaterial(BuiltInMaterial.sharpEdge);
      final sharpEdgeInstance = await sharpEdge.createInstance();
      await sharpEdgeInstance.destroy();
      await sharpEdge.destroy();
    });
  });
}
