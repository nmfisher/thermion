import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:thermion_dart/src/bindings/src/thermion_dart_js_interop.g.dart'
    as js;
import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart'
    hide NativeLibrary, Image_decode;
import 'package:thermion_dart/thermion_dart_web.dart' show WebCanvasViewport;
import 'package:thermion_examples_lib/examples_lib.dart';
import 'package:web/web.dart';

import 'effects_controls.dart';
import 'physics.dart';
import 'versions.dart';
import 'web_input_handler.dart';

/// Assets are served at a relative `assets/` path on web (the default web
/// resource loader fetches them over HTTP).
const assetsDir = "assets";

/// The rendering backend for this build, injected at compile time by
/// `dart run tool/build.dart --backend webgpu` (deploy.yml stages the
/// experimental WebGPU copy at /gallery/webgpu/). The default WebGL2 gallery
/// compiles without the define.
const _kBackend =
    String.fromEnvironment('THERMION_BACKEND', defaultValue: 'opengl');

Backend get _configuredBackend => switch (_kBackend) {
      'webgpu' => Backend.WEBGPU,
      _ => Backend.OPENGL,
    };

final _scenes = {...galleryScenes, 'physics_basics': setupPhysicsBasics};

Future<void> main() async {
  // Surface any failure into the DOM so headless verification can read it
  // (headless Chrome does not surface page console.log on stderr).
  try {
    await _boot();
  } catch (e, s) {
    final err = document.getElementById('error');
    if (err != null) {
      err.textContent = '$e\n$s';
    }
  }
}

/// Build the example-selector dropdown from the registry. Selecting an entry
/// reloads the page with `?example=<name>`.
void _buildSelector(String current) {
  final select = document.getElementById("example-select") as HTMLSelectElement;
  for (final name in _scenes.keys) {
    final opt = HTMLOptionElement();
    opt.value = name;
    opt.textContent = name;
    opt.selected = (name == current);
    select.appendChild(opt);
  }
  select.addEventListener(
      'change',
      (Event _) {
        final uri = Uri.parse(window.location.href);
        final q = Map<String, String>.from(uri.queryParameters)
          ..['example'] = select.value;
        window.location.assign(uri.replace(queryParameters: q).toString());
      }.toJS);
}

Future<void> _boot() async {
  Logger.root.onRecord.listen((record) => print(record));

  // Paint the bottom-right version badge before anything slow happens, so it
  // is visible even while the scene loads (it only reads compile-time consts).
  installVersionBadge();

  // Load the Emscripten module that index.html placed on window.thermion_dart.
  js.NativeLibrary.initBindings("thermion_dart");

  final canvas =
      document.getElementById("thermion_canvas") as HTMLCanvasElement;

  // ?example=NAME selects the scene; default to basics.
  final exampleName = Uri.base.queryParameters['example'] ?? 'basics';
  final embedded = Uri.base.queryParameters['embed'] == '1';
  final setup = _scenes[exampleName];
  final info = document.getElementById("info")!;

  // Populate the example-selector dropdown from the gallery scenes so it stays
  // in sync with the available examples. Changing it reloads with the new
  // ?example= value (a full reload is the only reliable way to switch scenes,
  // since the viewer exposes no scene-clear primitive).
  if (!embedded) {
    _buildSelector(exampleName);
  }

  if (setup == null) {
    throw ArgumentError(
        "Unknown example '$exampleName'. Available: ${_scenes.keys.join(', ')}");
  }

  final canvasViewport = WebCanvasViewport(canvas.id);
  final (w0, h0) = canvasViewport.initialSize;

  await FFIFilamentApp.create(
    config: FFIFilamentConfig(backend: _configuredBackend),
  );
  final app = FilamentApp.instance! as FFIFilamentApp;

  final viewer = ThermionViewerFFI(app: app);
  await viewer.initialized;
  viewer.onDispose(canvasViewport.dispose);

  // The loading overlay (declared in index.html) spans boot + the scene's asset
  // fetch (the animation scene pulls ~15MB). Its text is advanced here as each
  // phase completes, and the overlay is hidden once the first frame is drawn.
  final loading = document.getElementById('loading');
  final loadingText = document.getElementById('loading-text');

  // WebGL presents through a headless swapchain. WebGPU uses a canvas-bound
  // presenting swapchain instead; passing nullptr selects the engine's default
  // canvas (#thermion_canvas). Either way the same swapchain drives rendering
  // for the lifetime of the canvas, including across resizes.
  final swapChain = _configuredBackend == Backend.WEBGPU
      ? await app.createSwapChain(nullptr)
      : await app.createHeadlessSwapChain(w0, h0);
  await app.renderManager.attach(viewer.view, swapChain);
  await viewer.view.setViewport(w0, h0);

  // All gallery scenes use the same lens. Configure it with the real canvas
  // aspect before setup adds any lights or renderables, so partially loaded
  // scenes can never render through a temporary square projection.
  final camera = await viewer.getActiveCamera();
  await camera.setLensProjection(
    near: 0.1,
    far: 100.0,
    aspect: w0 / h0,
    focalLength: 28.0,
  );

  if (loadingText != null) {
    loadingText.textContent = 'Loading scene…';
  }
  await setup(viewer, assetsDir: assetsDir);
  if (exampleName == 'effects') {
    await installEffectsControls(viewer);
  } else if (effectSliders.isNotEmpty) {
    installGameEffectControls(switch (exampleName) {
      'rain_glass' => 'Rain-streaked glass',
      'water' => 'Ocean waves',
      'wetness' => 'Rain and puddles',
      'crystal_ice' => 'Crystal ice',
      'fog_light_shafts' => 'Fog and light shafts',
      'tornado' => 'Tornado',
      'sandstorm' => 'Sandstorm',
      'cloth' => 'Silk / Velvet / Woven',
      'hair_fur' => 'Hair and fur',
      'aurora' => 'Aurora',
      'nebula' => 'Nebula',
      'iridescence' => 'Iridescent materials',
      'interior_mapping' => 'Interior mapping',
      'subsurface' => 'Subsurface scattering',
      'car_paint' => 'Multi-flake car paint',
      'underwater_caustics' => 'Underwater caustics',
      'ferrofluid' => 'Magnetic ferrofluid',
      'volumetric_clouds' => 'Volumetric clouds',
      'windblown_grass' => 'Windblown grass',
      'stained_glass' => 'Stained glass',
      'procedural_galaxy' => 'Spiral galaxy',
      'bioluminescent_ocean' => 'Bioluminescent ocean',
      'cel_shading' => 'Cel shading',
      'sonar_pulse' => 'Sonar pulse',
      'healing_circle' => 'Healing circle',
      'crystal_growth' => 'Crystal growth',
      'interactive_snow' => 'Interactive snow',
      'showcase' => 'Storm Observatory',
      _ => 'Material controls',
    });
  }
  if (loadingText != null) {
    loadingText.textContent = 'Starting render loop…';
  }

  // Material scenes orbit their subject; sky scenes preserve the eye position
  // and rotate the initial view direction. Starting from the actual camera
  // pose avoids snapping to the ground on the first drag in the aurora scene.
  final target = effectCameraControls?.focus ?? Vector3.zero();
  final lookAround = effectCameraControls?.lookAround ?? false;
  final up = Vector3(0, 1, 0);
  final cameraModel = await camera.getModelMatrix();
  final camPos = cameraModel.getTranslation();
  final axis = cameraModel.getColumn(2);
  final direction =
      lookAround ? Vector3(-axis.x, -axis.y, -axis.z) : camPos - target;
  final r0 = direction.length == 0 ? 1.0 : direction.length;
  var radius = r0;
  var elevation = math.asin((direction.y / r0).clamp(-1.0, 1.0));
  var azimuth = math.atan2(direction.x, direction.z);
  var focalLength = await camera.getFocalLength();
  final near = await camera.getNear();
  final far = await camera.getCullingFar();
  const orbitSensitivity = 0.005;
  const scrollSensitivity = 0.01;
  final elevMax = math.pi / 2 - 0.05;

  void applyCamera() {
    final ce = math.cos(elevation);
    final direction = Vector3(
        ce * math.sin(azimuth), math.sin(elevation), ce * math.cos(azimuth));
    final eye = lookAround ? camPos : target + direction * radius;
    final focus = lookAround ? camPos + direction : target;
    camera.setModelMatrix(makeViewMatrix(eye, focus, up)..invert());
  }

  WebInputHandler(
    canvas: canvas,
    onDrag: (dx, dy) {
      effectCameraUserControlled = true;
      azimuth -= dx * orbitSensitivity;
      elevation = (elevation - dy * orbitSensitivity).clamp(-elevMax, elevMax);
      applyCamera();
    },
    onScroll: (s) {
      effectCameraUserControlled = true;
      if (lookAround) {
        focalLength = (focalLength * math.exp(-s * .001)).clamp(12.0, 80.0);
        camera.setLensProjection(
            near: near,
            far: far,
            aspect: canvas.clientWidth / math.max(canvas.clientHeight, 1),
            focalLength: focalLength);
      } else {
        radius = (radius + s * scrollSensitivity).clamp(1.0, 50.0);
        applyCamera();
      }
    },
  );

  info.textContent =
      '$exampleName — drag to ${lookAround ? 'look around' : 'orbit'}, scroll to zoom';
  final trail = activeSnowTrail;
  if (trail != null) {
    info.textContent = 'Tap for footprints · drag to orbit · Reset to replay';
    ({int id, double x, double y})? start;
    canvas.addEventListener(
        'pointerdown',
        ((PointerEvent e) {
          start = e.isPrimary && e.button == 0
              ? (id: e.pointerId, x: e.offsetX, y: e.offsetY)
              : null;
        }).toJS);
    canvas.addEventListener(
        'pointerup',
        ((PointerEvent e) {
          final down = start;
          start = null;
          if (down == null || e.pointerId != down.id) return;
          final dx = e.offsetX - down.x;
          final dy = e.offsetY - down.y;
          if (dx * dx + dy * dy > 25) return;
          final x = 2 * e.offsetX / canvas.clientWidth - 1;
          final y = 1 - 2 * e.offsetY / canvas.clientHeight;
          unawaited(trail.tap(camera, x, y));
        }).toJS);
    document
        .getElementById('effects-reset')
        ?.addEventListener('click', ((Event _) => trail.reset()).toJS);
  }

  // On web FILAMENT_SINGLE_THREADED is true: render() is fire-and-forget and
  // the C++ worker drives the actual rAF loop. Its RenderManager tick advances
  // animations using the worker's absolute monotonic frame time, so this pump
  // only requests a render. Updating the animation manager here with a Dart
  // frame delta would mix clock domains and repeatedly reset the pose.
  var firstFrame = true;
  num? firstTimestamp;
  late final JSFunction pump;
  Future<void> renderFrame(num timestamp) async {
    await canvasViewport
        .resizeIfNeeded(viewer.setViewport)
        .catchError((Object error) {
      print('Canvas resize failed: $error');
    });
    firstTimestamp ??= timestamp;
    // Material animation uses elapsed seconds, independently of the native
    // skeletal-animation clock. Await writes before requesting the next frame.
    final seconds = (timestamp - firstTimestamp!) / 1000;
    for (final animate in effectAnimators) {
      await animate(seconds);
    }
    await app.render();
    // The scene is built and a frame has been requested — drop the loading
    // overlay now (it has served through boot + the asset fetch). Done on the
    // first tick rather than right after setup() to avoid a black flash in the
    // gap between setup completing and the worker drawing its first frame.
    if (firstFrame) {
      firstFrame = false;
      loading?.setAttribute('hidden', '');
    }
    window.requestAnimationFrame(pump);
  }

  pump = ((num timestamp) {
    unawaited(
        renderFrame(timestamp).catchError((Object error, StackTrace stack) {
      final element = document.getElementById('error') as HTMLElement?;
      if (element != null) {
        element.textContent = '$error\n$stack';
      }
    }));
  }).toJS;
  window.requestAnimationFrame(pump);
}
