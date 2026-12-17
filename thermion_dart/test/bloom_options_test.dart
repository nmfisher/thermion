@Timeout(const Duration(seconds: 600))
import 'dart:math' as math;

import 'package:image/image.dart';
import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';

import 'helpers.dart';

/// Bloom options.
///
/// [View.setBloom] builds a default `filament::View::BloomOptions` and only
/// sets `enabled`/`strength`, so every call resets the other fields - above
/// all `threshold`, which stays on. With thresholding on, the engine only
/// feeds pixels at or above 1.0 (linear light) into the bloom, so a scene
/// whose brightest pixel is below 1.0 never blooms, whatever the strength.
/// [View.setBloomOptions] copies every field instead.
void main() async {
  final testHelper = TestHelper("bloom_options");
  await testHelper.setup();

  /// The engine's defaults, as documented on [BloomOptions].
  const engineDefaults = BloomOptions();

  /// Compares every field of a [BloomOptions] read back from a view.
  void expectBloomOptions(BloomOptions actual, BloomOptions expected, {String? reason}) {
    expect(actual.dirt, expected.dirt, reason: reason);
    expect(actual.dirtStrength, closeTo(expected.dirtStrength, 1e-6), reason: reason);
    expect(actual.strength, closeTo(expected.strength, 1e-6), reason: reason);
    expect(actual.resolution, expected.resolution, reason: reason);
    expect(actual.levels, expected.levels, reason: reason);
    expect(actual.blendMode, expected.blendMode, reason: reason);
    expect(actual.threshold, expected.threshold, reason: reason);
    expect(actual.enabled, expected.enabled, reason: reason);
    expect(actual.highlight, closeTo(expected.highlight, 1e-5), reason: reason);
    expect(actual.quality, expected.quality, reason: reason);
    expect(actual.lensFlare, expected.lensFlare, reason: reason);
    expect(actual.starburst, expected.starburst, reason: reason);
    expect(actual.chromaticAberration, closeTo(expected.chromaticAberration, 1e-7), reason: reason);
    expect(actual.ghostCount, expected.ghostCount, reason: reason);
    expect(actual.ghostSpacing, closeTo(expected.ghostSpacing, 1e-6), reason: reason);
    expect(actual.ghostThreshold, closeTo(expected.ghostThreshold, 1e-5), reason: reason);
    expect(actual.haloThickness, closeTo(expected.haloThickness, 1e-6), reason: reason);
    expect(actual.haloRadius, closeTo(expected.haloRadius, 1e-6), reason: reason);
    expect(actual.haloThreshold, closeTo(expected.haloThreshold, 1e-5), reason: reason);
  }

  test('BloomOptions set/get round-trips every field', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;
      final options = BloomOptions(
        enabled: true,
        strength: 0.3,
        threshold: false,
        highlight: 2.0,
        blendMode: BloomBlendMode.interpolate,
        levels: 7,
      );
      await view.setBloomOptions(options);
      final read = await view.getBloomOptions();
      expect(read.enabled, isTrue);
      expect(read.strength, closeTo(0.3, 1e-6));
      expect(read.threshold, isFalse);
      expect(read.blendMode, BloomBlendMode.interpolate);
      expect(read.levels, 7);
      // The engine clamps `highlight` to its documented [10, +inf] range.
      expect(read.highlight, 10.0);
      expectBloomOptions(read, options.copyWith(highlight: 10.0));

      // In range, it round-trips too.
      final inRange = options.copyWith(highlight: 12.0);
      await view.setBloomOptions(inRange);
      expectBloomOptions(await view.getBloomOptions(), inRange);

      // The viewer layer forwards to its view.
      expectBloomOptions(await result.viewer.getBloomOptions(), inRange);
      final viaViewer = options.copyWith(threshold: true, blendMode: BloomBlendMode.add);
      await result.viewer.setBloomOptions(viaViewer);
      expectBloomOptions(await view.getBloomOptions(), viaViewer.copyWith(highlight: 10.0));
    });
  });

  test('setBloom still behaves: strength applied, every other field reset', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;
      // A fresh view: the engine defaults, except strength 0.0, which Thermion's
      // view creation applies through setBloom(false, 0).
      final defaults = engineDefaults.copyWith(strength: 0.0);
      expectBloomOptions(await view.getBloomOptions(), defaults);
      expect(defaults.threshold, isTrue);

      // Change every field first, so the reset below is observable.
      await view.setBloomOptions(
        const BloomOptions(
          dirtStrength: 0.9,
          strength: 0.7,
          resolution: 256,
          levels: 3,
          blendMode: BloomBlendMode.interpolate,
          threshold: false,
          enabled: true,
          highlight: 12.0,
          quality: QualityLevel.HIGH,
          lensFlare: true,
          starburst: false,
          chromaticAberration: 0.1,
          ghostCount: 2,
          ghostSpacing: 0.3,
          ghostThreshold: 5.0,
          haloThickness: 0.2,
          haloRadius: 0.2,
          haloThreshold: 5.0,
        ),
      );
      expectBloomOptions(
        await view.getBloomOptions(),
        engineDefaults.copyWith(
          dirtStrength: 0.9,
          strength: 0.7,
          resolution: 256,
          levels: 3,
          blendMode: BloomBlendMode.interpolate,
          threshold: false,
          enabled: true,
          highlight: 12.0,
          quality: QualityLevel.HIGH,
          lensFlare: true,
          starburst: false,
          chromaticAberration: 0.1,
          ghostCount: 2,
          ghostSpacing: 0.3,
          ghostThreshold: 5.0,
          haloThickness: 0.2,
          haloRadius: 0.2,
          haloThreshold: 5.0,
        ),
      );

      // The old call: only enabled/strength stick; everything else is back at
      // the engine default - including thresholding on at 1.0.
      await view.setBloom(true, 0.5);
      final afterSetBloom = await view.getBloomOptions();
      expect(afterSetBloom.enabled, isTrue);
      expect(afterSetBloom.strength, closeTo(0.5, 1e-6));
      expect(afterSetBloom.threshold, isTrue);
      expectBloomOptions(afterSetBloom, engineDefaults.copyWith(enabled: true, strength: 0.5));

      // Disabling the same way leaves strength at zero, as before.
      await view.setBloom(false, 0.0);
      expectBloomOptions(await view.getBloomOptions(), engineDefaults.copyWith(strength: 0.0));
    });
  });

  test('a quad below 1.0 only blooms once threshold is off', () async {
    // A bright unlit quad (0.85 in linear light, below the engine's 1.0
    // threshold) on a black view, linear tone mapping so the captured values
    // are the post-processed linear values.
    await ViewerBuilder(testHelper, viewportDimensions: (width: 256, height: 256))
        .setRenderTargetEnabled(true)
        .setPostProcessing(true)
        .setBackgroundColor(ColorFloat32(4)..setRgba(0, 0, 0, 1))
        .setToneMapping(await ToneMapper.linear(FilamentApp.instance!))
        .addPlane(
          unlit: true,
          createUbershader: true,
          color: ColorFloat32(4)..setRgba(0.85, 0.85, 0.85, 1),
          scale: Vector3.all(0.2),
          // The plane geometry lies in XZ; stand it up to face the camera.
          rotation: Quaternion.axisAngle(Vector3(1, 0, 0), math.pi / 2),
        )
        .setCameraLookAt(Vector3(0, 0, 5))
        .execute((result) async {
          final view = result.viewer.view;
          final vp = await view.getViewport();
          final w = vp.width;
          final h = vp.height;

          Future<Float32List> frame(String name) async {
            final bytes = (await testHelper.capture(view, name)).values.single;
            return bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.lengthInBytes ~/ 4);
          }

          double lum(Float32List px, int x, int y) {
            final i = (y * w + x) * 4;
            return (px[i] + px[i + 1] + px[i + 2]) / 3;
          }

          double maxAbsDiff(Float32List a, Float32List b) {
            var max = 0.0;
            for (var i = 0; i < a.length; i++) {
              max = math.max(max, (a[i] - b[i]).abs());
            }
            return max;
          }

          await view.setBloom(false, 0.0);
          final off = await frame("bloom_options_off");

          // Locate the quad from the bloom-off frame.
          var x0 = w, x1 = -1, y0 = h, y1 = -1;
          for (var y = 0; y < h; y++) {
            for (var x = 0; x < w; x++) {
              if (lum(off, x, y) > 0.25) {
                x0 = math.min(x0, x);
                x1 = math.max(x1, x);
                y0 = math.min(y0, y);
                y1 = math.max(y1, y);
              }
            }
          }
          expect(x1, greaterThan(x0), reason: 'the quad must be visible');
          expect(y1, greaterThan(y0), reason: 'the quad must be visible');
          final quadValue = lum(off, (x0 + x1) ~/ 2, (y0 + y1) ~/ 2);
          // 0.85 in linear light, as the sRGB-encoded swapchain shows it
          // (0.85^(1/2.2) = 0.93): bright, but below the engine's threshold
          // level of 1.0 in the HDR buffer that the bloom reads.
          expect(quadValue, closeTo(math.pow(0.85, 1 / 2.2).toDouble(), 0.02));
          expect(quadValue, lessThan(1.0));

          // Background pixels just outside the quad, where a bloom shows.
          final ring = <(int, int)>[];
          for (var y = math.max(0, y0 - 8); y <= math.min(h - 1, y1 + 8); y++) {
            for (var x = math.max(0, x0 - 8); x <= math.min(w - 1, x1 + 8); x++) {
              if (x >= x0 && x <= x1 && y >= y0 && y <= y1) continue;
              ring.add((x, y));
            }
          }
          expect(ring.length, greaterThan(100));
          double ringMax(Float32List px) => ring.map((p) => lum(px, p.$1, p.$2)).reduce(math.max);
          double ringMean(Float32List px) => ring.map((p) => lum(px, p.$1, p.$2)).reduce((a, b) => a + b) / ring.length;
          int ringAbove(Float32List px, double v) => ring.where((p) => lum(px, p.$1, p.$2) > v).length;

          // The old call at strength 0.1: threshold on at 1.0, so nothing feeds
          // the bloom and the frame is identical to bloom off.
          await view.setBloom(true, 0.1);
          final legacy = await frame("bloom_options_setBloom_0.1");
          // The new API with the same settings (threshold defaults to true).
          await view.setBloomOptions(const BloomOptions(enabled: true, strength: 0.1));
          final thresholdOn = await frame("bloom_options_threshold_on_0.1");
          // Threshold off: the sub-1.0 quad finally blooms.
          await view.setBloomOptions(const BloomOptions(enabled: true, strength: 0.1, threshold: false));
          final thresholdOff = await frame("bloom_options_threshold_off_0.1");

          // ignore: avoid_print
          print(
            'quad=$quadValue ring=${ring.length} '
            'off: max=${ringMax(off)} mean=${ringMean(off)} | '
            'setBloom: max=${ringMax(legacy)} mean=${ringMean(legacy)} diff=${maxAbsDiff(legacy, off)} | '
            'thrOn: max=${ringMax(thresholdOn)} mean=${ringMean(thresholdOn)} diff=${maxAbsDiff(thresholdOn, off)} | '
            'thrOff: max=${ringMax(thresholdOff)} mean=${ringMean(thresholdOff)} '
            'above(0.001)=${ringAbove(thresholdOff, 0.001)} diff=${maxAbsDiff(thresholdOff, off)}',
          );

          expect(ringMax(off), 0.0, reason: 'background beside the quad is black');
          // Bit-identical on lavapipe; a float-sized tolerance keeps the claim
          // exact on any backend.
          expect(maxAbsDiff(legacy, off), lessThanOrEqualTo(1e-6), reason: 'setBloom at 0.1 is identical to off');
          expect(maxAbsDiff(thresholdOn, off), lessThanOrEqualTo(1e-6), reason: 'threshold on is identical to off');
          expect(ringMax(thresholdOff), greaterThan(0.01), reason: 'pixels beside the quad are lifted');
          expect(ringMean(thresholdOff), greaterThan(0.002));
          expect(ringAbove(thresholdOff, 0.001), greaterThan(ring.length ~/ 2));
        });
  });
}
