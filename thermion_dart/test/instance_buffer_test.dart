import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';

import 'helpers.dart';

/// Tests for InstanceBuffer: a renderable built with instances(count, buffer)
/// draws each instance offset by an engine-held local transform, so one
/// geometry (one vertex buffer) serves every copy.
///
/// The rendering tests use the attribute-less procedural quad of
/// procedural_renderable_test.dart (examples/assets/proceduralquad.mat): an
/// unlit 1x1 quad in the world XY plane whose material is *not* marked
/// `instanced`, drawn red/green over a blue background. The camera looks down
/// -Z, where the quad spans about 133 pixels at 512x512; rather than assume
/// that, each test measures it from a reference render.
void main() async {
  final testHelper = TestHelper("instance_buffer");
  await testHelper.setup();

  const viewportSize = 512;
  const cameraDistance = 4.5;
  // World-space offset between the three instances: one quad width plus a
  // visible gap.
  const spacing = 1.2;
  const pixelTolerance = 3;
  final centreRow = viewportSize ~/ 2;

  Future<MaterialInstance> loadProceduralQuadMaterial() async {
    final material = await FilamentApp.instance!.createMaterial(
      await loadResourceBytes("${testHelper.materialAssetsDir}/proceduralquad.filamat"),
    );
    return material.createInstance();
  }

  /// Builds an attribute-less vertex buffer: bufferCount(0), no declared
  /// attributes, no uploads (the procedural quad needs no geometry data).
  Future<VertexBuffer> createAttributelessVertexBuffer(int vertexCount) async {
    return (FilamentApp.instance!.renderableManager.createVertexBufferBuilder()
          ..bufferCount(0)
          ..vertexCount(vertexCount))
        .build();
  }

  /// Builds a POSITION-only 1x1 quad for the solid color material.
  Future<VertexBuffer> createQuadVertexBuffer() async {
    final vertexBuffer =
        await (FilamentApp.instance!.renderableManager.createVertexBufferBuilder()
              ..bufferCount(1)
              ..vertexCount(6)
              ..attribute(VertexAttribute.POSITION, 0, VertexAttributeType.FLOAT3))
            .build();
    await vertexBuffer.setBufferAt(
      0,
      Float32List.fromList([
        -0.5, -0.5, 0.0, 0.5, -0.5, 0.0, -0.5, 0.5, 0.0, //
        0.5, -0.5, 0.0, 0.5, 0.5, 0.0, -0.5, 0.5, 0.0,
      ]),
    );
    return vertexBuffer;
  }

  Float32List asFloats(Uint8List bytes) =>
      bytes.buffer.asFloat32List(bytes.offsetInBytes, viewportSize * viewportSize * 4);

  /// Whether a pixel shows a quad (blue channel ~0) or the blue background.
  bool isQuadPixel(Float32List pixels, int x, int y) {
    final i = (y * viewportSize + x) * 4;
    return pixels[i + 2] < 0.5;
  }

  /// The half-open [x0, x1) ranges of quad pixels along row [y].
  List<(int, int)> litRunsOnRow(Float32List pixels, int y) {
    final runs = <(int, int)>[];
    var start = -1;
    for (var x = 0; x < viewportSize; x++) {
      final lit = isQuadPixel(pixels, x, y);
      if (lit && start < 0) {
        start = x;
      }
      if (!lit && start >= 0) {
        runs.add((start, x));
        start = -1;
      }
    }
    if (start >= 0) {
      runs.add((start, viewportSize));
    }
    return runs;
  }

  /// The rows of column [x] that show a quad.
  List<int> litRowsInColumn(Float32List pixels, int x) {
    return [
      for (var y = 0; y < viewportSize; y++)
        if (isQuadPixel(pixels, x, y)) y,
    ];
  }

  double centreOf((int, int) run) => (run.$1 + run.$2 - 1) / 2;
  int widthOf((int, int) run) => run.$2 - run.$1;

  /// Builds one renderable of [count] instances (with [buffer] when given),
  /// adds it to the scene and captures a frame as floats. All instances must
  /// fall inside a bounding box of +/- [extent] (Filament culls them together).
  Future<(Float32List, ThermionEntity)> renderQuad(
    ViewerBuildResult result,
    MaterialInstance material,
    VertexBuffer vertexBuffer, {
    int count = 1,
    InstanceBuffer? buffer,
    double extent = 0.5,
    required String name,
  }) async {
    final app = FilamentApp.instance!;
    final renderableManager = app.renderableManager;
    final entity = await app.createEntity();
    final builder = renderableManager.createBuilder(1)
      ..boundingBox(Aabb3.minMax(Vector3(-extent, -extent, 0.0), Vector3(extent, extent, 0.0)))
      ..geometryNonIndexed(0, PrimitiveType.TRIANGLES, vertexBuffer, 0, 6)
      ..material(0, material);
    if (buffer != null) {
      builder.instances(count, buffer: buffer);
    } else if (count != 1) {
      builder.instances(count);
    }
    expect(await builder.build(entity), true);
    final scene = await result.viewer.view.getScene();
    await scene.addEntity(entity);
    final pixels = asFloats((await testHelper.capture(result.viewer.view, name))[result.viewer.view]!);
    return (pixels, entity);
  }

  /// Removes the renderable before its buffer, as the buffer's contract asks.
  Future dispose(ViewerBuildResult result, ThermionEntity entity, InstanceBuffer? buffer) async {
    final scene = await result.viewer.view.getScene();
    await scene.removeEntity(entity);
    await FilamentApp.instance!.destroyEntity(entity);
    if (buffer != null) {
      await buffer.destroy();
    }
  }

  test('instances(3, buffer) draws the quad at each local transform', () async {
    await ViewerBuilder(testHelper)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, cameraDistance), focus: Vector3.zero())
        .execute((result) async {
          final app = FilamentApp.instance!;
          final renderableManager = app.renderableManager;
          final vertexBuffer = await createAttributelessVertexBuffer(6);
          final material = await loadProceduralQuadMaterial();

          // Reference: one quad, no instancing.
          final (reference, referenceEntity) = await renderQuad(
            result,
            material,
            vertexBuffer,
            name: 'reference_single_quad',
          );
          final referenceRuns = litRunsOnRow(reference, centreRow);
          expect(referenceRuns.length, 1);
          final quadWidth = widthOf(referenceRuns.single);
          final centre = centreOf(referenceRuns.single);
          expect(quadWidth, greaterThan(viewportSize * 0.2));
          await dispose(result, referenceEntity, null);

          final buffer = await renderableManager.createInstanceBuffer(
            3,
            localTransforms: [
              Matrix4.translation(Vector3(-spacing, 0, 0)),
              Matrix4.identity(),
              Matrix4.translation(Vector3(spacing, 0, 0)),
            ],
          );
          expect(buffer.instanceCount, 3);

          final (pixels, entity) = await renderQuad(
            result,
            material,
            vertexBuffer,
            count: 3,
            buffer: buffer,
            extent: spacing + 0.5,
            name: 'three_instances',
          );
          final runs = litRunsOnRow(pixels, centreRow);
          // Three quads, each as wide as the reference, centred one spacing apart.
          expect(runs.length, 3);
          for (var i = 0; i < 3; i++) {
            expect(widthOf(runs[i]), closeTo(quadWidth, pixelTolerance));
            expect(centreOf(runs[i]), closeTo(centre + (i - 1) * spacing * quadWidth, pixelTolerance));
          }
          // Nothing between them.
          expect(runs[1].$1 - runs[0].$2, greaterThan(quadWidth * 0.1));
          expect(runs[2].$1 - runs[1].$2, greaterThan(quadWidth * 0.1));

          await dispose(result, entity, buffer);
          await vertexBuffer.destroy();
        });
  });

  test('setLocalTransforms moves one instance and leaves the others', () async {
    await ViewerBuilder(testHelper)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, cameraDistance), focus: Vector3.zero())
        .execute((result) async {
          final renderableManager = FilamentApp.instance!.renderableManager;
          final vertexBuffer = await createAttributelessVertexBuffer(6);
          final material = await loadProceduralQuadMaterial();

          final buffer = await renderableManager.createInstanceBuffer(
            3,
            localTransforms: [
              Matrix4.translation(Vector3(-spacing, 0, 0)),
              Matrix4.identity(),
              Matrix4.translation(Vector3(spacing, 0, 0)),
            ],
          );
          final (before, entity) = await renderQuad(
            result,
            material,
            vertexBuffer,
            count: 3,
            buffer: buffer,
            extent: spacing + 0.5,
            name: 'before_move',
          );
          final beforeRuns = litRunsOnRow(before, centreRow);
          expect(beforeRuns.length, 3);
          final quadWidth = widthOf(beforeRuns[1]);
          final centre = centreOf(beforeRuns[1]);

          // Move only the middle instance up the y axis, off the centre row.
          await buffer.setLocalTransforms([Matrix4.translation(Vector3(0, spacing, 0))], offset: 1);
          expect(buffer.instanceCount, 3);
          final after = asFloats((await testHelper.capture(result.viewer.view, 'after_move'))[result.viewer.view]!);

          // The left and right instances are unchanged.
          final afterRuns = litRunsOnRow(after, centreRow);
          expect(afterRuns.length, 2);
          expect(afterRuns[0], equals(beforeRuns[0]));
          expect(afterRuns[1], equals(beforeRuns[2]));

          // The middle instance is now entirely above or below the centre row
          // (whichever way the readback is oriented), still one quad tall.
          expect(isQuadPixel(after, centre.round(), centreRow), false);
          final column = litRowsInColumn(after, centre.round());
          expect(column, isNotEmpty);
          final inTopHalf = column.where((y) => y < centreRow).length;
          final inBottomHalf = column.where((y) => y > centreRow).length;
          expect(inTopHalf == 0 || inBottomHalf == 0, true);
          expect(math.max(inTopHalf, inBottomHalf), closeTo(quadWidth, pixelTolerance));

          await dispose(result, entity, buffer);
          await vertexBuffer.destroy();
        });
  });

  test('counts above getMaxAutomaticInstances throw and build nothing', () async {
    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, cameraDistance), focus: Vector3.zero()).execute((
      result,
    ) async {
      final app = FilamentApp.instance!;
      final renderableManager = app.renderableManager;
      final vertexBuffer = await createAttributelessVertexBuffer(6);
      final material = await loadProceduralQuadMaterial();

      final max = app.getMaxAutomaticInstances();
      expect(max, greaterThanOrEqualTo(2));

      // A buffer above the maximum: Filament's builder panics there (it
      // aborts the process with a PreconditionPanic rather than clamping or
      // failing), so the Dart layer rejects the count before reaching it.
      await expectLater(renderableManager.createInstanceBuffer(max + 1), throwsA(isA<ArgumentError>()));
      await expectLater(renderableManager.createInstanceBuffer(0), throwsA(isA<ArgumentError>()));

      // A buffer of exactly max instances, the last one moved to the right.
      final transforms = List.generate(
        max,
        (i) => i == max - 1 ? Matrix4.translation(Vector3(spacing, 0, 0)) : Matrix4.identity(),
      );
      final buffer = await renderableManager.createInstanceBuffer(max, localTransforms: transforms);
      expect(buffer.instanceCount, max);

      // max + 1 instances (65 against a 64-instance buffer): Filament would
      // silently clamp the count to getMaxAutomaticInstances(), so the Dart
      // layer throws instead and nothing is built.
      final entity = await app.createEntity();
      final extent = spacing + 0.5;
      final builder = renderableManager.createBuilder(1)
        ..boundingBox(Aabb3.minMax(Vector3(-extent, -extent, 0.0), Vector3(extent, extent, 0.0)))
        ..geometryNonIndexed(0, PrimitiveType.TRIANGLES, vertexBuffer, 0, 6)
        ..material(0, material);
      expect(() => builder.instances(max + 1, buffer: buffer), throwsA(isA<ArgumentError>()));

      // The rejected call left the builder untouched: the same builder takes
      // the maximum, drawing the centre quad and the moved last instance.
      builder.instances(max, buffer: buffer);
      expect(await builder.build(entity), true);
      final scene = await result.viewer.view.getScene();
      await scene.addEntity(entity);
      final pixels = asFloats((await testHelper.capture(result.viewer.view, 'count_over_max'))[result.viewer.view]!);
      final runs = litRunsOnRow(pixels, centreRow);
      expect(runs.length, 2);
      final quadWidth = widthOf(runs[0]);
      expect(widthOf(runs[1]), closeTo(quadWidth, pixelTolerance));
      expect(centreOf(runs[0]), closeTo(viewportSize / 2, pixelTolerance));
      expect(centreOf(runs[1]), closeTo(viewportSize / 2 + spacing * quadWidth, pixelTolerance));

      await dispose(result, entity, buffer);
      await vertexBuffer.destroy();
    });
  });

  test("a count above the buffer's instanceCount throws and builds nothing", () async {
    await ViewerBuilder(testHelper)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, cameraDistance), focus: Vector3.zero())
        .execute((result) async {
          final app = FilamentApp.instance!;
          final renderableManager = app.renderableManager;
          final vertexBuffer = await createAttributelessVertexBuffer(6);
          final material = await loadProceduralQuadMaterial();

          final buffer = await renderableManager.createInstanceBuffer(3);
          expect(buffer.instanceCount, 3);

          // 5 against a 3-instance buffer: Filament's build() aborts the process
          // on the short buffer (PreconditionPanic), so the Dart layer throws
          // first and nothing is built.
          final entity = await app.createEntity();
          final builder = renderableManager.createBuilder(1)
            ..boundingBox(Aabb3.minMax(Vector3(-0.5, -0.5, 0.0), Vector3(0.5, 0.5, 0.0)))
            ..geometryNonIndexed(0, PrimitiveType.TRIANGLES, vertexBuffer, 0, 6)
            ..material(0, material);
          expect(() => builder.instances(5, buffer: buffer), throwsA(isA<ArgumentError>()));

          // The rejected call left the builder untouched: the same builder takes
          // the buffer's own count and draws its three identity instances.
          builder.instances(3, buffer: buffer);
          expect(await builder.build(entity), true);
          final scene = await result.viewer.view.getScene();
          await scene.addEntity(entity);
          final pixels = asFloats(
            (await testHelper.capture(result.viewer.view, 'count_over_buffer_size'))[result.viewer.view]!,
          );
          final runs = litRunsOnRow(pixels, centreRow);
          expect(runs.length, 1);
          expect(centreOf(runs.single), closeTo(viewportSize / 2, pixelTolerance));

          await dispose(result, entity, buffer);
          await vertexBuffer.destroy();
        });
  });

  test('a count below 1 throws, with or without a buffer', () async {
    final renderableManager = FilamentApp.instance!.renderableManager;
    // Filament would clamp 0 up to 1 and -1 up to the maximum; both routes
    // throw instead, before the builder is touched.
    final buffer = await renderableManager.createInstanceBuffer(2);
    final builder = renderableManager.createBuilder(1);
    expect(() => builder.instances(0), throwsA(isA<ArgumentError>()));
    expect(() => builder.instances(-1), throwsA(isA<ArgumentError>()));
    expect(() => builder.instances(0, buffer: buffer), throwsA(isA<ArgumentError>()));
    expect(() => builder.instances(-1, buffer: buffer), throwsA(isA<ArgumentError>()));
    // The builder is still usable.
    builder.instances(1);
    await buffer.destroy();
  });

  test('setLocalTransforms rejects a negative offset and a range beyond instanceCount', () async {
    final renderableManager = FilamentApp.instance!.renderableManager;
    final buffer = await renderableManager.createInstanceBuffer(3);
    final identity = Matrix4.identity();

    // The whole range, its last instance and an empty list at its end are fine.
    await buffer.setLocalTransforms([identity, identity, identity]);
    await buffer.setLocalTransforms([identity], offset: 2);
    await buffer.setLocalTransforms([], offset: 3);

    // A negative offset would wrap to a huge size_t natively.
    await expectLater(buffer.setLocalTransforms([identity], offset: -1), throwsA(isA<ArgumentError>()));
    // Ranges past the end are no longer clamped.
    await expectLater(buffer.setLocalTransforms([identity], offset: 3), throwsA(isA<ArgumentError>()));
    await expectLater(buffer.setLocalTransforms([identity, identity], offset: 2), throwsA(isA<ArgumentError>()));
    await expectLater(
      buffer.setLocalTransforms([identity, identity, identity, identity]),
      throwsA(isA<ArgumentError>()),
    );

    // The buffer still updates afterwards.
    await buffer.setLocalTransforms([Matrix4.translation(Vector3(0, spacing, 0))], offset: 1);
    expect(buffer.instanceCount, 3);
    await buffer.destroy();
  });

  test('a buffer from another engine is rejected', () async {
    final app = FilamentApp.instance!;
    // A second engine in this process, as the web multi-viewer path does.
    // create() publishes the new app through FilamentApp.instance.
    await FFIFilamentApp.create(
      destroyExisting: false,
      config: FFIFilamentConfig(backend: (app as FFIFilamentApp).backend),
    );
    final otherApp = FilamentApp.instance! as FFIFilamentApp;
    try {
      FilamentApp.instance = app;
      final foreignBuffer = await otherApp.renderableManager.createInstanceBuffer(2);
      expect(foreignBuffer.instanceCount, 2);

      final builder = app.renderableManager.createBuilder(1);
      expect(() => builder.instances(2, buffer: foreignBuffer), throwsA(isA<ArgumentError>()));

      // The same count with a buffer of this engine is accepted.
      final buffer = await app.renderableManager.createInstanceBuffer(2);
      builder.instances(2, buffer: buffer);
      await buffer.destroy();
      await foreignBuffer.destroy();
    } finally {
      await otherApp.destroy();
      FilamentApp.instance = app;
    }
  });

  test('instances(count) without a buffer renders as before', () async {
    // solidcolor.mat is `instanced: true` and shifts x by getInstanceIndex(),
    // so three count-only instances draw side by side at x = 0, 1 and 2; the
    // camera is far enough back to see all of them.
    const distance = 6.0;
    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, distance), focus: Vector3.zero()).execute((result) async {
      final vertexBuffer = await createQuadVertexBuffer();
      final material = await testHelper.loadSolidColorMaterial(r: 1.0, g: 0.0, b: 0.0);

      final (single, singleEntity) = await renderQuad(result, material, vertexBuffer, name: 'count_only_single');
      final singleRuns = litRunsOnRow(single, centreRow);
      expect(singleRuns.length, 1);
      final quadWidth = widthOf(singleRuns.single);
      final centre = centreOf(singleRuns.single);
      await dispose(result, singleEntity, null);

      final (triple, entity) = await renderQuad(
        result,
        material,
        vertexBuffer,
        count: 3,
        extent: 2.5,
        name: 'count_only_three',
      );
      final span = litRunsOnRow(triple, centreRow);
      expect(span.length, 1);
      expect(widthOf(span.single), closeTo(3 * quadWidth, pixelTolerance));
      expect(span.single.$1, closeTo(centre - quadWidth / 2, pixelTolerance));
      expect(centreOf(span.single), closeTo(centre + quadWidth, pixelTolerance));

      await dispose(result, entity, null);
      await vertexBuffer.destroy();
    });
  });
}
