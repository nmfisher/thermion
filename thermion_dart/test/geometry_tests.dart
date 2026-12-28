import 'package:thermion_dart/thermion_dart.dart';
import 'package:test/test.dart';
import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("geometry");
  await testHelper.setup();

  test('add/remove geometry', () async {
    await ViewerBuilder(testHelper).setBackgroundColor(kRed).execute((result) async {
      final asset = await result.viewer.createGeometry(GeometryUtils.cube());
      expect(asset.type, SceneAssetType.geometry);
      await result.viewer.addToScene(asset);
      await testHelper.capture(result.viewer.view, "add_cube");
      await result.viewer.removeFromScene(asset);
      await testHelper.capture(result.viewer.view, "remove_cube");
      await result.viewer.addToScene(asset);
      await result.viewer.destroyAsset(asset);
      await testHelper.capture(result.viewer.view, "destroy_cube");
    });
  });

  test('update vertex buffer', () async {
    await ViewerBuilder(testHelper).setBackgroundColor(kRed).execute((result) async {
      final asset = await result.viewer.createGeometry(GeometryUtils.cube());
      await result.viewer.addToScene(asset);
      await testHelper.capture(result.viewer.view, "update_vertex_buffer_1");
      final vb = await asset.getVertexBuffer();
      expect(vb, isNotNull);
      expect(vb!.storageMode, VertexBufferStorageMode.direct);
      expect(
        asset.geometryCapabilities,
        containsAll(const {
          SceneAssetGeometryCapability.accessibleGeometryBuffers,
          SceneAssetGeometryCapability.writableVertices,
        }),
      );
      await expectLater(vb.destroy(), throwsStateError);
      final vertices = Float32List.fromList([
        // Front face
        -1, -1, 1, // 0
        1, -1, 1, // 1
        2, 2, 2, // 2
        -1, 1, 1, // 3
        // Back face
        -1, -1, -1, // 4
        1, -1, -1, // 5
        1, 1, -1, // 6
        -1, 1, -1, // 7
        // Top face
        -1, 1, 1, // 3 (8)
        2, 2, 2, //2 (9)
        1, 1, -1, //6 (10)
        -1, 1, -1, // 7 (11)
        // Bottom
        -1, -1, -1, // 4 (12)
        1, -1, -1, // 5 (13)
        1, -1, 1, // 1 (14)
        -1, -1, 1, // 0 (15)
        // Right
        1, -1, 1, // 1 (16)
        1, -1, -1, // 5 (17)
        1, 1, -1, // 6 (18)
        2, 2, 2, // 2 (19)
        // Left
        -1, -1, -1, // 4 (20)
        -1, -1, 1, // 0 (21)
        -1, 1, 1, // 3 (22)
        -1, 1, -1, // 7 (23)
      ]);
      await vb.setBufferAt(0, vertices);
      await testHelper.capture(result.viewer.view, "update_vertex_buffer_2");
    });
  });

  test('material with vertexDomain: view', () async {
    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1)).execute((result) async {
      var material = await testHelper.loadViewSpaceMaterial();
      await material.setCullingMode(CullingMode.NONE);
      var geo = await Geometry(
        Float32List.fromList([-1, -1, -15, 1, -1, -15, 1, 1, -15]),
        Int16List.fromList([0, 1, 2]),
      );
      await result.viewer.setViewFrustumCulling(false);
      await result.viewer.createGeometry(geo, materialInstances: [material]);

      await testHelper.capture(result.viewer.view, "vertex_domain_view");
    });
  });

  test('material with custom0 attribute: view', () async {
    await ViewerBuilder(
      testHelper,
    ).setBackgroundColor(kBlue).setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1)).execute((result) async {
      var material = await testHelper.loadCustomAttributeMaterial();
      await material.setCullingMode(CullingMode.NONE);
      var geo = await Geometry(
        // these vertices don't matter since we're going to use the custom0
        // attribute to set the position in the shader. We just need to make
        // sure Filament can calculate a non-degenerate bounding box.
        Float32List.fromList([0, 1, 2, 0, 10, 20, 0, 20, 30]),
        Int16List.fromList([0, 1, 2]),
        attribute0: Float32List.fromList([-1, -1, -15, 0, 1, -1, -15, 0, 1, 1, -15, 0]),
      );
      await result.viewer.setViewFrustumCulling(false);
      await result.viewer.createGeometry(geo, materialInstances: [material]);

      await testHelper.capture(result.viewer.view, "custom_attribute");
    });
  });

  test('non-empty geometry bounding box enables frustum culling by default', () async {
    await ViewerBuilder(testHelper, viewportDimensions: (width: 128, height: 128))
        .setRenderTargetEnabled(true)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1))
        .execute((result) async {
          final material = await testHelper.loadCustomAttributeMaterial();
          await material.setCullingMode(CullingMode.NONE);
          // The declared vertices place the bounding box behind the camera (z > 0),
          // while custom0 renders a triangle directly in front of the camera (z = -5).
          final geo = Geometry(
            Float32List.fromList([-1, -1, 100, 1, -1, 100, 0, 1, 100]),
            Int16List.fromList([0, 1, 2]),
            attribute0: Float32List.fromList([-1, -1, -5, 0, 1, -1, -5, 0, 0, 1, -5, 0]),
          );
          final asset = await result.viewer.createGeometry(geo, materialInstances: [material]);

          // Culled by default: center pixel shows the blue background.
          final culledBytes = (await testHelper.capture(
            result.viewer.view,
            "geometry_default_culling_on",
          )).values.single;
          final culledPx = culledBytes.buffer.asFloat32List(culledBytes.offsetInBytes, culledBytes.lengthInBytes ~/ 4);
          final center = ((64 * 128) + 64) * 4;
          expect(culledPx[center], closeTo(0.0, 0.05));
          expect(culledPx[center + 2], greaterThan(0.5));

          // Disabling culling makes the triangle visible over the blue background.
          await FilamentApp.instance!.renderableManager.setCulling(asset.entity, false);
          final unculledBytes = (await testHelper.capture(
            result.viewer.view,
            "geometry_default_culling_off",
          )).values.single;
          final unculledPx = unculledBytes.buffer.asFloat32List(
            unculledBytes.offsetInBytes,
            unculledBytes.lengthInBytes ~/ 4,
          );
          expect(unculledPx[center + 2], lessThan(culledPx[center + 2]));

          await result.viewer.destroyAsset(asset);
          await material.destroy();
        });
  });

  test('geometry instance inherits updated owner bounding box', () async {
    await ViewerBuilder(testHelper, viewportDimensions: (width: 128, height: 128))
        .setRenderTargetEnabled(true)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1))
        .execute((result) async {
          final app = FilamentApp.instance!;
          final renderableManager = app.renderableManager;
          final material = await app.createUnlitMaterialInstance();
          await material.setParameterFloat4("baseColorFactor", 1.0, 0.0, 0.0, 1.0);
          await material.setCullingMode(CullingMode.NONE);

          // Start with a triangle behind the camera at z = 100.
          final geo = Geometry(
            Float32List.fromList([-1, -1, 100, 1, -1, 100, 0, 1, 100]),
            Int16List.fromList([0, 1, 2]),
          );
          final owner = await result.viewer.createGeometry(geo, materialInstances: [material]);
          final center = ((64 * 128) + 64) * 4;

          Future<Float32List> capturePixels(String name) async {
            final bytes = (await testHelper.capture(result.viewer.view, name)).values.single;
            return bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
          }

          // Move the vertices in front of the camera and update the owner's AABB.
          await owner.getVertexBuffer()!.setBufferAt(0, Float32List.fromList([-1, -1, -5, 1, -1, -5, 0, 1, -5]));
          final updatedBox = Aabb3.minMax(Vector3(-1, -1, -5), Vector3(1, 1, -5));
          await renderableManager.setAxisAlignedBoundingBox(owner.entity, updatedBox);

          // Owner should be visible with the updated bounding box.
          final ownerPx = await capturePixels("geometry_instance_owner_updated_aabb");
          expect(ownerPx[center], greaterThan(0.5));
          expect(ownerPx[center + 2], closeTo(0.0, 0.05));

          // Create an instance after the owner's AABB changed and render only the instance.
          final instance = await owner.createInstance();
          await result.viewer.removeFromScene(owner);
          await result.viewer.addToScene(instance);

          final instancePx = await capturePixels("geometry_instance_inherits_aabb");
          expect(instancePx[center], greaterThan(0.5));
          expect(instancePx[center + 2], closeTo(0.0, 0.05));

          await result.viewer.destroyAsset(instance);
          await result.viewer.destroyAsset(owner);
          await material.destroy();
        });
  });

  test('ensure geometry is removed when destroyAll is called ', () async {
    await ViewerBuilder(testHelper).setBackgroundColor(kRed).execute((result) async {
      final asset = await result.viewer.createGeometry(GeometryUtils.cube());
      await result.viewer.addToScene(asset);
      await result.viewer.destroyAssets();
      await testHelper.capture(result.viewer.view, "destroyAssets_cube");
    });
  });

  test('custom geometry (no normals/uvs)', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final asset = await result.viewer.createGeometry(GeometryUtils.cube(normals: false, uvs: false));
      await result.viewer.addToScene(asset);
      await testHelper.capture(result.viewer.view, "geometry_cube_no_normals_uvs");
      await result.viewer.removeFromScene(asset);
      await result.viewer.destroyAsset(asset);
    });
  });

  test('createGeometry without dummy attributes succeeds', () async {
    await ViewerBuilder(testHelper).setBackgroundColor(kBlue).execute((result) async {
      final material = await testHelper.loadViewSpaceMaterial();
      final geometry = Geometry(
        Float32List.fromList([-1, -1, -5, 1, -1, -5, 0, 1, -5]),
        Uint16List.fromList([0, 1, 2]),
        createDummyColors: false,
        createDummyUvs: false,
        createDummyUvs1: false,
      );
      expect(geometry.hasUVs, isFalse);
      expect(geometry.hasUVs1, isFalse);
      expect(geometry.hasColors, isFalse);
      final asset = await result.viewer.createGeometry(geometry, materialInstances: [material]);
      expect(asset.getVertexBuffer()!.getVertexCount(), 3);
      await result.viewer.destroyAsset(asset);
      await material.destroy();
    });
  });

  test('default Geometry renders red with unlit ubershader material', () async {
    await ViewerBuilder(testHelper, viewportDimensions: (width: 128, height: 128))
        .setRenderTargetEnabled(true)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1))
        .execute((result) async {
          final material = await FilamentApp.instance!.createUbershaderMaterialInstance(unlit: true);
          await material.setParameterFloat4("baseColorFactor", 1.0, 0.0, 0.0, 1.0);
          await material.setCullingMode(CullingMode.NONE);

          // Defaults keep dummy UV0, UV1, and COLOR so ubershader renders red.
          final geometry = Geometry(
            Float32List.fromList([-1, -1, -5, 1, -1, -5, 0, 1, -5]),
            Uint16List.fromList([0, 1, 2]),
          );
          final asset = await result.viewer.createGeometry(geometry, materialInstances: [material]);

          final bytes = (await testHelper.capture(result.viewer.view, "geometry_default_ubershader_red")).values.single;
          final px = bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
          final center = ((64 * 128) + 64) * 4;
          expect(px[center], greaterThan(0.5));
          expect(px[center + 1], closeTo(0.0, 0.05));
          expect(px[center + 2], closeTo(0.0, 0.05));

          await result.viewer.destroyAsset(asset);
          await material.destroy();
        });
  });

  test('lit cube with SHORT4 tangents shades front face brighter than back', () async {
    await ViewerBuilder(testHelper, viewportDimensions: (width: 128, height: 128))
        .setRenderTargetEnabled(true)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, 5), focus: Vector3(0, 0, 0))
        .execute((result) async {
          final material = await FilamentApp.instance!.createUbershaderMaterialInstance(unlit: false);
          await material.setParameterFloat4("baseColorFactor", 1.0, 1.0, 1.0, 1.0);
          final cube = await result.viewer.createGeometry(
            GeometryUtils.cube(normals: true, uvs: true),
            materialInstances: [material],
          );

          Future<double> centerLuminance(String name) async {
            final bytes = (await testHelper.capture(result.viewer.view, name)).values.single;
            final px = bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
            final i = ((64 * 128) + 64) * 4;
            return (px[i] + px[i + 1] + px[i + 2]) / 3.0;
          }

          // Sun shining directly onto the +Z front face.
          final frontLight = await result.viewer.addDirectLight(
            DirectLight.sun(intensity: 100000, direction: Vector3(0, 0, -1), castShadows: false),
          );
          final frontLit = await centerLuminance("geometry_short4_tangents_front_lit");
          await result.viewer.removeLight(frontLight);

          // Sun shining from behind onto the -Z back face.
          final backLight = await result.viewer.addDirectLight(
            DirectLight.sun(intensity: 100000, direction: Vector3(0, 0, 1), castShadows: false),
          );
          final backLit = await centerLuminance("geometry_short4_tangents_back_lit");
          await result.viewer.removeLight(backLight);

          expect(frontLit, greaterThan(0.2));
          expect(backLit, lessThan(frontLit * 0.25));

          await result.viewer.destroyAsset(cube);
          await material.destroy();
        });
  });

  test('geometry with unlit (ubershader) material', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final materialInstance = await FilamentApp.instance!.createUbershaderMaterialInstance(unlit: true);
      await materialInstance.setParameterFloat4("baseColorFactor", 1.0, 0.0, 0.0, 1.0);

      final asset = await result.viewer.createGeometry(
        GeometryUtils.cube(normals: false, uvs: false),
        materialInstances: [materialInstance],
      );
      await result.viewer.addToScene(asset);
      await testHelper.capture(result.viewer.view, "geometry_cube_ubershader_red");
      await materialInstance.setParameterFloat4("baseColorFactor", 0.0, 1.0, 0.0, 1.0);
      await testHelper.capture(result.viewer.view, "geometry_cube_ubershader_green");
      await result.viewer.removeFromScene(asset);
      await result.viewer.destroyAsset(asset);
    });
  });

  test('createGeometry reuses typed index lists and offset subviews with normals', () async {
    await ViewerBuilder(testHelper, viewportDimensions: (width: 128, height: 128))
        .setRenderTargetEnabled(true)
        .setBackgroundColor(kBlue)
        .setCameraLookAt(Vector3(0, 0, 0), focus: Vector3(0, 0, -1))
        .execute((result) async {
          final material = await FilamentApp.instance!.createUbershaderMaterialInstance(unlit: true);
          await material.setParameterFloat4("baseColorFactor", 1.0, 0.0, 0.0, 1.0);
          await material.setCullingMode(CullingMode.NONE);

          final vertices = Float32List.fromList([-1, -1, -5, 1, -1, -5, 0, 1, -5]);
          final normals = Float32List.fromList([0, 0, 1, 0, 0, 1, 0, 0, 1]);
          final u32Backing = Uint32List.fromList([99, 0, 1, 2, 99]);
          final u16Backing = Uint16List.fromList([99, 0, 1, 2, 99]);

          final cases = <(String, List<int>, IndexType)>[
            ('plain List<int> UINT', [0, 1, 2], IndexType.UINT),
            ('Uint32List subview', Uint32List.sublistView(u32Backing, 1, 4), IndexType.UINT),
            ('Uint16List subview', Uint16List.sublistView(u16Backing, 1, 4), IndexType.USHORT),
          ];

          final center = ((64 * 128) + 64) * 4;
          for (final (label, indices, indexType) in cases) {
            final geo = Geometry(
              Float32List.fromList(vertices),
              indices,
              normals: Float32List.fromList(normals),
              indexType: indexType,
            );
            final asset = await result.viewer.createGeometry(geo, materialInstances: [material]);
            final bytes = (await testHelper.capture(
              result.viewer.view,
              "geometry_reuse_${indexType.name}",
            )).values.single;
            final px = bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
            expect(px[center], greaterThan(0.5), reason: '$label should render red');
            expect(px[center + 2], closeTo(0.0, 0.05), reason: '$label should occlude blue background');
            await result.viewer.destroyAsset(asset);
          }

          // Caller-owned backing arrays (including sentinel entries) remain untouched.
          expect(u32Backing, orderedEquals([99, 0, 1, 2, 99]));
          expect(u16Backing, orderedEquals([99, 0, 1, 2, 99]));
          await material.destroy();
        });
  });

  // test('create cube with lit ubershader material (normals/ no uvs)',
  //     () async {
  //   await testHelper.withViewer((viewer) async {
  //     final materialInstance = await viewer.createUbershaderMaterialInstance(
  //         unlit: false, alphaMode: AlphaMode.BLEND, hasVertexColors: false);
  //     await materialInstance.setParameterFloat4(
  //         "baseColorFactor", 1.0, 0.0, 0.0, 1.0);

  //     final asset = await viewer.createGeometry(
  //         GeometryUtils.cube(normals: true, uvs: false),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);

  //     await viewer.addDirectLight(DirectLight.sun(
  //         intensity: 100000,
  //         castShadows: false,
  //         direction: Vector3(0, -0.5, -1)));
  //     // await viewer.addDirectLight(DirectLight.spot(
  //     //   intensity: 1000000,
  //     //   position: Vector3(0,3,3),
  //     //   direction: Vector3(0,-1.5,-1),
  //     //   falloffRadius: 10));
  //     await materialInstance.setParameterFloat4(
  //         "baseColorFactor", 1.0, 0.0, 0.0, 1.0);
  //     await testHelper.capture(viewer.view, "geometry_cube_lit_ubershader");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });

  // test('create instance', () async {
  //   await testHelper.withViewer((viewer) async {
  //     final asset = await viewer
  //         .createGeometry(GeometryUtils.cube(normals: false, uvs: false));
  //     await viewer.addToScene(asset);
  //     await asset.setTransform(Matrix4.translation(Vector3.all(-1)));

  //     final instance = await asset.createInstance();
  //     await viewer.addToScene(instance);
  //     await instance.setTransform(Matrix4.translation(Vector3.all(1)));

  //     await testHelper.capture(viewer.view, "geometry_instanced");
  //     await viewer.destroyAsset(instance);
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });

  // test('create instance (shared material)', () async {
  //   await testHelper.withViewer((viewer) async {
  //     final materialInstance = await viewer.createUnlitMaterialInstance();
  //     await materialInstance.setParameterFloat4(
  //         "baseColorFactor", 1.0, 0.0, 0.0, 1.0);

  //     final asset = await viewer.createGeometry(
  //         GeometryUtils.cube(normals: true, uvs: false),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);

  //     final instance = await asset.createInstance();
  //     await instance.addToScene();
  //     await viewer.setTransform(
  //         instance.entity, Matrix4.translation(Vector3.all(1)));

  //     await testHelper.capture(
  //         viewer.view, "geometry_instanced_with_shared_material");
  //     await viewer.destroyAsset(instance);
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });

  // // test('create instance (no material on second instance)', () async {
  // //   await testHelper.withViewer((viewer) async {
  // //     final materialInstance = await viewer.createUnlitMaterialInstance();
  // //     await materialInstance.setParameterFloat4(
  // //         "baseColorFactor", 1.0, 0.0, 0.0, 1.0);
  // //     final asset = await viewer.createGeometry(
  // //         GeometryUtils.cube(normals: true, uvs: false),
  // //         materialInstances: [materialInstance]);
  // //     await viewer.addToScene(asset);

  // //     final instance = await viewer.createInstance(asset);
  // //     await instance.addToScene();
  // //     await viewer.setTransform(instance.entity, Matrix4.translation(Vector3.all(1)));

  // //     await testHelper.capture(viewer.view, "geometry_instanced_with_no_material_instance");
  // //     await viewer.destroyAsset(instance);
  // //     await viewer.removeFromScene(asset);
  // //     await viewer.destroyAsset(asset);
  // //   });
  // // });

  // // test('create instance (separate materials)', () async {
  // //   await testHelper.withViewer((viewer) async {
  // //     final materialInstance = await viewer.createUnlitMaterialInstance();
  // //     await materialInstance.setParameterFloat4(
  // //         "baseColorFactor", 1.0, 0.0, 0.0, 1.0);
  // //     final asset = await viewer.createGeometry(
  // //         GeometryUtils.cube(normals: true, uvs: false),
  // //         materialInstances: [materialInstance]);
  // //     await viewer.addToScene(asset);

  // //     final materialInstance2 = await viewer.createUnlitMaterialInstance();
  // //     await materialInstance2.setParameterFloat4(
  // //         "baseColorFactor", 0.0, 1.0, 0.0, 1.0);
  // //     final instance = await viewer.createInstance(asset, materialInstances: [materialInstance2]);
  // //     await instance.addToScene();
  // //     await viewer.setTransform(instance.entity, Matrix4.translation(Vector3.all(1)));

  // //     await testHelper.capture(viewer.view, "geometry_instanced_with_separate_material_instances");
  // //     await viewer.destroyAsset(instance);
  // //     await viewer.removeFromScene(asset);
  // //     await viewer.destroyAsset(asset);
  // //   });
  // // });

  // test('create cube with custom ubershader material (color)', () async {
  //   await testHelper.withViewer((viewer) async {
  //     await viewer.addLight(LightType.SUN, 6500, 1000000, 0, 0, 0, 0, 0, -1);
  //     await viewer.setCameraPosition(0, 2, 6);
  //     await viewer
  //         .setCameraRotation(Quaternion.axisAngle(Vector3(1, 0, 0), -pi / 8));
  //     await viewer.setBackgroundColor(1.0, 0.0, 1.0, 1.0);

  //     var materialInstance =
  //         await viewer.createUbershaderMaterialInstance(unlit: true);
  //     final asset = await viewer.createGeometry(
  //         GeometryUtils.cube(uvs: false, normals: true),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);
  //     await materialInstance.setParameterFloat4(
  //         "baseColorFactor", 0.0, 1.0, 0.0, 0.0);

  //     await testHelper.capture(
  //         viewer.view, "geometry_cube_with_custom_material_ubershader");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });

  // test('create cube with custom ubershader material instance (texture)',
  //     () async {
  //   await testHelper.withViewer((viewer) async {
  //     await viewer.addLight(LightType.SUN, 6500, 1000000, 0, 0, 0, 0, 0, -1);
  //     await viewer.setCameraPosition(0, 2, 6);
  //     await viewer
  //         .setCameraRotation(Quaternion.axisAngle(Vector3(1, 0, 0), -pi / 8));
  //     await viewer.setBackgroundColor(1.0, 0.0, 0.0, 1.0);

  //     var materialInstance = await viewer.createUbershaderMaterialInstance();
  //     final asset = await viewer.createGeometry(
  //         GeometryUtils.cube(uvs: true, normals: true),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);

  //     final image = await viewer.decodeImage(
  //         File("${testHelper.assetsDir}/cube_texture_512x512.png")
  //             .readAsBytesSync());
  //     var texture = await viewer.createTexture(
  //         await image.getWidth(), await image.getHeight());
  //     await texture.setLinearImage(
  //         image, PixelDataFormat.RGBA, PixelDataType.FLOAT);

  //     await testHelper.capture(viewer.view,
  //         "geometry_cube_with_custom_material_ubershader_texture");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //     await texture.dispose();
  //     await image.destroy();
  //   });
  // });

  // test('unlit material with color only', () async {
  //   await testHelper.withViewer((viewer) async {
  //     var materialInstance = await viewer.createUnlitMaterialInstance();
  //     final asset = await viewer.createGeometry(GeometryUtils.cube(),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);

  //     await materialInstance.setParameterFloat4(
  //         "baseColorFactor", 0.0, 1.0, 0.0, 1.0);

  //     await testHelper.capture(viewer.view, "unlit_material_base_color");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });

  // test('unlit material with texture', () async {
  //   await testHelper.withViewer((viewer) async {
  //     var materialInstance = await viewer.createUnlitMaterialInstance();
  //     final asset = await viewer.createGeometry(GeometryUtils.cube(),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset);

  //     await materialInstance.setParameterInt("baseColorIndex", 0);

  //     final image = await viewer.decodeImage(
  //         File("${testHelper.assetsDir}/cube_texture_512x512.png")
  //             .readAsBytesSync());
  //     var texture = await viewer.createTexture(
  //         await image.getWidth(), await image.getHeight());
  //     await texture.setLinearImage(
  //         image, PixelDataFormat.RGBA, PixelDataType.FLOAT);

  //     await testHelper.capture(viewer.view, "unlit_material_texture_only");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //     await texture.dispose();
  //     await image.destroy();
  //   });
  // });

  // test('shared material instance with texture and base color', () async {
  //   await testHelper.withViewer((viewer) async {
  //     var materialInstance = await viewer.createUnlitMaterialInstance();

  //     final asset1 = await viewer.createGeometry(GeometryUtils.cube(),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset1);

  //     final asset2 = await viewer.createGeometry(GeometryUtils.cube(),
  //         materialInstances: [materialInstance]);
  //     await viewer.addToScene(asset2);
  //     await viewer.setTransform(
  //         asset2.entity, Matrix4.translation(Vector3(1, 1, 1)));

  //     await materialInstance.setParameterInt("baseColorIndex", 0);
  //     final image = await viewer.decodeImage(
  //         File("${testHelper.assetsDir}/cube_texture_512x512.png")
  //             .readAsBytesSync());
  //     var texture = await viewer.createTexture(
  //         await image.getWidth(), await image.getHeight());
  //     await texture.setLinearImage(
  //         image, PixelDataFormat.RGBA, PixelDataType.FLOAT);

  //     await testHelper.capture(viewer.view, "unlit_material_shared");
  //     await viewer.removeFromScene(asset1);
  //     await viewer.destroyAsset(asset1);
  //     await viewer.removeFromScene(asset2);
  //     await viewer.destroyAsset(asset2);
  //     await texture.dispose();
  //     await image.destroy();
  //   });
  // });

  // test('create sphere (no normals)', () async {
  //   await testHelper.withViewer((viewer) async {
  //     final asset = await viewer
  //         .createGeometry(GeometryUtils.sphere(normals: false, uvs: false));
  //     await viewer.addToScene(asset);
  //     await testHelper.capture(viewer.view, "geometry_sphere_no_normals");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   }, bg: kBlue, cameraPosition: Vector3(0, 0, 6));
  // });

  // test('create multiple (non-instanced) geometry', () async {
  //   await testHelper.withViewer((viewer) async {
  //     final asset1 = await viewer
  //         .createGeometry(GeometryUtils.cube(normals: false, uvs: false));
  //     await viewer.addToScene(asset1);

  //     final asset2 = await viewer
  //         .createGeometry(GeometryUtils.cube(normals: false, uvs: false));
  //     await viewer.addToScene(asset2);
  //     await viewer.setTransform(
  //         asset2.entity, Matrix4.translation(Vector3(0, 1.5, 0)));

  //     await testHelper.capture(viewer.view, "multiple_cube");
  //     await viewer.removeFromScene(asset1);
  //     await viewer.destroyAsset(asset1);
  //     await viewer.removeFromScene(asset2);
  //     await viewer.destroyAsset(asset2);
  //   }, bg: kRed);
  // });

  // test('create camera geometry', () async {
  //   await testHelper.withViewer((viewer) async {
  //     final asset = await viewer.createGeometry(
  //         GeometryUtils.wireframeCamera(normals: false, uvs: false));
  //     await viewer.addToScene(asset);
  //     await viewer.setTransform(asset.entity, Matrix4.rotationY(pi / 4));

  //     await testHelper.capture(viewer.view, "camera_cube");
  //     await viewer.removeFromScene(asset);
  //     await viewer.destroyAsset(asset);
  //   });
  // });
}
