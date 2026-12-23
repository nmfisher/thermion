import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("geometry_type");
  await testHelper.setup();

  test('RenderableBuilder builds with DYNAMIC, STATIC_BOUNDS, and STATIC geometry types', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final app = FilamentApp.instance!;
      final rm = app.renderableManager;
      final material = await app.createUnlitMaterialInstance();
      final vb = rm.createVertexBufferBuilder()
        ..vertexCount(3)
        ..bufferCount(1)
        ..attribute(VertexAttribute.POSITION, 0, VertexAttributeType.FLOAT3);
      final vertexBuffer = await vb.build();
      await vertexBuffer.setBufferAt(0, Float32List.fromList([0, 0, 0, 1, 0, 0, 0, 1, 0]));

      final ib = rm.createIndexBufferBuilder()
        ..indexCount(3)
        ..bufferType(IndexType.USHORT);
      final indexBuffer = await ib.build();
      await indexBuffer.setBuffer(Uint16List.fromList([0, 1, 2]));

      for (final type in GeometryType.values) {
        final entity = await app.createEntity();
        final builder = rm.createBuilder(1)
          ..boundingBox(Aabb3.minMax(Vector3(0, 0, 0), Vector3(1, 1, 0)))
          ..material(0, material)
          ..geometry(0, PrimitiveType.TRIANGLES, vertexBuffer, indexBuffer, 0, 3)
          ..geometryType(type);
        await builder.build(entity);
        expect(rm.hasComponent(entity), isTrue, reason: 'type=$type');
        await app.destroyEntity(entity);
      }

      await vertexBuffer.destroy();
      await indexBuffer.destroy();
      await material.destroy();
    });
  });
}
