---
name: thermion-picking-selection
description: >
  Select and highlight Thermion meshes or instances with View.pick, Flutter
  gestures, viewport mapping, silhouette outlines and transform gizmos. Use
  for click or tap hit testing, incorrect high-DPI picks, missing outlines,
  stale selection callbacks or dragging a selected object.
---

## Map the pointer into the rendered area

`View.pick` queues a screen-space query. A later frame delivers the result.
Keep rendering until it arrives. Awaiting registration does not mean the hit is
available. Use widget-local coordinates relative to the displayed scene. Remove
letterbox offsets first. Ignore taps in the bars. For a full-size image with a
zero-offset viewport and nonzero `Size size` use the following conversion.

```dart
final vp = await viewer.view.getViewport();
final x = (local.dx * vp.width / size.width).floor();
final y = (local.dy * vp.height / size.height).floor();
if (x >= 0 && x < vp.width && y >= 0 && y < vp.height) {
  await viewer.view.pick(x, y, (result) {
    if (result.entity != 0) print('Hit ${result.entity} at ${result.depth}');
  });
}
```

The API takes top-left viewport coordinates. Thermion flips Y internally.
Using device pixel ratio alone fails when a surface has its own render scale.
Check all corners after resize. An entity of 0 means no hit. Map renderable
child IDs to the owning asset or instance at load time. Update this map on
destroy. Retain a request number and ignore callbacks after a later tap or
widget removal.

## Draw an outline

Enable both material helpers in the native app's pubspec.yaml. Include the
equivalent helpers in the web engine when targeting the browser.

```yaml
hooks:
  user_defines:
    thermion_dart:
      materials:
        silhouette: true
        edge_outline: true
```

```dart
final asset = await viewer.loadGltf('assets/cube.glb');
await viewer.view.setStencilHighlight(asset,
    r: 0, g: 1, b: 0, outlineWidth: 3);
await viewer.view.removeStencilHighlight(asset);
```

Despite the API name, the current FFI path renders silhouettes and detects
edges in a second pass. It initializes the overlay on demand. No barycentric
vertex rebuild or explicit stencil switch is required. Omit `entity:` to cover
the root and its renderable descendants. To select a part pass a renderable
entity. `primitiveIndex` is ignored. Clear highlights before destroying assets.
Measure overlay cost at the actual viewport resolution.

## Gizmos

Enable the `gizmo` helper for `await viewer.getGizmo(GizmoType.translation)`.
The separate translation axis visualization uses `translation_axis`. Keep
camera orbit and gizmo drag mutually exclusive for one pointer sequence.

See [the complete Flutter picker](references/flutter-picking.dart) for three
cubes, hit mapping and serialized selection changes. Use `thermion_flutter`
and `material_ui` and bundle the files listed in the example.
