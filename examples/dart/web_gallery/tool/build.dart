// Compile both Dart entry points with the same version badge for local and
// deployed galleries. thermion_dart.js/.wasm must already exist in web/ (run
// `dart run thermion_dart:download_web -o web` first if not).
//
//   dart run tool/build.dart          # version read from thermion_dart
//   dart run tool/build.dart --skip-version  # omit defines (badge shows "dev")
import 'dart:io';
import 'dart:isolate';

void main(List<String> args) async {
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

  final physicsLib = await Isolate.resolvePackageUri(
    Uri.parse('package:reactphysics3d_dart/'),
  );
  if (physicsLib == null) {
    throw StateError('Run dart pub get to resolve reactphysics3d_dart.');
  }
  for (final ext in ['js', 'wasm']) {
    final name = 'reactphysics3d_dart.$ext';
    await File.fromUri(physicsLib.resolve('../native/web/$name'))
        .copy('web/$name');
  }

  for (final target in [
    ['wasm', '-o', 'web/main.wasm'],
    ['js', '-O2', '-o', 'web/main.dart.js'],
  ]) {
    final result = await Process.run(
      Platform.resolvedExecutable,
      ['compile', ...target, ...defineArgs, 'web/main.dart'],
    );
    stdout.write(result.stdout);
    stderr.write(result.stderr);
    if (result.exitCode != 0) exit(result.exitCode);
  }
}
