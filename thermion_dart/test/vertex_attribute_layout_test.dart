import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_vertex_buffer.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("vertex_attribute_layout");
  await testHelper.setup();

  Geometry makeTriangle({
    bool normals = false,
    bool uvs = false,
    bool uvs1 = false,
    bool colors = false,
    bool attribute0 = false,
    bool createDummyColors = false,
    bool createDummyUvs = false,
    bool createDummyUvs1 = false,
  }) {
    return Geometry(
      Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]),
      Uint16List.fromList([0, 1, 2]),
      normals: normals ? Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]) : null,
      uvs: uvs ? Float32List.fromList([0, 0, 1, 0, 0, 1]) : null,
      uvs1: uvs1 ? Float32List.fromList([0, 0, 1, 0, 0, 1]) : null,
      colors: colors ? Float32List.fromList([1, 0, 0, 1, 0, 1, 0, 1, 0, 0, 1, 1]) : null,
      attribute0: attribute0 ? Float32List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]) : null,
      createDummyColors: createDummyColors,
      createDummyUvs: createDummyUvs,
      createDummyUvs1: createDummyUvs1,
    );
  }

  tearDown(() {
    FFIVertexBuffer.debugCallRecorder = null;
  });

  test('omitted optional attributes match Filament renderable layout and byte counts', () async {
    final cases =
        <
          ({
            String name,
            Geometry Function() build,
            Set<VertexAttribute> expectedAttributes,
            int expectedBufferCount,
            int expectedBytesPerVertex,
          })
        >[
          (
            name: 'positions only',
            build: makeTriangle,
            expectedAttributes: {VertexAttribute.POSITION},
            expectedBufferCount: 1,
            expectedBytesPerVertex: 12,
          ),
          (
            name: 'positions + normals',
            build: () => makeTriangle(normals: true),
            expectedAttributes: {VertexAttribute.POSITION, VertexAttribute.TANGENTS},
            expectedBufferCount: 2,
            expectedBytesPerVertex: 20,
          ),
          (
            name: 'positions + UV0',
            build: () => makeTriangle(uvs: true),
            expectedAttributes: {VertexAttribute.POSITION, VertexAttribute.UV0},
            expectedBufferCount: 2,
            expectedBytesPerVertex: 20,
          ),
          (
            name: 'positions + UV1',
            build: () => makeTriangle(uvs1: true),
            expectedAttributes: {VertexAttribute.POSITION, VertexAttribute.UV1},
            expectedBufferCount: 2,
            expectedBytesPerVertex: 20,
          ),
          (
            name: 'positions + colors',
            build: () => makeTriangle(colors: true),
            expectedAttributes: {VertexAttribute.POSITION, VertexAttribute.COLOR},
            expectedBufferCount: 2,
            expectedBytesPerVertex: 28,
          ),
          (
            name: 'positions + custom0',
            build: () => makeTriangle(attribute0: true),
            expectedAttributes: {VertexAttribute.POSITION, VertexAttribute.CUSTOM0},
            expectedBufferCount: 2,
            expectedBytesPerVertex: 28,
          ),
          (
            name: 'default geometry',
            build: () => makeTriangle(createDummyColors: true, createDummyUvs: true, createDummyUvs1: true),
            expectedAttributes: {
              VertexAttribute.POSITION,
              VertexAttribute.UV0,
              VertexAttribute.UV1,
              VertexAttribute.COLOR,
            },
            expectedBufferCount: 4,
            expectedBytesPerVertex: 44,
          ),
          (
            name: 'default geometry + normals',
            build: () =>
                makeTriangle(normals: true, createDummyColors: true, createDummyUvs: true, createDummyUvs1: true),
            expectedAttributes: {
              VertexAttribute.POSITION,
              VertexAttribute.TANGENTS,
              VertexAttribute.UV0,
              VertexAttribute.UV1,
              VertexAttribute.COLOR,
            },
            expectedBufferCount: 5,
            expectedBytesPerVertex: 52,
          ),
        ];

    await ViewerBuilder(testHelper).execute((result) async {
      final rm = FilamentApp.instance!.renderableManager;
      for (final c in cases) {
        final geo = c.build();
        expect(geo.vertexAttributes, c.expectedAttributes, reason: '${c.name}: Geometry.vertexAttributes');

        final recorder = VertexBufferCallRecorder();
        FFIVertexBuffer.debugCallRecorder = recorder;

        final asset = await result.viewer.createGeometry(geo);
        try {
          final enabled = await rm.getEnabledAttributesAt(asset.entity, 0);
          expect(enabled, c.expectedAttributes, reason: '${c.name}: getEnabledAttributesAt');
          expect(recorder.vertexCount, 3, reason: '${c.name}: vertexCount');
          expect(recorder.bufferCount, c.expectedBufferCount, reason: '${c.name}: bufferCount');
          expect(recorder.attributes.keys.toSet(), c.expectedAttributes, reason: '${c.name}: declared attributes');
          expect(
            recorder.uploadBytesByBufferIndex.length,
            c.expectedBufferCount,
            reason: '${c.name}: every declared buffer receives an upload',
          );
          expect(
            recorder.uploadCount,
            c.expectedBufferCount,
            reason: '${c.name}: each declared buffer is uploaded exactly once',
          );

          final totalBytes = recorder.uploadBytesByBufferIndex.values.fold<int>(0, (sum, bytes) => sum + bytes);
          expect(totalBytes, c.expectedBytesPerVertex * 3, reason: '${c.name}: bytes/vertex');
        } finally {
          FFIVertexBuffer.debugCallRecorder = null;
          await result.viewer.destroyAsset(asset);
        }
      }
    });
  });

  test('tangents use normalized SHORT4 at 8 bytes per vertex', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final recorder = VertexBufferCallRecorder();
      FFIVertexBuffer.debugCallRecorder = recorder;

      final asset = await result.viewer.createGeometry(makeTriangle(normals: true));
      try {
        final tangents = recorder.attributes[VertexAttribute.TANGENTS]!;
        expect(tangents.type, VertexAttributeType.SHORT4);
        expect(recorder.normalizedAttributes, contains(VertexAttribute.TANGENTS));
        expect(recorder.uploadBytesByBufferIndex[tangents.bufferIndex], 3 * 8);
      } finally {
        FFIVertexBuffer.debugCallRecorder = null;
        await result.viewer.destroyAsset(asset);
      }
    });
  });

  test('optional attribute gaps pack buffer indices densely', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final recorder = VertexBufferCallRecorder();
      FFIVertexBuffer.debugCallRecorder = recorder;

      final asset = await result.viewer.createGeometry(makeTriangle(uvs1: true, attribute0: true));
      try {
        expect(recorder.bufferCount, 3);
        expect(recorder.attributes.length, 3);
        expect(recorder.uploadBytesByBufferIndex.length, 3);
        expect(recorder.uploadCount, 3);

        expect(recorder.attributes[VertexAttribute.POSITION]!.bufferIndex, 0);
        expect(recorder.uploadBytesByBufferIndex[0], 12 * 3);

        expect(recorder.attributes[VertexAttribute.UV1]!.bufferIndex, 1);
        expect(recorder.uploadBytesByBufferIndex[1], 8 * 3);

        expect(recorder.attributes[VertexAttribute.CUSTOM0]!.bufferIndex, 2);
        expect(recorder.uploadBytesByBufferIndex[2], 16 * 3);
      } finally {
        FFIVertexBuffer.debugCallRecorder = null;
        await result.viewer.destroyAsset(asset);
      }
    });
  });

  test('getRequiredAttributes and getMissingAttributes report incompatible ubershaders', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final app = FilamentApp.instance!;
      final rm = app.renderableManager;
      final unlit = await app.createUbershaderMaterialInstance(unlit: true);
      final lit = await app.createUbershaderMaterialInstance(unlit: false);

      final unlitRequired = await unlit.getRequiredAttributes();
      final litRequired = await lit.getRequiredAttributes();
      expect(
        unlitRequired,
        containsAll({VertexAttribute.POSITION, VertexAttribute.COLOR, VertexAttribute.UV0, VertexAttribute.UV1}),
      );
      expect(unlitRequired, isNot(contains(VertexAttribute.TANGENTS)));
      expect(litRequired, contains(VertexAttribute.TANGENTS));

      final leanAsset = await result.viewer.createGeometry(makeTriangle(uvs: true));
      final missingForUnlit = await rm.getMissingAttributes(leanAsset.entity, 0, unlit);
      expect(missingForUnlit, equals({VertexAttribute.COLOR, VertexAttribute.UV1}));

      final missingForLit = await rm.getMissingAttributes(leanAsset.entity, 0, lit);
      expect(missingForLit, equals({VertexAttribute.TANGENTS, VertexAttribute.COLOR, VertexAttribute.UV1}));

      final defaultAsset = await result.viewer.createGeometry(
        makeTriangle(normals: true, createDummyColors: true, createDummyUvs: true, createDummyUvs1: true),
      );
      expect(await rm.getMissingAttributes(defaultAsset.entity, 0, unlit), isEmpty);
      expect(await rm.getMissingAttributes(defaultAsset.entity, 0, lit), isEmpty);

      await result.viewer.destroyAsset(leanAsset);
      await result.viewer.destroyAsset(defaultAsset);
      await unlit.destroy();
      await lit.destroy();
    });
  });
}
