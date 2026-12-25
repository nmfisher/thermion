import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_scene.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_view.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:test/test.dart';
import 'helpers.dart';

Future<void> _expectTransformReclamation(
  FFIFilamentApp app,
  ThermionEntity temporary,
  Future<void> Function() collect,
) async {
  final live = await app.createEntity();
  addTearDown(() => app.destroyEntity(live));

  // Leave the transform attached so only Filament's GC can reclaim it.
  await withVoidCallback(
    (requestId, cb) => EntityManager_destroyEntityJobThread(
      app.jobThreadHandle,
      Engine_getEntityManager(app.engine),
      temporary,
      requestId,
      cb,
    ),
  );
  expect(app.transformManager.hasComponent(temporary), isTrue);

  await collect();
  expect(app.transformManager.hasComponent(temporary), isTrue);
  await collect();
  expect(app.transformManager.hasComponent(temporary), isFalse);
  expect(app.transformManager.hasComponent(live), isTrue);
}

void main() async {
  final testHelper = TestHelper('engine');
  await testHelper.setup();
  final app = FilamentApp.instance! as FFIFilamentApp;
  tearDownAll(app.destroy);

  test('headless collection reclaims a destroyed entity and its transform', () async {
    const indexBits = 17;
    const indexMask = (1 << indexBits) - 1;
    // CI runs this suite in a fresh process because Filament shares the index pool.
    // Filament prefers fresh indices while its recycled index pool is small.
    const batchSize = 2048;
    final manager = Engine_getEntityManager(app.engine);
    final temporary = await app.createEntity();
    final batch = List.generate(batchSize, (_) => EntityManager_createEntity(manager));
    for (final entity in batch) {
      EntityManager_destroyEntity(manager, entity);
    }

    await _expectTransformReclamation(app, temporary, app.collectGarbage);

    final replacements = List.generate(batchSize, (_) => EntityManager_createEntity(manager));
    addTearDown(() {
      for (final entity in replacements) {
        EntityManager_destroyEntity(manager, entity);
      }
    });
    final recycled = replacements.where((entity) => (entity & indexMask) == (temporary & indexMask));
    expect(recycled.map((entity) => entity >>> indexBits), [(temporary >>> indexBits) + 1]);
  });

  for (final useRenderManager in [false, true]) {
    final entryPoint = useRenderManager ? 'render manager' : 'renderer';
    test('standalone $entryPoint draws reclaim a destroyed entity and its transform', () async {
      const size = 16;
      final color = await app.createTexture(
        size,
        size,
        flags: {TextureUsage.TEXTURE_USAGE_COLOR_ATTACHMENT},
        textureFormat: TextureFormat.RGBA8,
      );
      addTearDown(color.destroy);
      final target = await app.createRenderTarget(size, size, color: color, createDepth: false);
      addTearDown(target.destroy);
      final scene = await app.createScene() as FFIScene;
      addTearDown(() => app.destroyScene(scene));
      final camera = await app.createCamera();
      addTearDown(camera.destroy);
      final view = await app.createView() as FFIView;
      addTearDown(() => app.destroyView(view));
      await view.setScene(scene);
      await view.setCamera(camera);
      await view.setViewport(size, size);
      await view.setPostProcessing(false);
      await view.setRenderTarget(target);

      await _expectTransformReclamation(
        app,
        await app.createEntity(),
        () => withVoidCallback((requestId, cb) {
          if (useRenderManager) {
            RenderManager_renderViewJobThread(
              app.jobThreadHandle,
              app.renderManager.getNativeHandle(),
              view.getNativeHandle(),
              true,
              requestId,
              cb,
            );
          } else {
            Renderer_renderStandaloneViewJobThread(
              app.jobThreadHandle,
              app.renderer,
              view.getNativeHandle(),
              requestId,
              cb,
            );
          }
        }),
      );
    });
  }

  test('check max automatic instances', () async {
    // WebGL2's smaller guaranteed uniform-buffer size caps Filament's automatic
    // instances below desktop backends (Metal/Vulkan): 8 on web vs 64 natively.
    expect(app.getMaxAutomaticInstances(), isWeb ? 8 : 64);
  });
}
