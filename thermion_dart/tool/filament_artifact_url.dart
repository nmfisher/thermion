#!/usr/bin/env dart

/// Resolve a Filament artifact URL through the shipped pin.
///
/// Thin CLI over [resolveFilamentArtifact] in
/// `thermion_dart/lib/src/hooks/filament_artifacts.dart`, using only `dart:io`
/// and a relative import so it runs directly with `dart` (not `dart run`,
/// which would invoke native build hooks) and before `dart pub get`.
///
/// Usage:
///   dart thermion_dart/tool/filament_artifact_url.dart <platform> <variant>
///       [--version vX.Y.Z] [--pin PATH] [--name-only]
///
/// Defaults: version from the repo's `filament.version` file; pin from
/// `thermion_dart/filament.libs.json` relative to the repo root. `--name-only`
/// prints just the zip base name (no URL).
import 'dart:io';

import '../lib/src/hooks/filament_artifacts.dart';

const Set<String> _webgpuPlatforms = {'macos-webgpu', 'linux-webgpu', 'web-webgpu'};
const Set<String> _variants = {'release', 'debug'};

void _usageError(String message) {
  stderr.writeln('Error: $message');
  stderr.writeln(
    'Usage: dart thermion_dart/tool/filament_artifact_url.dart '
    '<platform> <variant> [--version vX.Y.Z] [--pin PATH] [--name-only]',
  );
  exit(2);
}

void main(List<String> args) {
  final positionals = <String>[];
  String? versionArg;
  String? pinArg;
  var nameOnly = false;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--name-only') {
      nameOnly = true;
    } else if (arg == '--version') {
      if (i + 1 >= args.length) _usageError('--version requires a value');
      versionArg = args[++i];
    } else if (arg.startsWith('--version=')) {
      versionArg = arg.substring('--version='.length);
    } else if (arg == '--pin') {
      if (i + 1 >= args.length) _usageError('--pin requires a value');
      pinArg = args[++i];
    } else if (arg.startsWith('--pin=')) {
      pinArg = arg.substring('--pin='.length);
    } else if (arg == '-h' || arg == '--help') {
      stdout.writeln(
        'Usage: dart thermion_dart/tool/filament_artifact_url.dart '
        '<platform> <variant> [--version vX.Y.Z] [--pin PATH] [--name-only]',
      );
      exit(0);
    } else if (arg.startsWith('-')) {
      _usageError('Unknown option: $arg');
    } else {
      positionals.add(arg);
    }
  }

  if (positionals.length != 2) {
    _usageError('Expected <platform> and <variant>, got ${positionals.length} positional argument(s)');
  }

  final rawPlatform = positionals[0];
  final variant = positionals[1];
  final validPlatforms = {...filamentPlatforms, ..._webgpuPlatforms};
  if (!validPlatforms.contains(rawPlatform)) {
    _usageError('Invalid platform "$rawPlatform"; expected one of ${(validPlatforms.toList()..sort()).join(', ')}');
  }
  if (!_variants.contains(variant)) {
    _usageError('Invalid variant "$variant"; expected release or debug');
  }

  // Script lives at <repo>/thermion_dart/tool/filament_artifact_url.dart.
  final repoRoot = File.fromUri(Platform.script).parent.parent.parent;

  final String version;
  if (versionArg != null) {
    version = versionArg;
  } else {
    final versionFile = File('${repoRoot.path}${Platform.pathSeparator}filament.version');
    final tokens = versionFile.readAsStringSync().trim().split(RegExp(r'\s+'));
    if (tokens.length < 2) {
      _usageError('Could not parse Filament version from ${versionFile.path}');
    }
    version = tokens[1];
  }
  if (!RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(version)) {
    _usageError('Expected a Filament release tag (vX.Y.Z), got "$version"');
  }

  final pinFile = File(
    pinArg ?? '${repoRoot.path}${Platform.pathSeparator}thermion_dart${Platform.pathSeparator}$filamentPinFileName',
  );
  String? pinContents;
  try {
    pinContents = pinFile.readAsStringSync();
  } on FileSystemException {
    // Missing/unreadable pin -> legacy key (same fallback as the hook).
    pinContents = null;
  }
  final pin = parseFilamentPin(pinContents);

  final webgpu = rawPlatform.endsWith(filamentWebgpuSuffix);
  final basePlatform = webgpu
      ? rawPlatform.substring(0, rawPlatform.length - filamentWebgpuSuffix.length)
      : rawPlatform;

  final resolution = resolveFilamentArtifact(version, basePlatform, variant, pin, webgpu: webgpu);
  stdout.writeln(nameOnly ? resolution.zipName : resolution.url);
}
