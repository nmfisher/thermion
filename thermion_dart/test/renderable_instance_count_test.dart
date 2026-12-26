@Timeout(const Duration(seconds: 120))
library;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper('renderable_instance_count');
  await testHelper.setup();

  const viewportSize = 512;

  Float32List asFloats(Uint8List bytes) =>
      bytes.buffer.asFloat32List(bytes.offsetInBytes, viewportSize * viewportSize * 4);

  /// Half-open `[x0, x1)` runs along row [y] matching [predicate].
  List<(int, int)> findRunsOnRow(int y, bool Function(int x) predicate, {int minWidth = 4}) {
    final runs = <(int, int)>[];
    var start = -1;
    for (var x = 0; x < viewportSize; x++) {
      final hit = predicate(x);
      if (hit && start < 0) {
        start = x;
      } else if (!hit && start >= 0) {
        if (x - start >= minWidth) {
          runs.add((start, x));
        }
        start = -1;
      }
    }
    if (start >= 0 && viewportSize - start >= minWidth) {
      runs.add((start, viewportSize));
    }
    return runs;
  }

  /// Finds the row inside [yRange] that yields the largest number of matching
  /// runs (breaking ties by largest total matched pixel count).
  int? findBestRow(bool Function(int x, int y) predicate, {int minWidth = 4}) {
    int? bestRow;
    var bestRunCount = 0;
    var bestPixels = 0;
    for (var y = 0; y < viewportSize; y++) {
      final runs = findRunsOnRow(y, (x) => predicate(x, y), minWidth: minWidth);
      final total = runs.fold<int>(0, (sum, r) => sum + (r.$2 - r.$1));
      if (runs.length > bestRunCount || (runs.length == bestRunCount && total > bestPixels)) {
        bestRunCount = runs.length;
        bestPixels = total;
        bestRow = y;
      }
    }
    return bestRunCount > 0 ? bestRow : null;
  }

  double luminance(Float32List pixels, int x, int y) {
    final i = (y * viewportSize + x) * 4;
    return 0.2126 * pixels[i] + 0.7152 * pixels[i + 1] + 0.0722 * pixels[i + 2];
  }

  bool isRedQuadPixel(Float32List pixels, int x, int y) {
    final i = (y * viewportSize + x) * 4;
    return pixels[i] > 0.65 && pixels[i + 1] < 0.25 && pixels[i + 2] < 0.25;
  }

  test('manual instancing setInstanceCount(3 -> 0 -> 2) updates color and shadow passes', () async {
    await ViewerBuilder(testHelper)
        .setBackgroundColor(kBlue)
        .setPostProcessing(true)
        .setRenderTargetEnabled(true)
        .setShadowsEnabled(true)
        .setShadowType(ShadowType.PCF)
        .setCameraLookAt(Vector3(1.0, 3.2, 4.2), focus: Vector3(1.0, 0.2, 0.0))
        .addSun(intensity: 100000, castShadows: true, direction: Vector3(0.0, -1.0, 0.75).normalized())
        .addPlane(position: Vector3(1.0, 0.0, 0.0), receiveShadows: true, castShadows: false, createUbershader: true)
        // Small static lit anchor cube at the far left edge so Filament keeps
        // the directional shadow pass active alongside the unlit instanced
        // solidcolor material; its static shadow cancels out in the frame0 diff.
        .addCube(
          position: Vector3(-2.2, 0.25, -2.0),
          scale: Vector3.all(0.2),
          color: kGreen,
          castShadows: true,
          createUbershader: true,
        )
        .execute((result) async {
          final app = FilamentApp.instance!;
          final rm = app.renderableManager;
          final scene = await result.viewer.view.getScene();

          // solidcolor.filamat has `instanced: true` and shifts each instance
          // along +X by float(getInstanceIndex()).
          final solidColorMat = await app.createMaterial(
            await loadResourceBytes('${testHelper.materialAssetsDir}/solidcolor.filamat'),
          );
          addTearDown(solidColorMat.destroy);
          final mi = await solidColorMat.createInstance();
          addTearDown(mi.destroy);
          await mi.setParameterFloat4('color', 1.0, 0.0, 0.0, 1.0);

          // Horizontal 0.5x0.5 quad at y=1.1, z=-0.6 so shadows fall forward
          // onto the ground plane cleanly separated from the red quads.
          final vb =
              await (rm.createVertexBufferBuilder()
                    ..bufferCount(1)
                    ..vertexCount(4)
                    ..attribute(VertexAttribute.POSITION, 0, VertexAttributeType.FLOAT3))
                  .build();
          addTearDown(vb.destroy);
          await vb.setBufferAt(
            0,
            Float32List.fromList([
              -0.25, 1.1, -0.85, //
              0.25, 1.1, -0.85,
              0.25, 1.1, -0.35,
              -0.25, 1.1, -0.35,
            ]),
          );
          final ib =
              await (rm.createIndexBufferBuilder()
                    ..indexCount(6)
                    ..bufferType(IndexType.USHORT))
                  .build();
          addTearDown(ib.destroy);
          await ib.setBuffer(Uint16List.fromList([0, 2, 1, 0, 3, 2]));

          final entity = await app.createEntity();
          final expectedAabb = Aabb3.minMax(Vector3(-1.0, 0.0, -2.0), Vector3(4.0, 2.0, 2.0));
          final builder = rm.createBuilder(1)
            ..boundingBox(expectedAabb)
            ..geometry(0, PrimitiveType.TRIANGLES, vb, ib, 0, 6)
            ..material(0, mi)
            ..castShadows(true)
            ..receiveShadows(false)
            ..layerMask(0xFF, 0x05)
            ..instances(3);
          expect(await builder.build(entity), isTrue);
          await scene.addEntity(entity);
          addTearDown(() async {
            await scene.removeEntity(entity);
            await app.destroyEntity(entity);
          });

          expect(await rm.getInstanceCount(entity), 3);
          final frame3 = asFloats((await testHelper.capture(result.viewer.view, 'manual_3'))[result.viewer.view]!);

          // Set instanceCount to 0: skipped in both color and shadow passes.
          await rm.setInstanceCount(entity, 0);
          expect(await rm.getInstanceCount(entity), 0);
          final frame0 = asFloats((await testHelper.capture(result.viewer.view, 'manual_0'))[result.viewer.view]!);

          // Set instanceCount to 2: draws 2 quads and 2 shadows without rebuilding.
          await rm.setInstanceCount(entity, 2);
          expect(await rm.getInstanceCount(entity), 2);
          final frame2 = asFloats((await testHelper.capture(result.viewer.view, 'manual_2'))[result.viewer.view]!);

          // Verify component properties were untouched across instanceCount changes.
          expect(rm.getLayerMask(entity), 0x05);
          expect(rm.isShadowCaster(entity), isTrue);
          final aabb = rm.getAxisAlignedBoundingBox(entity);
          expect(aabb.min.x, closeTo(expectedAabb.min.x, 1e-4));
          expect(aabb.max.x, closeTo(expectedAabb.max.x, 1e-4));
          expect(await rm.getMaterialInstanceAt(entity, 0), isNotNull);

          // Color pass: locate row crossing all 3 red quads in frame3.
          final quadRow = findBestRow((x, y) => isRedQuadPixel(frame3, x, y));
          expect(quadRow, isNotNull, reason: 'expected red instanced quads in frame3');
          expect(findRunsOnRow(quadRow!, (x) => isRedQuadPixel(frame3, x, quadRow)).length, 3);
          expect(findRunsOnRow(quadRow, (x) => isRedQuadPixel(frame0, x, quadRow)), isEmpty);
          expect(findRunsOnRow(quadRow, (x) => isRedQuadPixel(frame2, x, quadRow)).length, 2);

          // Shadow pass: compare ground luminance against unshadowed frame0
          // (excluding any pixels covered by the red quads themselves).
          bool isShadowPixel(Float32List frame, int x, int y) {
            if (isRedQuadPixel(frame3, x, y) || isRedQuadPixel(frame, x, y)) {
              return false;
            }
            return luminance(frame0, x, y) - luminance(frame, x, y) > 0.12;
          }

          final shadowRow = findBestRow((x, y) => isShadowPixel(frame3, x, y));
          expect(shadowRow, isNotNull, reason: 'expected 3 distinct shadows on ground plane in frame3');
          expect(findRunsOnRow(shadowRow!, (x) => isShadowPixel(frame3, x, shadowRow)).length, 3);
          expect(findRunsOnRow(shadowRow, (x) => isShadowPixel(frame0, x, shadowRow)), isEmpty);
          expect(findRunsOnRow(shadowRow, (x) => isShadowPixel(frame2, x, shadowRow)).length, 2);
        });
  });

  test('InstanceBuffer route setInstanceCount(3 -> 0 -> 2) and bounds validation', () async {
    const spacing = 1.2;
    const centreRow = viewportSize ~/ 2;

    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, 4.5), focus: Vector3.zero()).execute((result) async {
      final app = FilamentApp.instance!;
      final rm = app.renderableManager;
      final scene = await result.viewer.view.getScene();

      final material = await app.createMaterial(
        await loadResourceBytes('${testHelper.materialAssetsDir}/proceduralquad.filamat'),
      );
      addTearDown(material.destroy);
      final mi = await material.createInstance();
      addTearDown(mi.destroy);

      final vb =
          await (rm.createVertexBufferBuilder()
                ..bufferCount(0)
                ..vertexCount(6))
              .build();
      addTearDown(vb.destroy);

      final buffer = await rm.createInstanceBuffer(
        3,
        localTransforms: [
          Matrix4.translation(Vector3(-spacing, 0, 0)),
          Matrix4.identity(),
          Matrix4.translation(Vector3(spacing, 0, 0)),
        ],
      );

      final entity = await app.createEntity();
      final extent = spacing + 0.5;
      final builder = rm.createBuilder(1)
        ..boundingBox(Aabb3.minMax(Vector3(-extent, -extent, 0.0), Vector3(extent, extent, 0.0)))
        ..geometryNonIndexed(0, PrimitiveType.TRIANGLES, vb, 0, 6)
        ..material(0, mi)
        ..instances(3, buffer: buffer);
      expect(await builder.build(entity), isTrue);
      await scene.addEntity(entity);

      bool isQuad(Float32List pixels, int x) {
        final i = (centreRow * viewportSize + x) * 4;
        return pixels[i + 2] < 0.5;
      }

      expect(await rm.getInstanceCount(entity), 3);
      final frame3 = asFloats((await testHelper.capture(result.viewer.view, 'buffer_3'))[result.viewer.view]!);
      expect(findRunsOnRow(centreRow, (x) => isQuad(frame3, x)).length, 3);

      await rm.setInstanceCount(entity, 0);
      expect(await rm.getInstanceCount(entity), 0);
      final frame0 = asFloats((await testHelper.capture(result.viewer.view, 'buffer_0'))[result.viewer.view]!);
      expect(findRunsOnRow(centreRow, (x) => isQuad(frame0, x)), isEmpty);

      await rm.setInstanceCount(entity, 2);
      expect(await rm.getInstanceCount(entity), 2);
      final frame2 = asFloats((await testHelper.capture(result.viewer.view, 'buffer_2'))[result.viewer.view]!);
      expect(findRunsOnRow(centreRow, (x) => isQuad(frame2, x)).length, 2);

      // Guardrails reject invalid counts before touching Filament (preventing
      // PreconditionPanic on InstanceBuffer overflow).
      await expectLater(rm.setInstanceCount(entity, -1), throwsArgumentError);
      await expectLater(rm.setInstanceCount(entity, 4), throwsArgumentError);
      await expectLater(rm.setInstanceCount(entity, app.getMaxAutomaticInstances() + 1), throwsArgumentError);
      expect(await rm.getInstanceCount(entity), 2);

      await scene.removeEntity(entity);
      await app.destroyEntity(entity);
      await buffer.destroy();
    });
  });

  test('non-renderable entity returns 0 and manual bounds are validated', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final app = FilamentApp.instance!;
      final rm = app.renderableManager;

      final emptyEntity = await app.createEntity();
      addTearDown(() => app.destroyEntity(emptyEntity));
      expect(await rm.getInstanceCount(emptyEntity), 0);

      final vb =
          await (rm.createVertexBufferBuilder()
                ..bufferCount(0)
                ..vertexCount(6))
              .build();
      addTearDown(vb.destroy);
      final material = await app.createMaterial(
        await loadResourceBytes('${testHelper.materialAssetsDir}/proceduralquad.filamat'),
      );
      addTearDown(material.destroy);
      final mi = await material.createInstance();
      addTearDown(mi.destroy);

      final manualEntity = await app.createEntity();
      addTearDown(() => app.destroyEntity(manualEntity));
      final builder = rm.createBuilder(1)
        ..boundingBox(Aabb3.minMax(Vector3(-1, -1, -1), Vector3(1, 1, 1)))
        ..geometryNonIndexed(0, PrimitiveType.TRIANGLES, vb, 0, 6)
        ..material(0, mi)
        ..instances(1);
      expect(await builder.build(manualEntity), isTrue);

      await expectLater(rm.setInstanceCount(manualEntity, -1), throwsArgumentError);
      await expectLater(rm.setInstanceCount(manualEntity, 32768), throwsArgumentError);
      await rm.setInstanceCount(manualEntity, 32767);
      expect(await rm.getInstanceCount(manualEntity), 32767);
      await rm.setInstanceCount(manualEntity, 0);
      expect(await rm.getInstanceCount(manualEntity), 0);
    });
  });
}
