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

  Future<void> withHeadlessViewer(Future<void> Function(ThermionViewer viewer) body) async {
    final viewer = ThermionViewerFFI(app: app);
    await viewer.initialized;
    try {
      await body(viewer);
    } finally {
      await viewer.dispose();
    }
  }

  test('fixed policy resizes the viewport and preserves an orthographic projection', () async {
    await withHeadlessViewer((viewer) async {
      final activeCamera = await viewer.getActiveCamera();
      await activeCamera.setProjection(Projection.Orthographic, -10.0, 10.0, -5.0, 5.0, 0.1, 100.0);

      final expected = await activeCamera.getProjectionMatrix();
      expect(expected.storage[15], closeTo(1.0, 1e-6));

      viewer.setCameraResizePolicy(activeCamera, CameraResizePolicy.fixed);
      await viewer.setViewport(1920, 1080);
      final viewport = await viewer.view.getViewport();
      expect(viewport.width, 1920);
      expect(viewport.height, 1080);
      _expectMatricesClose(await activeCamera.getProjectionMatrix(), expected);
    });
  });

  test('fixed policy preserves an explicit perspective frustum and custom projection', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();

      // Asymmetric off-center perspective frustum (storage[15] == 0.0).
      await camera.setProjection(Projection.Perspective, -1.0, 3.0, -2.0, 1.0, 0.5, 250.0);
      final expectedFrustum = await camera.getProjectionMatrix();
      expect(expectedFrustum.storage[15], closeTo(0.0, 1e-6));

      viewer.setCameraResizePolicy(camera, CameraResizePolicy.fixed);
      await viewer.setViewport(800, 400);
      _expectMatricesClose(await camera.getProjectionMatrix(), expectedFrustum);

      // Custom projection matrix with culling planes.
      final custom = makePerspectiveMatrix(math.pi / 3, 1.25, 0.25, 500.0);
      custom.setEntry(0, 2, 0.35);
      await camera.setProjectionMatrixWithCulling(custom, 0.25, 500.0);
      final expectedCustom = await camera.getProjectionMatrix();
      final expectedCulling = await camera.getCullingProjectionMatrix();

      await viewer.setViewport(600, 800);
      _expectMatricesClose(await camera.getProjectionMatrix(), expectedCustom);
      _expectMatricesClose(await camera.getCullingProjectionMatrix(), expectedCulling);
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

  test('FOV policies preserve the selected angle and update the aspect ratio', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();

      await camera.setProjectionFromHorizontalFieldOfView(70.0, 0.2, 200.0, 1.0);
      viewer.setCameraResizePolicy(camera, CameraResizePolicy.preserveHorizontalFov);
      await viewer.setViewport(1600, 900);
      final wide = await camera.getCullingProjectionMatrix();
      expect(wide.entry(1, 1) / wide.entry(0, 0), closeTo(16 / 9, 1e-5));
      expect(await camera.getHorizontalFieldOfView(), closeTo(70.0, 1e-3));
      expect(await camera.getNear(), closeTo(0.2, 1e-5));
      expect(await camera.getCullingFar(), closeTo(200.0, 1e-3));

      await camera.setProjectionFromVerticalFieldOfView(55.0, 0.3, 300.0, 1.0);
      viewer.setCameraResizePolicy(camera, CameraResizePolicy.preserveVerticalFov);
      await viewer.setViewport(1200, 600);
      final wider = await camera.getCullingProjectionMatrix();
      expect(wider.entry(1, 1) / wider.entry(0, 0), closeTo(2, 1e-5));
      expect(await camera.getVerticalFieldOfView(), closeTo(55.0, 1e-3));
      expect(await camera.getNear(), closeTo(0.3, 1e-5));
      expect(await camera.getCullingFar(), closeTo(300.0, 1e-3));
    });
  });

  test('a later resize can switch from fixed to automatic aspect updates', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.getActiveCamera();
      await camera.setProjection(Projection.Orthographic, -4.0, 4.0, -4.0, 4.0, 0.1, 50.0);
      viewer.setCameraResizePolicy(camera, CameraResizePolicy.fixed);
      await viewer.setViewport(1000, 500);
      expect((await camera.getProjectionMatrix()).storage[15], closeTo(1.0, 1e-6));

      await camera.setLensProjection(near: 0.1, far: 100.0, aspect: 1.0, focalLength: 28.0);
      final squareMatrix = await camera.getProjectionMatrix();

      viewer.setCameraResizePolicy(camera, CameraResizePolicy.preserveVerticalFov);
      await viewer.setViewport(1000, 500);
      final wideMatrix = await camera.getProjectionMatrix();
      expect(wideMatrix.storage[15], closeTo(0.0, 1e-6));
      expect(wideMatrix.storage[0], closeTo(squareMatrix.storage[0] / 2.0, 1e-5));
      expect(wideMatrix.storage[5], closeTo(squareMatrix.storage[5], 1e-5));
    });
  });

  test('owned cameras follow their own policies while inactive and after switching', () async {
    await withHeadlessViewer((viewer) async {
      final perspective = await viewer.getActiveCamera();
      final orthographic = await viewer.createCamera();
      await perspective.setProjectionFromHorizontalFieldOfView(70, 0.2, 200, 1);
      await orthographic.setProjection(Projection.Orthographic, -5, 5, -2, 2, 0, 50);
      final orthoMatrix = await orthographic.getProjectionMatrix();
      viewer.setCameraResizePolicy(perspective, CameraResizePolicy.preserveHorizontalFov);
      viewer.setCameraResizePolicy(orthographic, CameraResizePolicy.fixed);

      await viewer.setViewport(800, 400);
      _expectMatricesClose(await orthographic.getProjectionMatrix(), orthoMatrix);
      await viewer.setActiveCamera(orthographic);
      expect(viewer.getCameraResizePolicy(await viewer.getActiveCamera()), CameraResizePolicy.fixed);

      await viewer.setViewport(400, 800);
      _expectMatricesClose(await orthographic.getProjectionMatrix(), orthoMatrix);
      await viewer.setActiveCamera(perspective);
      final projection = await perspective.getCullingProjectionMatrix();
      expect(projection.entry(1, 1) / projection.entry(0, 0), closeTo(0.5, 1e-5));
      expect(await perspective.getHorizontalFieldOfView(), closeTo(70, 1e-3));
    });
  });

  test('an active external camera uses the viewer default and its configured override', () async {
    await withHeadlessViewer((viewer) async {
      final defaultCamera = await viewer.getActiveCamera();
      final camera = await app.createCamera();
      try {
        await camera.setProjectionFromVerticalFieldOfView(60, 0.1, 100, 1);
        await viewer.view.setCamera(camera);
        await viewer.setViewport(800, 400);

        final projection = await camera.getCullingProjectionMatrix();
        expect(projection.entry(1, 1) / projection.entry(0, 0), closeTo(2, 1e-5));
        expect(await camera.getVerticalFieldOfView(), closeTo(60, 1e-3));

        viewer.setCameraResizePolicy(camera, CameraResizePolicy.fixed);
        expect(viewer.getCameraResizePolicy(await viewer.getActiveCamera()), CameraResizePolicy.fixed);
        await viewer.setViewport(400, 800);
        _expectMatricesClose(await camera.getCullingProjectionMatrix(), projection);
      } finally {
        await viewer.view.setCamera(defaultCamera);
        await camera.destroy();
      }
    });
  });

  test('destroyCamera removes the policy when its entity is reused', () async {
    await withHeadlessViewer((viewer) async {
      final camera = await viewer.createCamera();
      final entity = camera.getEntity();
      viewer.setCameraResizePolicy(camera, CameraResizePolicy.fixed);
      await viewer.destroyCamera(camera);

      final replacement = await app.createCamera(targetEntity: entity);
      try {
        expect(viewer.getCameraResizePolicy(replacement), CameraResizePolicy.preserveVerticalFov);
      } finally {
        await replacement.destroy();
      }
    });
  });

  test('FFICamera rejects a null native pointer', () {
    expect(() => FFICamera(nullptr, app), throwsArgumentError);
  });

  test('setViewport resizes a view with a detached camera', () async {
    await withHeadlessViewer((viewer) async {
      await viewer.view.setCamera(null);
      expect(await viewer.view.getCamera(), isNull);
      await expectLater(viewer.getActiveCamera(), throwsStateError);

      await viewer.setViewport(800, 400);
      final viewport = await viewer.view.getViewport();
      expect(viewport.width, 800);
      expect(viewport.height, 400);
    });
  });

  test('setViewport rejects non-positive dimensions and preserves the projection', () async {
    await withHeadlessViewer((viewer) async {
      await viewer.setViewport(800, 400);
      final camera = await viewer.getActiveCamera();
      final projection = await camera.getProjectionMatrix();

      await expectLater(viewer.setViewport(0, 100), throwsArgumentError);
      await expectLater(viewer.setViewport(100, 0), throwsArgumentError);
      await expectLater(viewer.setViewport(-1, 100), throwsArgumentError);
      await expectLater(viewer.setViewport(100, -1), throwsArgumentError);

      final viewport = await viewer.view.getViewport();
      expect(viewport.width, 800);
      expect(viewport.height, 400);
      _expectMatricesClose(await camera.getProjectionMatrix(), projection);
    });
  });
}
