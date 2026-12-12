// Flutter example: the load/unload lifecycle of a ThermionViewer with a glTF
// asset. ThermionWidget.create owns the viewer for one mount.
//
// Declare assets/ and assets/FlightHelmet/ in pubspec.yaml and copy the
// FlightHelmet model and default environment KTX files into those directories.
//
// Adapted from examples/flutter/viewer in the thermion repository.

import 'package:flutter/material.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(home: HomePage());
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _showViewer = false;

  Future<ThermionViewer> _load() async {
    final viewer = await ThermionFlutterPlugin.createViewer();

    await viewer.loadGltf('assets/FlightHelmet/FlightHelmet.gltf');
    await viewer.loadSkybox('assets/default_env_skybox.ktx');
    await viewer.loadIbl('assets/default_env_ibl.ktx');

    final camera = await viewer.getActiveCamera();
    await camera.lookAt(Vector3(0, 1, 6));

    return viewer;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Stack(
      children: [
        if (_showViewer)
          Positioned.fill(child: ThermionWidget.create(viewerFactory: _load)),
        Center(
          child: FilledButton(
            onPressed: () => setState(() => _showViewer = !_showViewer),
            child: Text(_showViewer ? 'Unload' : 'Load'),
          ),
        ),
      ],
    ),
  );
}
