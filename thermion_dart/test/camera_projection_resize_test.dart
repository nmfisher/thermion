import 'dart:math' as math;

import 'package:test/test.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_camera.dart';
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

void _expectMatricesClose(Matrix4 actual, Matrix4 expected, {double epsilon = 1e-5}) {
  for (var i = 0; i < 16; i++) {
    expect(
      actual.storage[i],
      closeTo(expected.storage[i], epsilon),
      reason: 'projection matrix mismatch at storage[$i]',
    );
  }
}

void main() async {
  final testHelper = TestHelper('camera_projection_resize');
  await testHelper.setup();
  final app = FilamentApp.instance! as FFIFilamentApp;

  tearDownAll(() async {
    await app.destroy();
  });

  Future<void> withHeadlessViewer(Future<void> Function(ThermionViewerFFI viewer) body) async {
    final viewer = ThermionViewerFFI(app: app);
    await viewer.initialized;
    try {
      await body(viewer);
    } finally {
      await viewer.dispose();
    }
  }

  test('orthographic projection set on active camera survives view.getCamera().updateAspect and setViewport', () async {
    await withHeadlessViewer((viewer) async {
      final activeCamera = await viewer.getActiveCamera();
      await activeCamera.setProjection(Projection.Orthographic, -10.0, 10.0, -5.0, 5.0, 0.1, 100.0);

      final expected = await activeCamera.getProjectionMatrix();
      expect(expected.storage[15], closeTo(1.0, 1e-6));

      // Reproduces ThermionWidget._prepareTexture, which fetches a fresh
      // FFICamera wrapper via view.getCamera() on surface create/resize.
      final viewCamera = await viewer.view.getCamera();
      expect(identical(activeCamera, viewCamera), isFalse);
      await viewCamera.updateAspect(16.0 / 9.0);

      _expectMatricesClose(await viewCamera.getProjectionMatrix(), expected);

      await viewer.setViewport(1920, 1080);
      _expectMatricesClose(await activeCamera.getProjectionMatrix(), expected);
    });
  });

  test('explicit perspective frustum and custom projection matrices are preserved on resize', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();

      // Asymmetric off-center perspective frustum (storage[15] == 0.0).
      await camera.setProjection(Projection.Perspective, -1.0, 3.0, -2.0, 1.0, 0.5, 250.0);
      final expectedFrustum = await camera.getProjectionMatrix();
      expect(expectedFrustum.storage[15], closeTo(0.0, 1e-6));

      await (await viewer.view.getCamera()).updateAspect(2.0);
      await viewer.setViewport(800, 400);
      _expectMatricesClose(await camera.getProjectionMatrix(), expectedFrustum);

      // Custom projection matrix with culling planes.
      final custom = makePerspectiveMatrix(math.pi / 3, 1.25, 0.25, 500.0);
      custom.setEntry(0, 2, 0.35);
      await camera.setProjectionMatrixWithCulling(custom, 0.25, 500.0);
      final expectedCustom = await camera.getProjectionMatrix();

      await (await viewer.view.getCamera()).updateAspect(0.75);
      await viewer.setViewport(600, 800);
      _expectMatricesClose(await camera.getProjectionMatrix(), expectedCustom);
    });
  });

  test('lens projection updates aspect while preserving near, far, and focalLength', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();
      await camera.setLensProjection(near: 0.25, far: 500.0, aspect: 1.0, focalLength: 35.0);

      await viewer.setViewport(1600, 800);

      final reference = await app.createCamera();
      try {
        await reference.setLensProjection(near: 0.25, far: 500.0, aspect: 2.0, focalLength: 35.0);
        _expectMatricesClose(await camera.getProjectionMatrix(), await reference.getProjectionMatrix());
        expect(await camera.getNear(), closeTo(0.25, 1e-5));
        expect(await camera.getCullingFar(), closeTo(500.0, 1e-3));
        expect(await camera.getFocalLength(), closeTo(35.0, 1e-4));
      } finally {
        await reference.destroy();
      }
    });
  });

  test('horizontal and vertical FOV projections preserve FOV direction and degrees across resize', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();

      await camera.setProjectionFromHorizontalFieldOfView(70.0, 0.2, 200.0, 1.0);
      await (await viewer.view.getCamera()).updateAspect(16.0 / 9.0);
      expect(await camera.getHorizontalFieldOfView(), closeTo(70.0, 1e-3));
      expect(await camera.getNear(), closeTo(0.2, 1e-5));
      expect(await camera.getCullingFar(), closeTo(200.0, 1e-3));

      await camera.setProjectionFromVerticalFieldOfView(55.0, 0.3, 300.0, 1.0);
      await viewer.setViewport(1200, 600);
      expect(await camera.getVerticalFieldOfView(), closeTo(55.0, 1e-3));
      expect(await camera.getNear(), closeTo(0.3, 1e-5));
      expect(await camera.getCullingFar(), closeTo(300.0, 1e-3));
    });
  });

  test('switching back from orthographic to lens projection resumes aspect updates', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();
      await camera.setProjection(Projection.Orthographic, -4.0, 4.0, -4.0, 4.0, 0.1, 50.0);
      await viewer.setViewport(1000, 500);
      expect((await camera.getProjectionMatrix()).storage[15], closeTo(1.0, 1e-6));

      await camera.setLensProjection(near: 0.1, far: 100.0, aspect: 1.0, focalLength: 28.0);
      final squareMatrix = await camera.getProjectionMatrix();

      await viewer.setViewport(1000, 500);
      final wideMatrix = await camera.getProjectionMatrix();
      expect(wideMatrix.storage[15], closeTo(0.0, 1e-6));
      expect(wideMatrix.storage[0], closeTo(squareMatrix.storage[0] / 2.0, 1e-5));
      expect(wideMatrix.storage[5], closeTo(squareMatrix.storage[5], 1e-5));
    });
  });

  test('newly created app camera updates default lens aspect and cleans up tracking on destroy', () async {
    final camera = await app.createCamera() as FFICamera;
    final address = camera.camera.address;
    expect(app.cameraProjections.containsKey(address), isTrue);

    final before = await camera.getProjectionMatrix();
    await camera.updateAspect(2.0);
    final after = await camera.getProjectionMatrix();
    expect(after.storage[0], isNot(closeTo(before.storage[0], 1e-5)));

    await expectLater(camera.updateAspect(double.nan), throwsFormatException);
    await expectLater(camera.updateAspect(0.0), throwsFormatException);
    await expectLater(camera.updateAspect(-1.0), throwsFormatException);
    await expectLater(camera.updateAspect(double.infinity), throwsFormatException);

    await camera.destroy();
    expect(app.cameraProjections.containsKey(address), isFalse);
  });

  test('setViewport ignores zero dimensions and preserves the projection', () async {
    await withHeadlessViewer((viewer) async {
      await viewer.setViewport(800, 400);
      final camera = await viewer.getActiveCamera();
      final projection = await camera.getProjectionMatrix();

      await viewer.setViewport(0, 100);
      await viewer.setViewport(100, 0);

      final viewport = await viewer.view.getViewport();
      expect(viewport.width, 800);
      expect(viewport.height, 400);
      _expectMatricesClose(await camera.getProjectionMatrix(), projection);
    });
  });
}
