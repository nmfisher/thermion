---
name: thermion-picking-selection
description: >
  Detect which 3D object a user clicked or tapped in Thermion, and show visual
  selection. Covers View.pick render queries with PickResult (entity, depth),
  screen-to-viewport coordinate mapping, silhouette outlines with
  setStencilHighlight, and transform gizmos. Use for click/tap
  detection on 3d objects, selecting meshes, selection outlines, highlighting,
  or dragging objects with a gizmo. Triggers: pick, picking, raycast, ray
  cast, click detection, tap, hit test, which object was clicked,
  select, selection, highlight, outline, silhouette, stencil, gizmo, drag
  object, transform gizmo.
---

`View.pick` queries a rendered viewport pixel and reports the entity and depth
through a callback. The view must be attached and rendering.

## Picking

```dart
// x and y are integer viewport pixels measured from the top-left.
await viewer.view.pick(x, y, (PickResult result) {
  if (result.entity != 0) {
    print('Hit entity ${result.entity} at depth ${result.depth}');
    // Map back to an asset: compare against asset.entity / child entities /
    // instance entities you tracked when loading.
  }
});
```

`PickResult` is a record: `entity`, `x`, `y`, `depth`, `fragX`, `fragY`,
`fragZ`. An entity of 0 means no hit.

Flutter's `GestureDetector` gives widget-local logical pixels. For a
`ThermionWidget` covering the same area, scale by the device pixel ratio
before picking. `View.pick` handles the Y conversion internally.

```dart
GestureDetector(
  onTapUp: (details) async {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final pixel = details.localPosition * ratio;
    await viewer.view.pick(pixel.dx.floor(), pixel.dy.floor(), (result) {
      // Handle the result when the render query completes.
    });
  },
  child: ThermionWidget(viewer: viewer),
)
```

To map a hit back to a loaded asset, keep the handles you got at load time
(`asset.entity`, `asset.getChildEntities()`, instance entities) and compare —
or tag entities on a visibility layer for coarse filtering.

## Selection outline

Enable `silhouette` and `edge_outline` under
`hooks.user_defines.thermion_dart.materials` in the app's `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    thermion_dart:
      materials:
        silhouette: true
        edge_outline: true
```

Once the view has a swapchain, highlight an asset loaded with the default
geometry settings:

```dart
await viewer.view.setStencilHighlight(
  asset,
  r: 0.0, g: 1.0, b: 0.0,
  outlineWidth: 3.0,  // pixels; constant regardless of camera distance
);
await viewer.view.removeStencilHighlight(asset);
```

The first call initializes the overlay on demand. It draws a silhouette of
every renderable in the asset by default. Pass `entity:` to highlight one
renderable. `primitiveIndex` is ignored.

## Gizmos (drag manipulators)

Enable `gizmo: true` in the same `materials` map. Use
`GizmoAttachmentDelegate` with a `DelegateInputHandler` to handle selection and
dragging. For custom input, create and attach a `TransformationGizmo`:

```dart
final gizmo = TransformationGizmo(viewer);
await gizmo.create(type: TransformationGizmoType.translation);
await gizmo.attachTo(selectedEntity);
// Route viewport pointer events to startDrag, updateDrag, and endDrag.
// Call await gizmo.dispose() before disposing the viewer.
```

## References

- `references/flutter-picking.dart` — Flutter app that outlines the cube
  tapped by the user.

## Docs

- No dedicated picking page on thermion.dev yet — the bundled reference and
  `examples/flutter/picking` in the thermion repository are canonical.
