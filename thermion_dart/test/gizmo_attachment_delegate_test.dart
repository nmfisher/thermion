import 'package:test/test.dart';
import 'package:thermion_dart/src/input/src/implementations/fixed_orbit_camera_delegate_v2.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

MouseEvent _pointer(MouseEventType type, Vector2 position) =>
    MouseEvent(type, MouseButton.left, position, Vector2.zero());

Future<Vector2> _startDrag(GizmoAttachmentDelegate delegate) async {
  final app = delegate.viewer.app;
  final target = delegate.currentTarget!.entity;
  final context = await GizmoCameraContext.fetch(delegate.viewer);
  final position = context.projectToScreen(app.transformManager.getWorldTransform(target).getTranslation());
  await delegate.handle([_pointer(MouseEventType.buttonDown, position)]);
  expect(delegate.isDraggingGizmo, isTrue);
  expect(delegate.gizmo!.isActive, isTrue);
  return position;
}

void main() async {
  final helper = TestHelper('gizmo_attachment');
  await helper.setup();
  final app = FilamentApp.instance!;
  tearDownAll(app.destroy);

  late ThermionViewer viewer;
  late GizmoAttachmentDelegate delegate;
  late ThermionEntity first;
  late ThermionEntity second;

  setUp(() async {
    final (testViewer, swapChain) = await helper.createViewer(
      viewportDimensions: (width: 256, height: 256),
      cameraPosition: Vector3(0, 0, 5),
    );
    viewer = testViewer;
    addTearDown(() async {
      await viewer.dispose();
      await helper.disposeColorGradings();
      await app.destroySwapChain(swapChain);
    });

    first = await app.createEntity();
    addTearDown(() => app.destroyEntity(first));
    second = await app.createEntity();
    addTearDown(() => app.destroyEntity(second));
    await app.setTransform(second, Matrix4.translationValues(2, 1, 0));

    delegate = GizmoAttachmentDelegate(viewer: viewer, view: viewer.view, allowGizmoOnly: true);
    addTearDown(delegate.dispose);
  });

  test('setting the type before attachment creates the requested gizmo lazily', () async {
    await delegate.setGizmoType(TransformationGizmoType.rotation);
    expect(delegate.gizmo, isNull);

    await delegate.attachTo(AttachmentTarget.entity(first));
    final context = await GizmoCameraContext.fetch(viewer);
    final point = context.projectToScreen(Vector3(0.35, 0.35, 0));
    expect(await delegate.gizmo!.pickAxis(point.x.toInt(), point.y.toInt()), GizmoAxis.z);
  });

  test('detaching mid-drag clears the drag and reattachment starts a new one', () async {
    await delegate.attachTo(AttachmentTarget.entity(first));
    final before = app.transformManager.getLocalTransform(first);
    final dragStart = await _startDrag(delegate);
    await delegate.handle([_pointer(MouseEventType.move, dragStart + Vector2(40, 0))]);

    await delegate.detach();
    expect(delegate.currentTarget, isNull);
    expect(delegate.isDraggingGizmo, isFalse);
    expect(delegate.gizmo!.isActive, isFalse);

    await delegate.attachTo(AttachmentTarget.entity(second));
    await app.render();
    expect(app.transformManager.getLocalTransform(first), before);
    await _startDrag(delegate);
  });

  test('switching targets discards old drag motion and leaves the new target in place', () async {
    await delegate.attachTo(AttachmentTarget.entity(first));
    final before = app.transformManager.getLocalTransform(second);
    final dragStart = await _startDrag(delegate);
    await delegate.handle([_pointer(MouseEventType.move, dragStart + Vector2(40, 0))]);

    await delegate.attachTo(AttachmentTarget.entity(second));
    expect(delegate.currentTarget?.entity, second);
    expect(delegate.isDraggingGizmo, isFalse);
    expect(delegate.gizmo!.isActive, isFalse);
    await app.render();
    expect(app.transformManager.getLocalTransform(second), before);

    final context = await GizmoCameraContext.fetch(viewer);
    final targetPosition = context.projectToScreen(before.getTranslation());
    expect(await delegate.gizmo!.pickAxis(targetPosition.x.toInt(), targetPosition.y.toInt()), isNot(GizmoAxis.none));
  });

  test('scroll-only frames resize the gizmo after the orbit camera zooms', () async {
    final orbit = OrbitInputHandlerDelegate(
      viewer.view,
      viewer: viewer,
      app: app,
      sensitivity: const InputSensitivityOptions(scrollWheelSensitivity: 1),
    );
    addTearDown(orbit.dispose);
    await delegate.attachTo(AttachmentTarget.entity(first));
    final chain = ChainedDelegate([delegate, orbit]);

    final initialCamera = await GizmoCameraContext.fetch(viewer);
    // This point is beyond the X axis at either zoom when the gizmo is scaled
    // correctly, but falls within the axis after zooming with a stale scale.
    final point = initialCamera.projectToScreen(Vector3(1.6, 0, 0));
    final x = point.x.toInt();
    final y = point.y.toInt();
    expect(await delegate.gizmo!.pickAxis(x, y), GizmoAxis.none);

    await chain.handle([ScrollEvent(localPosition: point, delta: -3)]);
    expect((await GizmoCameraContext.fetch(viewer)).cameraPosition.length, closeTo(5, 0.001));
    await app.render();
    expect((await GizmoCameraContext.fetch(viewer)).cameraPosition.length, closeTo(2, 0.001));
    expect(await delegate.gizmo!.pickAxis(x, y), GizmoAxis.none);
  });

  for (final viewerFirst in [true, false]) {
    final owner = viewerFirst ? 'viewer' : 'delegate';
    test('$owner disposal drains pending input and prevents reattachment', () async {
      await delegate.attachTo(AttachmentTarget.entity(first));
      final dragStart = await _startDrag(delegate);
      await delegate.handle([_pointer(MouseEventType.move, dragStart + Vector2(40, 0))]);

      if (viewerFirst) await viewer.dispose();
      final disposal = delegate.dispose();
      await delegate.handle([_pointer(MouseEventType.buttonDown, dragStart)]);
      await delegate.attachTo(AttachmentTarget.entity(second));
      await disposal;
      await viewer.dispose();

      expect(delegate.currentTarget, isNull);
      expect(delegate.gizmo, isNull);
      expect(delegate.isDraggingGizmo, isFalse);
      await app.render();
    });
  }

  test('a delegate created for a disposed viewer ignores input and attachment', () async {
    await viewer.dispose();
    final lateDelegate = GizmoAttachmentDelegate(viewer: viewer, view: viewer.view);
    addTearDown(lateDelegate.dispose);
    await lateDelegate.handle([_pointer(MouseEventType.buttonDown, Vector2.zero())]);
    await lateDelegate.attachTo(AttachmentTarget.entity(first));
    expect(lateDelegate.gizmo, isNull);
    expect(lateDelegate.currentTarget, isNull);
  });
}
