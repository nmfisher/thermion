import 'dart:io';

import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'package:thermion_examples_lib/examples_lib.dart';

/// Native rendering checks for the interactive game-effect examples.
/// Run from headless_runner, e.g.:
/// dart run bin/verify_material_controls.dart game_effects_iridescence
/// Requires a native GPU backend; this is intentionally not a unit test.
Future<void> main(List<String> args) async {
  const speedChecks = {
    'game_effects_hair_fur',
    'game_effects_aurora',
    'game_effects_nebula',
    'game_effects_iridescence',
  };
  const supported = {
    ...speedChecks,
    'game_effects_volumetric_clouds',
    'game_effects_water',
    'game_effects_wetness',
    'game_effects_crystal_ice',
    'game_effects_windblown_grass',
    'game_effects_stained_glass',
    'game_effects_car_paint',
    'game_effects_ferrofluid',
    'game_effects_invisibility_cloak',
    'game_effects_subsurface',
    'game_effects_procedural_galaxy',
    'game_effects_bioluminescent_ocean',
    'game_effects_cel_shading',
    'game_effects_sonar_pulse',
    'game_effects_healing_circle',
    'game_effects_crystal_growth',
    'game_effects_interactive_snow',
  };
  if (args.length != 1 || !supported.contains(args.single)) {
    stderr.writeln('Choose one of: ${supported.join(', ')}');
    exit(64);
  }
  final name = args.single;
  const size = 768, time = 3.2, later = 13.2;
  await FFIFilamentApp.create(
      config: FFIFilamentConfig(
          loadResource: (uri) =>
              File(uri.replaceFirst('file://', '')).readAsBytes()));
  final app = FilamentApp.instance! as FFIFilamentApp;
  final swapChain = await app.createHeadlessSwapChain(size, size);
  final viewer = ThermionViewerFFI(app: app);
  await viewer.initialized;
  await app.renderManager.attach(viewer.view, swapChain);
  await viewer.view.setViewport(size, size);
  await registry[name]!(viewer,
      assetsDir: 'file://${Directory.current.path}/../../assets');
  // Compare shader behavior without frame-varying post-process dither noise.
  // Re-enable the scene's setting for the final appearance/extrema captures.
  final dithering = await viewer.view.isDitheringEnabled();
  await viewer.view.setDithering(false);
  final output = Directory('output/control_checks')
    ..createSync(recursive: true);

  Future<Float32List> frame(double t, String suffix) async {
    for (final animate in effectAnimators) {
      await animate(t);
    }
    final capture = await app.capture(swapChain,
        view: viewer.view,
        pixelDataFormat: PixelDataFormat.RGBA,
        pixelDataType: PixelDataType.FLOAT,
        render: true);
    final bytes = capture.first.$2;
    final pixels = Float32List.view(
        bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
    if (pixels.any((p) => !p.isFinite)) {
      throw StateError('Nonfinite pixels: $suffix');
    }
    final png = await pixelBufferToPng(bytes, size, size,
        hasAlpha: true, isFloat: true, linearToSrgb: true);
    await File('${output.path}/${name}_$suffix.png').writeAsBytes(png);
    return Float32List.fromList(pixels);
  }

  double difference(Float32List a, Float32List b) {
    var total = 0.0;
    for (var i = 0; i < a.length; i++) {
      if (i % 4 != 3) total += (a[i] - b[i]).abs();
    }
    return total / (a.length * .75);
  }

  void changed(Float32List a, Float32List b, String label) {
    final d = difference(a, b);
    stdout.writeln('$label MAE: $d');
    if (d < .00002) throw StateError('$label produced no visible change');
  }

  void unchanged(Float32List a, Float32List b, String label) {
    final d = difference(a, b);
    stdout.writeln('$label MAE: $d');
    if (d > .00001) throw StateError('$label unexpectedly changed');
  }

  Future<void> set(String label, double value) =>
      effectSliders.singleWhere((s) => s.label == label).setValue(value);
  Future<void> reset() async {
    for (final slider in effectSliders) {
      await slider.setValue(slider.initialValue);
    }
  }

  final baseline = await frame(time, 'baseline');
  changed(baseline, await frame(later, 'later'), 'Animation');
  if (speedChecks.contains(name)) {
    final speedLabel = name.endsWith('hair_fur')
        ? 'Wind speed'
        : name.endsWith('iridescence')
            ? 'Flow speed'
            : 'Animation speed';
    await set(speedLabel, 0);
    unchanged(await frame(time, 'frozen'), await frame(later, 'frozen_later'),
        'Zero speed');
    await reset();
  }

  if (name.endsWith('hair_fur')) {
    await set('Hair anisotropy', 0);
    changed(baseline, await frame(time, 'isotropic'), 'Hair anisotropy');
    await reset();
    await set('Fur length', 0);
    changed(baseline, await frame(time, 'shaved'), 'Fur length');
    await reset();
    await set('Wind strength', 0);
    unchanged(await frame(time, 'still'), await frame(later, 'still_later'),
        'Zero wind');
  } else if (name.endsWith('aurora')) {
    await set('Aurora brightness', 0);
    final clear = await frame(time, 'clear');
    changed(baseline, clear, 'Aurora brightness');
    unchanged(clear, await frame(later, 'clear_later'), 'Disabled aurora');
    await set('Stars', 0);
    changed(clear, await frame(time, 'no_stars'), 'Stars');
    await reset();
    await set('Color shift', 1);
    changed(baseline, await frame(time, 'alternate_color'), 'Aurora color');
  } else if (name.endsWith('nebula')) {
    await set('Dark dust', 0);
    changed(baseline, await frame(time, 'no_dust'), 'Dark dust');
    await reset();
    await set('Emission', 0);
    changed(baseline, await frame(time, 'no_emission'), 'Emission');
    await reset();
    await set('Gas density', 0);
    await set('Dark dust', 0);
    final clear = await frame(time, 'clear');
    changed(baseline, clear, 'Empty nebula');
    unchanged(clear, await frame(later, 'clear_later'), 'Empty sky');
  } else if (name.endsWith('iridescence')) {
    await set('Iridescence', 0);
    changed(baseline, await frame(time, 'uncoated'), 'Iridescence');
    await reset();
    await set('Film thickness (nm)', 800);
    changed(baseline, await frame(time, 'thicker'), 'Film thickness');
    await reset();
    await set('Thickness variation', 0);
    unchanged(await frame(time, 'uniform'), await frame(later, 'uniform_later'),
        'Uniform film');
    await set('Film thickness (nm)', 0);
    await set('Film refractive index', 1.05);
    final bare = await frame(time, 'zero_thickness');
    await set('Film refractive index', 2.4);
    unchanged(bare, await frame(time, 'zero_thickness_high_ior'),
        'Zero-thickness film invariance');
  } else if (name.endsWith('invisibility_cloak')) {
    final solid = await frame(1.0, 'solid');
    final cloaked = await frame(3.55, 'cloaked');
    final transition = await frame(0.0, 'transition');
    changed(solid, cloaked, 'Cloak sweep');
    changed(solid, transition, 'Cloak activation');
    changed(cloaked, transition, 'Cloak deactivation');
  } else {
    if (effectSliders.isEmpty) throw StateError('No controls for $name');
    for (final (i, slider) in effectSliders.indexed) {
      await slider.setValue(slider.min);
      final low = await frame(time, 'min_$i');
      await slider.setValue(slider.max);
      changed(low, await frame(time, 'max_$i'), slider.label);
      await slider.setValue(slider.initialValue);
    }
    if (name.endsWith('volumetric_clouds')) {
      await set('Cloud cover', 0);
      unchanged(await frame(time, 'clear'), await frame(later, 'clear_later'),
          'Cloudless sky');
      await reset();
    }
    if (name.endsWith('_water')) {
      await set('Wave height', 0);
      final calm = await frame(time, 'calm');
      await set('Whitecaps', 0);
      unchanged(calm, await frame(time, 'calm_no_foam'), 'Calm sea');
      await reset();
    }
    if (name.endsWith('wetness')) {
      await set('Rainfall', 0);
      final still = await frame(time, 'still');
      unchanged(still, await frame(later, 'still_later'), 'Still puddles');
      await set('Ground wetness', 0);
      final dry = await frame(time, 'dry');
      changed(still, dry, 'Standing water');
      await set('Rainfall', 1);
      unchanged(dry, await frame(time, 'dry_rain'), 'Dry ground');
      await reset();
    }
    if (name.endsWith('ferrofluid')) {
      await set('Magnetic field', 0);
      final sphere = await frame(time, 'no_field');
      await set('Spike frequency', 8.4);
      unchanged(sphere, await frame(time, 'no_field_dense'), 'Zero field');
      await reset();
    }
    if (name.endsWith('car_paint')) {
      await set('Flake sparkle', 0);
      final plain = await frame(time, 'plain');
      await set('Flake density', 32);
      unchanged(plain, await frame(time, 'plain_coarse'), 'Disabled flakes');
      await reset();
    }
    if (name.endsWith('interactive_snow')) {
      final trail = activeSnowTrail!;
      final walking = await frame(time, 'walking');
      await trail.tap(await viewer.getActiveCamera(), .52, .2);
      changed(walking, await frame(time, 'tap'), 'Off-centre footprint');
      final filled = await frame(later, 'filled');
      unchanged(filled, await frame(later + 1, 'still'), 'Filled footprints');
      trail.reset();
      unchanged(walking, await frame(time, 'reset'), 'Walking path reset');
    }
  }

  // Maximum and minimum settings must stay finite, including the transparent
  // bubble, zero-length fur, and empty sky. Keep these captures for inspection.
  await viewer.view.setDithering(dithering);
  for (final slider in effectSliders) {
    await slider.setValue(slider.max);
  }
  await frame(time, 'maximum');
  for (final slider in effectSliders) {
    await slider.setValue(slider.min);
  }
  await frame(time, 'minimum');
  await reset();
  final camera = await viewer.getActiveCamera();
  if (name.endsWith('car_paint')) {
    effectCameraUserControlled = true;
    await camera.lookAt(Vector3(.32, 2.36, 1.6), focus: Vector3(0, .46, 0));
  } else if (name.endsWith('invisibility_cloak')) {
    await camera.lookAt(Vector3(-1.2, 0.4, 2.55), focus: Vector3(0, -.2, 0));
  } else if (name.endsWith('crystal_ice')) {
    effectCameraUserControlled = true;
    await camera.lookAt(Vector3(-2.4, 1.4, 2.8), focus: Vector3.zero());
  } else if (name.endsWith('aurora') || name.endsWith('nebula')) {
    await camera.lookAt(Vector3(0, 1.7, 8), focus: Vector3(3, 20, 12));
  } else {
    await camera.lookAt(Vector3(-4, 2.8, -9), focus: Vector3(0, 1.3, 0));
  }
  await frame(time, 'alternate_view');
  stdout.writeln('PASS: $name');
  await stdout.flush();
  // Match run_example.dart: native teardown can deadlock after capture.
  exit(0);
}
