# Bloom options: exposing Filament's threshold

`View.setBloom(enabled, strength)` builds a default
`filament::View::BloomOptions` and sets only `enabled` and `strength`; every
other field is reset on each call. The field that matters is `threshold`
(default `true`): with thresholding on, the engine only feeds pixels at or above
1.0 on the HDR colour buffer after the camera's exposure into the bloom (the
level is fixed), so a scene that stays below it never blooms, at any strength.

`View.setBloomOptions(BloomOptions)` and `View.getBloomOptions()` (C:
`View_setBloomOptions` / `View_getBloomOptions`, plus `*JobThread` wrappers)
copy every field instead. `setBloom` is unchanged.

## Tests (`thermion_dart/test/bloom_options_test.dart`, Vulkan on lavapipe)

- Round trip of `enabled true, strength 0.3, threshold false, highlight 2.0,
  blendMode INTERPOLATE, levels 7`: every field reads back. The engine clamps
  `highlight` to its documented `[10, +inf]` range, so 2.0 reads 10.0.
- `setBloom(true, 0.5)` after a full `setBloomOptions`: `strength` 0.5 and every
  other field back at the engine default, `threshold` true.
- Render: an unlit 0.85 quad on a black view (256², linear tone mapping). Of the
  4 096 pixels beside the quad: bloom off, max 0.0; `setBloom(true, 0.1)`, the
  whole frame identical to off (max abs diff 0.0); `setBloomOptions` with
  `strength 0.1, threshold true`, identical (0.0); `threshold false`, max 0.203,
  mean 0.123, all 4 096 lifted.

## Consumer proof (vivarium `feat/vivarium` at cd6ebc7, path override to this branch)

`dart run bin/vivarium.dart --quiet --size 1440x900 --time 9 --capture out/hero.png
--no-mirror --raw --samples 0 --ibl-on` under `xvfb-run -a` with
`VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json`, once without `--bloom`
(off) and once each with `--bloom 0.03` and `--bloom 0.06`. In the scratch copy
only, right after the app's `setBloom(bloom > 0, bloom)`:
`setBloomOptions(BloomOptions(enabled: bloom > 0, strength: bloom, threshold: false))`.

`python3 tool/parity.py scene - 56,22,70,64 off=out/hero.png s03=out/hero_003.png s06=out/hero_006.png`:

| frame | p10 / p50 / p90 | <100 | 100–150 | 150–200 | ≥200 | mean rgb | G−B | texture | longest run at 255 |
|---|---|---|---|---|---|---|---|---|---|
| off | 26 / 59 / 178 | 69 % | 14 % | 14 % | 3 % | (87, 91, 70) | 21 | 15.4 | 0 |
| s03 | 36 / 75 / 186 | 62 % | 17 % | 16 % | 5 % | (100, 103, 83) | 20 | 14.0 | 0 |
| s06 | 42 / 85 / 193 | 57 % | 19 % | 17 % | 7 % | (108, 111, 91) | 19 | 13.0 | 0 |

In the fall column (75 978 pixels) the share at or above 200 rises from 3.5 %
(2 649 px) to 5.1 % (3 870) at 0.03 and 6.9 % (5 209) at 0.06. Of the 2 507
pixels that sit at 190–199 with bloom off, 2 249 move up at 0.03 (485 to ≥200;
mean 194.9 → 197.1) and 2 481 at 0.06 (997 to ≥200; mean → 199.0); none move
down. The vivarium's own record at the old binding was the opposite: `--bloom`
frames byte-identical to off, because no pixel reaches the fixed threshold.

The web engine is prebuilt: its wasm must be rebuilt by CI before the JS interop
binding for the new functions is live.
