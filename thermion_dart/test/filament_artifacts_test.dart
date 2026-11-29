import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:thermion_dart/src/hooks/filament_artifacts.dart';

// A valid 64-char digest reused across tests.
const shaA = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const shaB = 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';

void main() {
  group('parseFilamentPin', () {
    test('null/empty → empty pin, no warnings', () {
      for (final raw in [null, '', '  \n']) {
        final warnings = <String>[];
        expect(parseFilamentPin(raw, warnings: warnings), isEmpty);
        expect(warnings, isEmpty);
      }
    });

    test('valid entries parsed; digests lowercased', () {
      final warnings = <String>[];
      final pin = parseFilamentPin(
        '{"macos/release": "${shaA.toUpperCase()}", "web/debug": "$shaB"}',
        warnings: warnings,
      );
      expect(pin, {'macos/release': shaA, 'web/debug': shaB});
      expect(warnings, isEmpty);
    });

    test('all platform slugs accepted', () {
      final entries = {for (final p in filamentPlatforms) '$p/release': shaA};
      final warnings = <String>[];
      final pin = parseFilamentPin(jsonEncode(entries), warnings: warnings);
      expect(pin.length, filamentPlatforms.length);
      expect(warnings, isEmpty);
    });

    test('webgpu-suffixed keys accepted; other suffixes rejected', () {
      final warnings = <String>[];
      final pin = parseFilamentPin(
        jsonEncode({'macos-webgpu/release': shaA, 'linux-webgpu/debug': shaB, 'macos-dawn/release': shaA}),
        warnings: warnings,
      );
      expect(pin, {'macos-webgpu/release': shaA, 'linux-webgpu/debug': shaB});
      expect(warnings, hasLength(1));
      expect(warnings.single, contains('macos-dawn/release'));
    });

    test('malformed JSON → empty pin + warning (legacy fallback)', () {
      final warnings = <String>[];
      expect(parseFilamentPin('{oops', warnings: warnings), isEmpty);
      expect(warnings, hasLength(1));
      expect(warnings.single, contains('not valid JSON'));
    });

    test('non-object JSON → empty pin + warning', () {
      for (final raw in ['[]', '"str"', '42']) {
        final warnings = <String>[];
        expect(parseFilamentPin(raw, warnings: warnings), isEmpty);
        expect(warnings, hasLength(1));
      }
    });

    test('bad entries dropped individually, good ones kept', () {
      final warnings = <String>[];
      final pin = parseFilamentPin(
        jsonEncode({
          'macos/release': shaA, // good
          'macos/profile': shaA, // bad variant
          ' amiga/release': shaA, // unknown platform
          'web/release': 'deadbeef', // short digest
          'ios/debug': '${shaA}0', // 65 chars
          'android/release': 'g' * 64, // non-hex
          'windows/debug': 12345, // non-string
          'linux': shaA, // missing variant
        }),
        warnings: warnings,
      );
      expect(pin, {'macos/release': shaA});
      expect(warnings, hasLength(7));
    });
  });

  group('resolveFilamentArtifact', () {
    test('unpinned → legacy URL, no digest, no cache suffix', () {
      final r = resolveFilamentArtifact('v1.77.2', 'macos', 'release', {});
      expect(r.zipName, 'filament-v1.77.2-macos-release.zip');
      expect(r.url, 'https://pub-c8b6266320924116aaddce03b5313c0a.r2.dev/filament-v1.77.2-macos-release.zip');
      expect(r.sha256, isNull);
      expect(r.cacheSuffix, '');
      expect(r.warnings, isEmpty);
    });

    test('pinned → hash-suffixed URL + full digest + cache suffix', () {
      final r = resolveFilamentArtifact('v1.77.2', 'macos', 'release', {'macos/release': shaA});
      expect(r.zipName, 'filament-v1.77.2-macos-release-0123456789abcdef.zip');
      expect(r.url, endsWith(r.zipName));
      expect(r.sha256, shaA);
      expect(r.cacheSuffix, '-0123456789abcdef');
    });

    test('pin entries are platform/variant-scoped', () {
      final pin = {'macos/release': shaA};
      // Same platform, other variant → legacy.
      expect(resolveFilamentArtifact('v1.77.2', 'macos', 'debug', pin).sha256, isNull);
      // Other platform → legacy.
      expect(resolveFilamentArtifact('v1.77.2', 'linux', 'release', pin).sha256, isNull);
    });

    test('different digests → different names and cache suffixes', () {
      final a = resolveFilamentArtifact('v1.77.2', 'web', 'release', {'web/release': shaA});
      final b = resolveFilamentArtifact('v1.77.2', 'web', 'release', {'web/release': shaB});
      expect(a.zipName, isNot(b.zipName));
      expect(a.cacheSuffix, isNot(b.cacheSuffix));
    });

    test('ios-simulator and linux-arm64 slugs resolve', () {
      final pin = {'ios-simulator/debug': shaA, 'linux-arm64/release': shaB};
      expect(
        resolveFilamentArtifact('v1.77.2', 'ios-simulator', 'debug', pin).zipName,
        'filament-v1.77.2-ios-simulator-debug-0123456789abcdef.zip',
      );
      expect(resolveFilamentArtifact('v1.77.2', 'linux-arm64', 'release', pin).cacheSuffix, '-ffffffffffffffff');
    });

    test('webgpu unpinned → legacy -webgpu URL, no digest', () {
      final r = resolveFilamentArtifact('v1.77.2', 'macos', 'release', {}, webgpu: true);
      expect(r.zipName, 'filament-v1.77.2-macos-release-webgpu.zip');
      expect(r.url, endsWith(r.zipName));
      expect(r.sha256, isNull);
      expect(r.cacheSuffix, '');
    });

    test('webgpu pinned → hash-suffixed URL after the -webgpu suffix', () {
      final r = resolveFilamentArtifact('v1.77.2', 'linux', 'release', {'linux-webgpu/release': shaA}, webgpu: true);
      expect(r.zipName, 'filament-v1.77.2-linux-release-webgpu-0123456789abcdef.zip');
      expect(r.url, endsWith(r.zipName));
      expect(r.sha256, shaA);
      expect(r.cacheSuffix, '-0123456789abcdef');
    });

    test('webgpu resolution ignores the canonical pin entry and vice versa', () {
      final pin = {'macos/release': shaA, 'macos-webgpu/release': shaB};
      // Canonical request must not pick up the webgpu entry...
      expect(resolveFilamentArtifact('v1.77.2', 'macos', 'release', pin).sha256, shaA);
      // ...and the webgpu request must not pick up the canonical entry.
      expect(resolveFilamentArtifact('v1.77.2', 'macos', 'release', pin, webgpu: true).sha256, shaB);
      // Canonical pin only → webgpu falls back to the legacy key.
      expect(
        resolveFilamentArtifact('v1.77.2', 'linux', 'release', {'linux/release': shaA}, webgpu: true).sha256,
        isNull,
      );
    });
  });

  group('encodeFilamentPin', () {
    test('sorted keys, stable output, trailing newline', () {
      final encoded = encodeFilamentPin({'web/release': shaB, 'macos/release': shaA});
      expect(encoded, endsWith('\n'));
      final decoded = jsonDecode(encoded) as Map;
      expect(decoded.keys.toList(), ['macos/release', 'web/release']);
      // Re-encoding a parsed pin is a fixed point (stable CI diffs).
      expect(encodeFilamentPin(parseFilamentPin(encoded)), encoded);
    });

    test('empty pin encodes as {}', () {
      expect(encodeFilamentPin({}), '{}\n');
    });
  });

  group('CLI and Python mirror parity', () {
    final repoRoot = Directory.current.parent;
    final pyScript = File(
      '${repoRoot.path}${Platform.pathSeparator}scripts${Platform.pathSeparator}filament-artifact-url.py',
    );
    final dartCli = File(
      '${Directory.current.path}${Platform.pathSeparator}tool${Platform.pathSeparator}filament_artifact_url.dart',
    );

    String? findPython() {
      for (final candidate in ['python3', 'python']) {
        try {
          final r = Process.runSync(candidate, ['--version']);
          if (r.exitCode == 0) return candidate;
        } on ProcessException {
          // Try next candidate.
        }
      }
      return null;
    }

    String runTool(String executable, List<String> args) {
      final result = Process.runSync(executable, args, workingDirectory: repoRoot.path);
      expect(
        result.exitCode,
        0,
        reason: '$executable ${args.join(' ')} failed (exit ${result.exitCode}): ${result.stderr}',
      );
      return (result.stdout as String).trim();
    }

    test('Dart CLI matches resolveFilamentArtifact across pinned, unpinned, webgpu, and fallback cases', () {
      expect(dartCli.existsSync(), isTrue);
      final tmp = Directory.systemTemp.createTempSync('filament_cli_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final validPin = File('${tmp.path}${Platform.pathSeparator}valid.json')
        ..writeAsStringSync(
          jsonEncode({'macos/release': shaA.toUpperCase(), 'web-webgpu/release': shaB, 'linux/debug': 'not-a-sha'}),
        );
      final malformedPin = File('${tmp.path}${Platform.pathSeparator}malformed.json')..writeAsStringSync('{oops');
      final missingPin = File('${tmp.path}${Platform.pathSeparator}missing.json');

      final cases = <({String platform, String variant, bool webgpu, File pinFile, bool nameOnly})>[
        (platform: 'macos', variant: 'release', webgpu: false, pinFile: validPin, nameOnly: false),
        (platform: 'macos', variant: 'release', webgpu: false, pinFile: validPin, nameOnly: true),
        (platform: 'web', variant: 'release', webgpu: true, pinFile: validPin, nameOnly: false),
        (platform: 'web', variant: 'release', webgpu: true, pinFile: validPin, nameOnly: true),
        // Canonical entry must not satisfy webgpu request and vice versa.
        (platform: 'macos', variant: 'release', webgpu: true, pinFile: validPin, nameOnly: false),
        (platform: 'web', variant: 'release', webgpu: false, pinFile: validPin, nameOnly: false),
        // Invalid/malformed/missing pins fall back to legacy keys.
        (platform: 'linux', variant: 'debug', webgpu: false, pinFile: validPin, nameOnly: false),
        (platform: 'macos', variant: 'release', webgpu: false, pinFile: malformedPin, nameOnly: false),
        (platform: 'macos', variant: 'release', webgpu: false, pinFile: missingPin, nameOnly: false),
      ];

      for (final c in cases) {
        final slug = c.webgpu ? '${c.platform}$filamentWebgpuSuffix' : c.platform;
        final cliOut = runTool(Platform.resolvedExecutable, [
          dartCli.path,
          slug,
          c.variant,
          '--version',
          'v1.77.2',
          '--pin',
          c.pinFile.path,
          if (c.nameOnly) '--name-only',
        ]);
        final pinContents = c.pinFile.existsSync() ? c.pinFile.readAsStringSync() : null;
        final expected = resolveFilamentArtifact(
          'v1.77.2',
          c.platform,
          c.variant,
          parseFilamentPin(pinContents),
          webgpu: c.webgpu,
        );
        expect(cliOut, c.nameOnly ? expected.zipName : expected.url, reason: 'case $c');
      }
    });

    test('scripts/filament-artifact-url.py matches Dart resolver on full platform/variant/pin matrix', () {
      if (!pyScript.existsSync()) {
        markTestSkipped('scripts/filament-artifact-url.py not present (outside monorepo)');
        return;
      }
      final python = findPython();
      expect(python, isNotNull, reason: 'python3/python required to cross-check scripts/filament-artifact-url.py');

      final tmp = Directory.systemTemp.createTempSync('filament_parity_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final mixedPin = File('${tmp.path}${Platform.pathSeparator}mixed.json')
        ..writeAsStringSync(
          jsonEncode({
            'macos/release': shaA.toUpperCase(),
            'ios-simulator/debug': shaB,
            'linux-arm64/release': shaA,
            'linux-webgpu/release': shaB.toUpperCase(),
            'web-webgpu/debug': shaA,
            'windows/release': 'bad-sha',
          }),
        );
      final emptyPin = File('${tmp.path}${Platform.pathSeparator}empty.json')..writeAsStringSync('{}');
      final malformedPin = File('${tmp.path}${Platform.pathSeparator}malformed.json')..writeAsStringSync('{oops');
      final missingPin = File('${tmp.path}${Platform.pathSeparator}missing.json');

      const webgpuPlatforms = ['macos', 'linux', 'web'];
      final allSlugs = [
        for (final p in filamentPlatforms) (platform: p, webgpu: false),
        for (final p in webgpuPlatforms) (platform: p, webgpu: true),
      ];

      // Full matrix against mixedPin + emptyPin, plus fallback checks on malformed/missing pins.
      for (final pinFile in [mixedPin, emptyPin]) {
        final parsedPin = parseFilamentPin(pinFile.readAsStringSync());
        for (final s in allSlugs) {
          final slug = s.webgpu ? '${s.platform}$filamentWebgpuSuffix' : s.platform;
          for (final variant in ['release', 'debug']) {
            for (final nameOnly in [false, true]) {
              final pyOut = runTool(python!, [
                pyScript.path,
                slug,
                variant,
                '--version',
                'v1.77.2',
                '--pin',
                pinFile.path,
                if (nameOnly) '--name-only',
              ]);
              final dartRes = resolveFilamentArtifact('v1.77.2', s.platform, variant, parsedPin, webgpu: s.webgpu);
              expect(
                pyOut,
                nameOnly ? dartRes.zipName : dartRes.url,
                reason: 'pin=${pinFile.path} slug=$slug variant=$variant nameOnly=$nameOnly',
              );
            }
          }
        }
      }

      for (final pinFile in [malformedPin, missingPin]) {
        final pyOut = runTool(python!, [
          pyScript.path,
          'macos',
          'release',
          '--version',
          'v1.77.2',
          '--pin',
          pinFile.path,
        ]);
        final dartRes = resolveFilamentArtifact('v1.77.2', 'macos', 'release', {});
        expect(pyOut, dartRes.url, reason: 'fallback pin=${pinFile.path}');
      }

      // Default repo filament.version + thermion_dart/filament.libs.json: Dart CLI == Python.
      for (final args in [
        ['web', 'release'],
        ['web-webgpu', 'release'],
        ['linux', 'release', '--name-only'],
      ]) {
        final pyOut = runTool(python!, [pyScript.path, ...args]);
        final dartOut = runTool(Platform.resolvedExecutable, [dartCli.path, ...args]);
        expect(pyOut, dartOut, reason: 'default repo args=$args');
      }
    });
  });
}
