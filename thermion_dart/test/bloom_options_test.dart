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
/// feeds pixels at or above 1.0 on the HDR colour buffer after the camera's
/// exposure into the bloom, so a scene that stays below that level never
/// blooms, whatever the strength. [View.setBloomOptions] copies every field
/// instead.
void main() async {
  final testHelper = TestHelper("bloom_options");
  await testHelper.setup();

  /// [options] as a read-back from a view reports it: the engine keeps every
  /// float field in 32 bits, so each double comes back rounded to float32.
  BloomOptions stored(BloomOptions options) {
    double f32(double v) => Float32List.fromList([v])[0];
    return options.copyWith(
      dirtStrength: f32(options.dirtStrength),
      strength: f32(options.strength),
      highlight: f32(options.highlight),
      chromaticAberration: f32(options.chromaticAberration),
      ghostSpacing: f32(options.ghostSpacing),
      ghostThreshold: f32(options.ghostThreshold),
      haloThickness: f32(options.haloThickness),
      haloRadius: f32(options.haloRadius),
      haloThreshold: f32(options.haloThreshold),
    );
  }

  /// The engine's defaults, as documented on [BloomOptions].
  final engineDefaults = stored(const BloomOptions());

  test('BloomOptions ==, hashCode and toString cover every field', () {
    const defaults = BloomOptions();
    expect(defaults, const BloomOptions());
    expect(defaults.hashCode, const BloomOptions().hashCode);
    expect(defaults, isNot(const BloomOptions(enabled: true)));
    expect(defaults, isNot('BloomOptions()'));

    // Changing any one field changes equality, hashCode and toString.
    final variants = [
      defaults.copyWith(dirtStrength: 0.3),
      defaults.copyWith(strength: 0.3),
      defaults.copyWith(resolution: 256),
      defaults.copyWith(levels: 3),
      defaults.copyWith(blendMode: BloomBlendMode.interpolate),
      defaults.copyWith(threshold: false),
      defaults.copyWith(enabled: true),
      defaults.copyWith(highlight: 20.0),
      defaults.copyWith(quality: QualityLevel.HIGH),
      defaults.copyWith(lensFlare: true),
      defaults.copyWith(starburst: false),
      defaults.copyWith(chromaticAberration: 0.01),
      defaults.copyWith(ghostCount: 2),
      defaults.copyWith(ghostSpacing: 0.3),
      defaults.copyWith(ghostThreshold: 5.0),
      defaults.copyWith(haloThickness: 0.2),
      defaults.copyWith(haloRadius: 0.2),
      defaults.copyWith(haloThreshold: 5.0),
    ];
    expect(variants.length, 18);
    for (final variant in variants) {
      expect(variant, isNot(defaults), reason: variant.toString());
      expect(defaults, isNot(variant), reason: variant.toString());
      expect(variant, variant.copyWith(), reason: variant.toString());
      expect(variant.hashCode, variant.copyWith().hashCode, reason: variant.toString());
      expect(variant.toString(), isNot(defaults.toString()));
    }

    expect(
      defaults.toString(),
      'BloomOptions(enabled: false, strength: 0.1, threshold: true, dirt: null, '
      'dirtStrength: 0.2, resolution: 384, levels: 6, blendMode: BloomBlendMode.add, highlight: 1000.0, '
      'quality: QualityLevel.LOW, lensFlare: false, starburst: true, chromaticAberration: 0.005, '
      'ghostCount: 4, ghostSpacing: 0.6, ghostThreshold: 10.0, haloThickness: 0.1, haloRadius: 0.4, '
      'haloThreshold: 10.0)',
    );
  });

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
      expect(read, stored(options).copyWith(highlight: 10.0));

      // In range, it round-trips too.
      final inRange = stored(options).copyWith(highlight: 12.0);
      await view.setBloomOptions(inRange);
      expect(await view.getBloomOptions(), inRange);

      // The viewer layer forwards to its view.
      expect(await result.viewer.getBloomOptions(), inRange);
      final viaViewer = options.copyWith(threshold: true, blendMode: BloomBlendMode.add);
      await result.viewer.setBloomOptions(viaViewer);
      expect(await view.getBloomOptions(), stored(viaViewer).copyWith(highlight: 10.0));
    });
  });

  test('setBloom still behaves: strength applied, every other field reset', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;
      // A fresh view: the engine defaults, except strength 0.0, which Thermion's
      // view creation applies through setBloomOptions(enabled: false, strength: 0).
      final defaults = engineDefaults.copyWith(strength: 0.0);
      expect(await view.getBloomOptions(), defaults);
      expect(defaults.threshold, isTrue);

      // Change every field first, so the reset below is observable.
      final changed = stored(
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
      await view.setBloomOptions(changed);
      expect(await view.getBloomOptions(), changed);

      // The old call: only enabled/strength stick; everything else is back at
      // the engine default - including thresholding on at 1.0.
      // ignore: deprecated_member_use_from_same_package
      await view.setBloom(true, 0.5);
      final afterSetBloom = await view.getBloomOptions();
      expect(afterSetBloom.enabled, isTrue);
      expect(afterSetBloom.strength, closeTo(0.5, 1e-6));
      expect(afterSetBloom.threshold, isTrue);
      expect(afterSetBloom, engineDefaults.copyWith(enabled: true, strength: 0.5));

      // Disabling the same way leaves strength at zero, as before.
      // ignore: deprecated_member_use_from_same_package
      await view.setBloom(false, 0.0);
      expect(await view.getBloomOptions(), engineDefaults.copyWith(strength: 0.0));
    });
  });

  test('the dirt texture read back is borrowed, not owned', () async {
    await ViewerBuilder(testHelper).execute((result) async {
      final view = result.viewer.view;
      final dirt = await FilamentApp.instance!.createTexture(4, 4, textureFormat: TextureFormat.RGBA8);
      await dirt.setImage(
        0,
        Uint8List(4 * 4 * 4)..fillRange(0, 4 * 4 * 4, 255),
        4,
        4,
        PixelDataFormat.RGBA,
        PixelDataType.UBYTE,
      );

      final withDirt = stored(BloomOptions(enabled: true, strength: 0.25, dirt: dirt, dirtStrength: 0.5));
      await view.setBloomOptions(withDirt);
      final read = await view.getBloomOptions();
      // A new wrapper around the same native texture, not the app's instance.
      expect(read.dirt, isNot(same(dirt)));
      expect(read.dirt!.getNativeHandle(), dirt.getNativeHandle());
      expect(read, withDirt);

      // Destroying the read-back is a no-op: the texture the app created is
      // still alive, and the view still refers to it.
      await read.dirt!.destroy();
      expect(await dirt.getWidth(), 4);
      expect(await dirt.getHeight(), 4);
      expect(await dirt.getFormat(), TextureFormat.RGBA8);
      expect((await view.getBloomOptions()).dirt!.getNativeHandle(), dirt.getNativeHandle());

      // A get -> copyWith -> set round trip keeps the same native texture.
      final tweak = read.copyWith(strength: 0.75);
      await view.setBloomOptions(tweak);
      final again = await view.getBloomOptions();
      expect(again.dirt!.getNativeHandle(), dirt.getNativeHandle());
      expect(again, tweak);

      // Only a new BloomOptions clears it.
      await view.setBloomOptions(BloomOptions(enabled: true, strength: 0.75));
      expect((await view.getBloomOptions()).dirt, isNull);

      await dirt.destroy();
    });
  });

  test('a quad below 1.0 only blooms once threshold is off', () async {
    // A bright unlit quad (0.85 in linear light at the default exposure, below
    // the engine's 1.0 threshold level) on a black view, linear tone mapping so
    // the captured values are the post-processed linear values.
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

          // ignore: deprecated_member_use_from_same_package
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
          // level of 1.0 in the HDR buffer (at the default exposure) that the
          // bloom reads.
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
          // ignore: deprecated_member_use_from_same_package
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
