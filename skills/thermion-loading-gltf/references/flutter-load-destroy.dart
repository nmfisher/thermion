// Add thermion_flutter and material_ui. Bundle assets/cube.glb,
// assets/default_env_skybox.ktx and assets/default_env_ibl.ktx in pubspec.yaml.
import 'package:material_ui/material_ui.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MaterialApp(home: HomePage()));

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _visible = false;

  Future<ThermionViewer> _create() async {
    final viewer = await ThermionFlutterPlugin.createViewer();
    try {
      final asset = await viewer.loadGltf('assets/cube.glb');
      await asset.transformToUnitCube();
      await viewer.loadSkybox('assets/default_env_skybox.ktx');
      await viewer.loadIbl('assets/default_env_ibl.ktx');
      final camera = await viewer.getActiveCamera();
      await camera.lookAt(Vector3(0, 1, 4), focus: Vector3.zero());
      await viewer.setPostProcessing(true);
      return viewer;
    } catch (_) {
      await viewer.dispose();
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(children: [
          // This constructor owns disposal, including removal during async setup.
          if (_visible)
            Positioned.fill(
                child: ThermionWidget.create(viewerFactory: _create)),
          SafeArea(
              child: FilledButton(
            onPressed: () => setState(() => _visible = !_visible),
            child: Text(_visible ? 'Unload' : 'Load'),
          )),
        ]),
      );
}
