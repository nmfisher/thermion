// Minimal Thermion Flutter app using the high-level ViewerWidget.
//
// Expects an assets/ folder (declared in pubspec.yaml) containing:
//   cube.glb, default_env_skybox.ktx, default_env_ibl.ktx
//
// Adapted from examples/flutter/quickstart in the thermion repository.

import 'package:material_ui/material_ui.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Thermion quickstart',
        theme: ThemeData(useMaterial3: true),
        home: const HomePage(),
      );
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: ViewerWidget(
          assetPath: 'assets/cube.glb',
          skyboxPath: 'assets/default_env_skybox.ktx',
          iblPath: 'assets/default_env_ibl.ktx',
          directLight: DirectLight.sun(direction: Vector3(0, -1, -1)),
          transformToUnitCube: true,
          initialCameraPosition: Vector3(0, 2, 4),
          manipulatorType: ManipulatorType.ORBIT,
          onViewerAvailable: (viewer) async {
            await viewer.setPostProcessing(true);
          },
        ),
      );
}
