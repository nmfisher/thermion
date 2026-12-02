import 'package:ffigen_js/ffigen_js.dart' show NativeLibrary;
import 'package:reactphysics3d_dart/reactphysics3d_dart.dart';

// Both packages use ffigen_js's active Emscripten module. Restore the renderer's
// heap before yielding to the browser or invoking any Thermion API.
T withPhysicsBindings<T>(T Function() call) {
  final previous = NativeLibrary.instance;
  try {
    initializeReactPhysics3DWeb();
    return call();
  } finally {
    NativeLibrary.instance = previous;
  }
}
