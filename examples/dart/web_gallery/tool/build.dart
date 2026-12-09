// Compile the gallery's Dart entry points with the same version badge for
// local and deployed galleries. thermion_dart.js/.wasm must already exist in
// the output directory (run `dart run thermion_dart:download_web -o web` first
// if not).
//
//   dart run tool/build.dart            # WebGL2 gallery into web/, version read
//                                       # from thermion_dart
//   dart run tool/build.dart --skip-version  # omit defines (badge shows "dev")
//   dart run tool/build.dart --backend webgpu --output-dir <dir>
//                                       # the experimental WebGPU copy that
//                                       #   deploy.yml stages at /gallery/webgpu/
//
// Environment:
//   THERMION_WEBGPU_GALLERY=true   The same deploy also built the WebGPU copy,
//                                  so the WebGL2 badge links to it (deploy.yml
//                                  sets this from the WebGPU step's outcome;
//                                  unset for local builds).
import 'dart:io';
import 'dart:isolate';

/// `--backend` values → the `THERMION_BACKEND` compile-time define read by
/// web/main.dart (`Backend.WEBGPU`) and web/versions.dart (badge label).
const _backends = {'webgl2': 'opengl', 'webgpu': 'webgpu'};

/// Where deploy.yml stages the WebGPU copy, linked from the WebGL2 badge.
const _webGPUGalleryPath = '/gallery/webgpu/';

void main(List<String> args) async {
  String backend = 'webgl2';
  String outputDir = 'web';
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--backend') {
      if (i + 1 >= args.length || !_backends.containsKey(args[i + 1])) {
        stderr.writeln(
            '--backend requires one of: ${_backends.keys.join(', ')}.');
        exit(64);
      }
      backend = args[++i];
    } else if (args[i] == '--output-dir') {
      if (i + 1 >= args.length || args[i + 1].isEmpty) {
        stderr.writeln('--output-dir requires a directory.');
        exit(64);
      }
      outputDir = args[++i];
    } else if (args[i] != '--skip-version') {
      stderr.writeln("Unknown option '${args[i]}'.");
      exit(64);
    }
  }
  final skipVersion = args.contains('--skip-version');

  final repoRoot = Directory('../../..').absolute.path;
  final pubspec = File('$repoRoot/thermion_dart/pubspec.yaml');
  final filamentVersionFile = File('$repoRoot/filament.version');

  var defineArgs = <String>[];
  if (!skipVersion) {
    final versionMatch = RegExp(
      r'^version:\s*(.+)$',
      multiLine: true,
    ).firstMatch(pubspec.readAsStringSync());
    if (versionMatch == null) {
      stderr.writeln('Could not read version from ${pubspec.path}');
      exit(1);
    }
    final filamentVersion =
        filamentVersionFile.readAsStringSync().trim().split(' ').last;
    defineArgs = [
      '-DTHERMION_VERSION=${versionMatch.group(1)!.trim()}',
      '-DFILAMENT_VERSION=$filamentVersion',
    ];
  }
  // The WebGL2 gallery compiles exactly as before (its backend define defaults
  // to opengl); only the WebGPU copy passes THERMION_BACKEND explicitly.
  if (backend == 'webgpu') {
    defineArgs.add('-DTHERMION_BACKEND=${_backends[backend]}');
  } else if (Platform.environment['THERMION_WEBGPU_GALLERY'] == 'true') {
    defineArgs.add('-DTHERMION_WEBGPU_GALLERY=$_webGPUGalleryPath');
  }

  Directory(outputDir).createSync(recursive: true);
  final physicsLib = await Isolate.resolvePackageUri(
    Uri.parse('package:reactphysics3d_dart/'),
  );
  if (physicsLib == null) {
    throw StateError('Run dart pub get to resolve reactphysics3d_dart.');
  }
  for (final ext in ['js', 'wasm']) {
    final name = 'reactphysics3d_dart.$ext';
    await File.fromUri(physicsLib.resolve('../native/web/$name'))
        .copy('$outputDir/$name');
  }

  // The WebGPU copy has no dart2js fallback: every browser with WebGPU also
  // runs Dart's WasmGC output, and the JavaScript entry point would run the
  // WebGL2 backend against the WebGPU engine if a browser ever fell back to it.
  final targets = [
    ['wasm', '-o', '$outputDir/main.wasm'],
    if (backend == 'webgl2') ['js', '-O2', '-o', '$outputDir/main.dart.js'],
  ];
  for (final target in targets) {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['compile', ...target, ...defineArgs, 'web/main.dart'],
    );
    stdout.write(result.stdout);
    stderr.write(result.stderr);
    if (result.exitCode != 0) exit(result.exitCode);
  }
}
