// Add thermion_flutter and material_ui. Bundle assets/ (cube_with_morph_targets.glb
// and default_env_ibl.ktx) in the Flutter pubspec.
import 'package:material_ui/material_ui.dart';
import 'package:thermion_flutter/thermion_flutter.dart';

void main() => runApp(const MaterialApp(home: PlayerPage()));

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key});
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  ThermionAsset? _asset;
  List<String> _labels = [];
  int? _playing;
  bool _changing = false;

  Future<ThermionViewer> _create() async {
    final viewer = await ThermionFlutterPlugin.createViewer();
    try {
      await viewer.setPostProcessing(true);
      await viewer.loadIbl('assets/default_env_ibl.ktx');
      await viewer
          .addDirectLight(DirectLight.sun(direction: Vector3(0, -1, -1)));
      final root = await viewer.loadGltf('assets/cube_with_morph_targets.glb');
      final asset = await root.getInstance(0);
      final camera = await viewer.getActiveCamera();
      await camera.lookAt(Vector3(4, 3, 4), focus: Vector3.zero());

      final manager = viewer.app.animationManager;
      final count = manager.getGltfAnimationCount(asset);
      final labels = List.generate(count, (i) {
        final name = manager.getGltfAnimationName(asset, i);
        return '${i + 1}. ${name == null || name.isEmpty ? "Clip" : name}';
      });
      if (count > 0) {
        await manager.addGltfAnimationComponent(asset);
        // Continuous rendering already advances this clock.
        await asset.playGltfAnimation(0, loop: true);
      }
      if (mounted) {
        setState(() {
          _asset = asset;
          _labels = labels;
          _playing = count == 0 ? null : 0;
        });
      }
      return viewer;
    } catch (_) {
      await viewer.dispose();
      rethrow;
    }
  }

  Future<void> _select(int? index) async {
    final asset = _asset;
    if (asset == null || _changing || index == _playing) return;
    setState(() => _changing = true);
    try {
      if (index == null) {
        await asset.stopGltfAnimation(_playing!);
      } else {
        await asset.playGltfAnimation(index,
            loop: true,
            replaceActive: true,
            crossfade: _playing == null ? 0 : 0.2);
      }
      if (mounted) setState(() => _playing = index);
    } finally {
      if (mounted) setState(() => _changing = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(children: [
          Positioned.fill(child: ThermionWidget.create(viewerFactory: _create)),
          if (_asset != null)
            SafeArea(
                child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _labels.isEmpty
                        ? const Text('No animation clips')
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            DropdownButton<int>(
                              value: _playing,
                              hint: const Text('Play'),
                              items: [
                                for (var i = 0; i < _labels.length; i++)
                                  DropdownMenuItem(
                                      value: i, child: Text(_labels[i])),
                              ],
                              onChanged: _changing ? null : _select,
                            ),
                            FilledButton(
                                onPressed: _changing || _playing == null
                                    ? null
                                    : () => _select(null),
                                child: const Text('Stop')),
                          ]))),
        ]),
      );
}
