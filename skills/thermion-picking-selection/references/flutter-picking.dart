// Add thermion_flutter and material_ui. Bundle assets/cube.glb and
// assets/default_env_ibl.ktx. Enable the silhouette and edge_outline helpers.
import 'package:material_ui/material_ui.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MaterialApp(home: PickPage()));

class PickPage extends StatefulWidget {
  const PickPage({super.key});
  @override
  State<PickPage> createState() => _PickPageState();
}

class _PickPageState extends State<PickPage> {
  ThermionViewer? _viewer;
  final _owners = <int, ThermionAsset>{};
  ThermionAsset? _selected;
  int _request = 0;
  Future<void> _changes = Future.value();

  Future<ThermionViewer> _create() async {
    final viewer = await ThermionFlutterPlugin.createViewer();
    try {
      await viewer.setPostProcessing(true);
      await viewer.loadIbl('assets/default_env_ibl.ktx');
      await viewer
          .addDirectLight(DirectLight.sun(direction: Vector3(0, -1, -1)));
      for (final x in [-2.3, 0.0, 2.3]) {
        final cube = await viewer.loadGltf('assets/cube.glb');
        await cube.transformToUnitCube();
        await cube.setTransform(Matrix4.translation(Vector3(x, 0, 0)) *
            await cube.getLocalTransform());
        for (final id in [cube.entity, ...await cube.getChildEntities()]) {
          _owners[id] = cube;
        }
      }
      final camera = await viewer.getActiveCamera();
      await camera.lookAt(Vector3(0, 2, 10), focus: Vector3.zero());
      if (mounted) _viewer = viewer;
      return viewer;
    } catch (_) {
      await viewer.dispose();
      rethrow;
    }
  }

  Future<void> _pick(Offset local, Size size) async {
    final viewer = _viewer;
    if (viewer == null || size.isEmpty) return;
    final request = ++_request;
    final vp = await viewer.view.getViewport();
    if (!mounted || request != _request || vp.width <= 0 || vp.height <= 0)
      return;
    final x = (local.dx * vp.width / size.width).floor();
    final y = (local.dy * vp.height / size.height).floor();
    if (x < 0 || y < 0 || x >= vp.width || y >= vp.height) return;
    // The hit arrives later. Serialize overlay work and skip obsolete results.
    await viewer.view.pick(x, y, (result) {
      if (!mounted || request != _request) return;
      _changes = _changes.then((_) async {
        if (!mounted || request != _request) return;
        final hit = _owners[result.entity];
        if (hit == _selected) return;
        if (_selected != null)
          await viewer.view.removeStencilHighlight(_selected!);
        _selected = null;
        if (!mounted || request != _request || hit == null) return;
        await viewer.view
            .setStencilHighlight(hit, r: 0, g: 1, b: 0, outlineWidth: 3);
        _selected = hit;
      }).catchError((Object error, StackTrace trace) {
        FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: trace));
      });
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (tap) =>
                      _pick(tap.localPosition, constraints.biggest),
                  child: SizedBox.expand(
                      child: ThermionWidget.create(viewerFactory: _create)),
                )),
      );
}
