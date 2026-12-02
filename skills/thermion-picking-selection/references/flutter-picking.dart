// Flutter example: tap picking with a selection outline. Three cubes; tapping
// one picks it (View.pick) and gives it a green outline.
//
// Expects assets/ declared in pubspec.yaml containing cube.glb plus the
// default environment IBL. In pubspec.yaml, set silhouette and edge_outline
// to true under hooks.user_defines.thermion_dart.materials.
//
// Adapted from examples/flutter/picking in the thermion repository.

import 'package:flutter/material.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(home: PickPage());
}

class PickPage extends StatefulWidget {
  const PickPage({super.key});

  @override
  State<PickPage> createState() => _PickPageState();
}

class _PickPageState extends State<PickPage> {
  bool _showViewer = false;
  bool _pickPending = false;
  ThermionViewer? _viewer;
  ThermionAsset? _selected;
  final _cubes = <ThermionAsset>[];

  Future<ThermionViewer> _load() async {
    final viewer = await ThermionFlutterPlugin.createViewer();

    await viewer.loadIbl('assets/default_env_ibl.ktx');
    await viewer.addDirectLight(DirectLight.sun(direction: Vector3(0, -1, -1)));

    for (final x in [-1.5, 0.0, 1.5]) {
      final cube = await viewer.loadGltf('assets/cube.glb');
      await cube.transformToUnitCube();
      await cube.setTransform(Matrix4.translation(Vector3(x, 0, 0)));
      _cubes.add(cube);
    }

    final camera = await viewer.getActiveCamera();
    await camera.lookAt(Vector3(2, 2, 4), focus: Vector3(0, 0, 0));

    _viewer = viewer;
    return viewer;
  }

  Future<void> _onTapUp(TapUpDetails details) async {
    final viewer = _viewer;
    if (viewer == null || _pickPending) return;
    final pixel =
        details.localPosition * MediaQuery.devicePixelRatioOf(context);
    final viewport = await viewer.view.getViewport();
    final x = pixel.dx.floor();
    final y = pixel.dy.floor();
    if (!mounted ||
        _pickPending ||
        viewport.width <= 1 ||
        viewport.height <= 1 ||
        x < 0 ||
        y < 0 ||
        x >= viewport.width ||
        y >= viewport.height) {
      return;
    }

    _pickPending = true;
    try {
      await viewer.view.pick(x, y, (result) async {
        try {
          if (mounted && result.entity != 0) {
            await _highlightHit(viewer, result.entity);
          }
        } finally {
          _pickPending = false;
        }
      });
    } catch (_) {
      _pickPending = false;
      rethrow;
    }
  }

  Future<void> _highlightHit(
    ThermionViewer viewer,
    ThermionEntity entity,
  ) async {
    for (final cube in _cubes) {
      final hit = entity == cube.entity || await cube.containsChild(entity);
      if (!mounted) return;
      if (!hit) continue;
      if (cube == _selected) return;

      final previous = _selected;
      if (previous != null) {
        await viewer.view.removeStencilHighlight(previous);
        if (!mounted) return;
      }
      await viewer.view.setStencilHighlight(cube, r: 0, g: 1, b: 0);
      _selected = cube;
      return;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: !_showViewer
        ? Center(
            child: FilledButton(
              onPressed: () => setState(() => _showViewer = true),
              child: const Text('Load'),
            ),
          )
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: _onTapUp,
            child: ThermionWidget.create(viewerFactory: _load),
          ),
  );
}
