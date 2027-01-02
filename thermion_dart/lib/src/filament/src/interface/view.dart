import 'package:thermion_dart/src/filament/src/interface/native_handle.dart';
import 'package:thermion_dart/thermion_dart.dart';

class FogOptions {
  final double distance;
  final double cutOffDistance;
  final double maximumOpacity;
  final double height;
  final double heightFalloff;
  late final Vector3 linearColor;
  final double density;
  final double inScatteringStart;
  final double inScatteringSize;
  final bool fogColorFromIbl;
  final Texture? skyColor;
  final bool enabled;

  FogOptions({
    this.enabled = false,
    this.distance = 0.0,
    this.cutOffDistance = double.infinity,
    this.maximumOpacity = 1.0,
    this.height = 0,
    this.heightFalloff = 1,
    Vector3? linearColor = null,
    this.density = 0.1,
    this.inScatteringStart = 0,
    this.inScatteringSize = -1,
    this.fogColorFromIbl = false,
    this.skyColor = null,
  }) {
    this.linearColor = linearColor ?? Vector3(1, 1, 1);
  }
}

/// Tuning for multi-sample anti-aliasing (MSAA).
///
/// MSAA itself is enabled via [View.setAntiAliasing]; these values are
/// preserved when MSAA is toggled.
class MultiSampleAntiAliasingOptions {
  /// Number of samples. 0 is treated as 1; 1 disables MSAA. The effective
  /// count may be lower, depending on GPU capabilities.
  final int sampleCount;

  /// Custom resolve improves quality for HDR scenes, but may impact performance.
  final bool customResolve;

  const MultiSampleAntiAliasingOptions({this.sampleCount = 2, this.customResolve = false});
}

/// Controls per-object motion vectors for temporal anti-aliasing.
///
/// Filament generates vectors for rigid objects when post-processing is enabled,
/// stereo is off, and the device supports RG16F render targets at feature level 1
/// or higher.
class MotionVectorsOptions {
  final bool enabled;

  const MotionVectorsOptions({this.enabled = false});
}

/// Tuning for temporal anti-aliasing (TAA).
///
/// TAA itself is enabled via [View.setAntiAliasing]; these values are
/// preserved when TAA is toggled.
class TemporalAntiAliasingOptions {
  /// Current-frame EMA blend weight (alpha), between 0 and 1.
  ///
  /// The resolved colour blends history and the current frame with weight
  /// `feedback` on the current frame (`mix(history, current, feedback)`), so
  /// `feedback: 0.0` with [TaaBoxClipping.NONE] freezes Frame 1 rather than
  /// averaging N frames, while `feedback: 1.0` disables temporal smoothing.
  ///
  /// Higher values settle faster after camera motion, at the cost of less
  /// smoothing.
  final double feedback;

  /// Post-TAA sharpening, between 0 (none) and 1.
  final double sharpness;

  const TemporalAntiAliasingOptions({
    this.feedback = 0.12,
    this.sharpness = 0.0,
    this.lodBias = -1.0,
    this.varianceGamma = 0.7,
    this.preventFlickering = false,
    this.boxType = TaaBoxType.AABB,
    this.boxClipping = TaaBoxClipping.ACCURATE,
    this.jitterPattern = TaaJitterPattern.HALTON_23_X16,
    this.upscaling = 1.0,
    this.depthDisocclusion = false,
    this.enabled = false,
  });

  /// Texturing LOD bias (typically -1 or -2).
  final double lodBias;

  /// History rejection variance gamma, range [0.6, 1.25].
  ///
  /// Higher values increase ghosting; lower values increase jittering.
  final double varianceGamma;

  /// Adjust the feedback dynamically to reduce flickering.
  final bool preventFlickering;

  /// Colour gamut box used for history rejection.
  final TaaBoxType boxType;

  /// Clipping algorithm used for history rejection.
  final TaaBoxClipping boxClipping;

  /// Sub-pixel jitter pattern.
  final TaaJitterPattern jitterPattern;

  /// Temporal upscaling factor. At 1.0 TAA runs at native resolution.
  /// Values above 1.0 replace dynamic resolution while TAA is active.
  /// Pair with [TaaJitterPattern.HALTON_23_SCALED] to adapt the sample count.
  final double upscaling;

  /// Compare previous-frame depth to reject stale colour on newly exposed surfaces.
  final bool depthDisocclusion;

  /// Whether temporal anti-aliasing is enabled on the view (readback only).
  ///
  /// Populated by [View.getTemporalAntiAliasingOptions] and ignored by
  /// [View.setTemporalAntiAliasingOptions]. Toggle TAA via
  /// [View.setAntiAliasing].
  final bool enabled;
}

/// Mirrors `filament::TemporalAntiAliasingOptions::BoxType` (order matters).
enum TaaBoxType {
  /// Use an AABB neighbourhood.
  AABB,

  /// Use both AABB and variance.
  AABB_VARIANCE,
}

/// Mirrors `filament::TemporalAntiAliasingOptions::BoxClipping` (order matters).
enum TaaBoxClipping {
  /// Accurate box clipping.
  ACCURATE,

  /// Clamping.
  CLAMP,

  /// No rejections (debugging only).
  NONE,
}

/// Mirrors `filament::TemporalAntiAliasingOptions::JitterPattern` (order matters).
enum TaaJitterPattern {
  RGSS_X4,
  UNIFORM_HELIX_X4,
  HALTON_23_X8,
  HALTON_23_X16,
  HALTON_23_X32,

  /// Scales the Halton cycle with the square of the temporal upscaling
  /// factor, from 8 samples at native resolution up to 128.
  HALTON_23_SCALED,
}

class SsctOptions {
  final double lightConeRad;
  final double shadowDistance;
  final double contactDistanceMax;
  final double intensity;
  final List<double> lightDirection;
  final double depthBias;
  final double depthSlopeBias;
  final int sampleCount;
  final int rayCount;
  final bool enabled;

  const SsctOptions({
    this.lightConeRad = 1.0,
    this.shadowDistance = 0.3,
    this.contactDistanceMax = 1.0,
    this.intensity = 0.8,
    this.lightDirection = const [0, -1, 0],
    this.depthBias = 0.01,
    this.depthSlopeBias = 0.01,
    this.sampleCount = 4,
    this.rayCount = 1,
    this.enabled = false,
  });
}

/// Ground Truth-based Ambient Occlusion (GTAO) options.
class GtaoOptions {
  final int sampleSliceCount;
  final int sampleStepsPerSlice;
  final double thicknessHeuristic;
  final bool useVisibilityBitmasks;
  final double constThickness;
  final bool linearThickness;

  const GtaoOptions({
    this.sampleSliceCount = 4,
    this.sampleStepsPerSlice = 3,
    this.thicknessHeuristic = 0.004,
    this.useVisibilityBitmasks = false,
    this.constThickness = 0.5,
    this.linearThickness = false,
  });
}

enum AmbientOcclusionType { SAO, GTAO }

class AmbientOcclusionOptions {
  final AmbientOcclusionType aoType;
  final double radius;
  final double power;
  final double bias;
  final double resolution;
  final double intensity;
  final double bilateralThreshold;
  final QualityLevel quality;
  final QualityLevel lowPassFilter;
  final QualityLevel upsampling;
  final bool enabled;
  final bool bentNormals;
  final double minHorizonAngleRad;
  final SsctOptions ssct;
  final GtaoOptions gtao;

  const AmbientOcclusionOptions({
    this.aoType = AmbientOcclusionType.SAO,
    this.radius = 0.3,
    this.power = 1.0,
    this.bias = 0.0005,
    this.resolution = 0.5,
    this.intensity = 1.0,
    this.bilateralThreshold = 0.05,
    this.quality = QualityLevel.LOW,
    this.lowPassFilter = QualityLevel.MEDIUM,
    this.upsampling = QualityLevel.LOW,
    this.enabled = false,
    this.bentNormals = false,
    this.minHorizonAngleRad = 0.0,
    this.ssct = const SsctOptions(),
    this.gtao = const GtaoOptions(),
  });
}

/// Dynamic resolution scaling and spatial upscaling options
/// (`filament::View::DynamicResolutionOptions`).
///
/// Quality levels map to Filament's built-in upscalers:
/// - [QualityLevel.LOW]: bilinear blit
/// - [QualityLevel.MEDIUM]: Qualcomm Snapdragon Game Super Resolution (SGSR) 1.0
/// - [QualityLevel.HIGH]: AMD FidelityFX FSR 1.0 (mobile)
/// - [QualityLevel.ULTRA]: AMD FidelityFX FSR 1.0
class DynamicResolutionOptions {
  final double minScaleX;
  final double minScaleY;
  final double maxScaleX;
  final double maxScaleY;
  final double sharpness;
  final bool enabled;
  final bool homogeneousScaling;
  final QualityLevel quality;

  const DynamicResolutionOptions({
    this.minScaleX = 0.5,
    this.minScaleY = 0.5,
    this.maxScaleX = 1.0,
    this.maxScaleY = 1.0,
    this.sharpness = 0.9,
    this.enabled = false,
    this.homogeneousScaling = false,
    this.quality = QualityLevel.LOW,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DynamicResolutionOptions &&
          minScaleX == other.minScaleX &&
          minScaleY == other.minScaleY &&
          maxScaleX == other.maxScaleX &&
          maxScaleY == other.maxScaleY &&
          sharpness == other.sharpness &&
          enabled == other.enabled &&
          homogeneousScaling == other.homogeneousScaling &&
          quality == other.quality;

  @override
  int get hashCode =>
      Object.hash(minScaleX, minScaleY, maxScaleX, maxScaleY, sharpness, enabled, homogeneousScaling, quality);

  @override
  String toString() =>
      'DynamicResolutionOptions(minScale: ($minScaleX, $minScaleY), maxScale: ($maxScaleX, $maxScaleY), '
      'sharpness: $sharpness, enabled: $enabled, homogeneousScaling: $homogeneousScaling, quality: $quality)';
}

enum BlendMode { opaque, transparent }

/// How the bloom effect is applied. Mirrors `TBloomBlendMode`, which mirrors
/// `filament::View::BloomOptions::BlendMode` (order matters).
enum BloomBlendMode {
  /// Bloom is modulated by the strength parameter and added to the scene.
  add,

  /// Bloom is interpolated with the scene using the strength parameter.
  interpolate,
}

/// Every bloom option Filament exposes (`filament::View::BloomOptions`).
///
/// Defaults are the engine's defaults. Pass an instance to
/// [View.setBloomOptions] and read the view's current settings back with
/// [View.getBloomOptions]; start from a read-back and [copyWith] the fields
/// you want to change.
///
/// [threshold] is `true` by default, which makes the engine threshold the
/// bloom source at a level fixed at 1.0 on the HDR colour buffer after the
/// camera's exposure. The level is reached through scene brightness, exposure
/// or emissive materials alike, and a scene that stays below it never blooms,
/// at any [strength]. Set it to `false` (typically with a small [strength])
/// to bloom from sub-1.0 content.
/// [View.setBloom] resets this field to the default on every call; only
/// [View.setBloomOptions] honours it.
///
/// Bloom is a post-processing effect: [View.setPostProcessing] must be on.
class BloomOptions {
  /// User-provided dirt texture, or null for none.
  ///
  /// The view does not take ownership: keep the texture alive for as long as
  /// the view refers to it. [View.getBloomOptions] returns it as a borrowed
  /// wrapper (on FFI, `FFITexture.borrowed`) for inspection and for a
  /// get -> [copyWith] -> set round trip; destroying that wrapper is a no-op.
  final Texture? dirt;

  /// Strength of the dirt texture.
  final double dirtStrength;

  /// Bloom strength, between 0.0 and 1.0.
  final double strength;

  /// Resolution of the vertical axis (2^levels to 2048).
  final int resolution;

  /// Number of blur levels (1 to 11).
  final int levels;

  /// How the bloom effect is applied.
  final BloomBlendMode blendMode;

  /// Whether to threshold the source (at a level fixed at 1.0 on the HDR
  /// colour buffer after the camera's exposure).
  final bool threshold;

  /// Enables or disables bloom.
  final bool enabled;

  /// Limit highlights to this value before bloom [10, +inf].
  final double highlight;

  /// Bloom quality level.
  final QualityLevel quality;

  /// Enables the screen-space lens flare.
  final bool lensFlare;

  /// Enables the starburst effect on the lens flare.
  final bool starburst;

  /// Amount of chromatic aberration.
  final double chromaticAberration;

  /// Number of flare "ghosts".
  final int ghostCount;

  /// Spacing of the ghost in screen units [0, 1[.
  final double ghostSpacing;

  /// HDR threshold for the ghosts.
  final double ghostThreshold;

  /// Thickness of halo in vertical screen units, 0 to disable.
  final double haloThickness;

  /// Radius of halo in vertical screen units [0, 0.5].
  final double haloRadius;

  /// HDR threshold for the halo.
  final double haloThreshold;

  const BloomOptions({
    this.dirt,
    this.dirtStrength = 0.2,
    this.strength = 0.10,
    this.resolution = 384,
    this.levels = 6,
    this.blendMode = BloomBlendMode.add,
    this.threshold = true,
    this.enabled = false,
    this.highlight = 1000.0,
    this.quality = QualityLevel.LOW,
    this.lensFlare = false,
    this.starburst = true,
    this.chromaticAberration = 0.005,
    this.ghostCount = 4,
    this.ghostSpacing = 0.6,
    this.ghostThreshold = 10.0,
    this.haloThickness = 0.1,
    this.haloRadius = 0.4,
    this.haloThreshold = 10.0,
  });

  /// Returns a copy with the given fields replaced.
  ///
  /// [dirt] cannot be cleared to null through this method (null means "keep");
  /// construct a new [BloomOptions] for that.
  BloomOptions copyWith({
    Texture? dirt,
    double? dirtStrength,
    double? strength,
    int? resolution,
    int? levels,
    BloomBlendMode? blendMode,
    bool? threshold,
    bool? enabled,
    double? highlight,
    QualityLevel? quality,
    bool? lensFlare,
    bool? starburst,
    double? chromaticAberration,
    int? ghostCount,
    double? ghostSpacing,
    double? ghostThreshold,
    double? haloThickness,
    double? haloRadius,
    double? haloThreshold,
  }) {
    return BloomOptions(
      dirt: dirt ?? this.dirt,
      dirtStrength: dirtStrength ?? this.dirtStrength,
      strength: strength ?? this.strength,
      resolution: resolution ?? this.resolution,
      levels: levels ?? this.levels,
      blendMode: blendMode ?? this.blendMode,
      threshold: threshold ?? this.threshold,
      enabled: enabled ?? this.enabled,
      highlight: highlight ?? this.highlight,
      quality: quality ?? this.quality,
      lensFlare: lensFlare ?? this.lensFlare,
      starburst: starburst ?? this.starburst,
      chromaticAberration: chromaticAberration ?? this.chromaticAberration,
      ghostCount: ghostCount ?? this.ghostCount,
      ghostSpacing: ghostSpacing ?? this.ghostSpacing,
      ghostThreshold: ghostThreshold ?? this.ghostThreshold,
      haloThickness: haloThickness ?? this.haloThickness,
      haloRadius: haloRadius ?? this.haloRadius,
      haloThreshold: haloThreshold ?? this.haloThreshold,
    );
  }

  /// Equal when every field is equal. [dirt] is compared with `==`, which for
  /// a [Texture] is its native handle ([NativeHandle]), so the borrowed
  /// wrapper of a read-back equals the texture that was set.
  ///
  /// The comparison is exact: the engine keeps the float fields as 32-bit
  /// floats, so a value read back from a view may differ in its last digits
  /// from the double that was set.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BloomOptions &&
          other.dirt == dirt &&
          other.dirtStrength == dirtStrength &&
          other.strength == strength &&
          other.resolution == resolution &&
          other.levels == levels &&
          other.blendMode == blendMode &&
          other.threshold == threshold &&
          other.enabled == enabled &&
          other.highlight == highlight &&
          other.quality == quality &&
          other.lensFlare == lensFlare &&
          other.starburst == starburst &&
          other.chromaticAberration == chromaticAberration &&
          other.ghostCount == ghostCount &&
          other.ghostSpacing == ghostSpacing &&
          other.ghostThreshold == ghostThreshold &&
          other.haloThickness == haloThickness &&
          other.haloRadius == haloRadius &&
          other.haloThreshold == haloThreshold;

  @override
  int get hashCode => Object.hash(
    dirt,
    dirtStrength,
    strength,
    resolution,
    levels,
    blendMode,
    threshold,
    enabled,
    highlight,
    quality,
    lensFlare,
    starburst,
    chromaticAberration,
    ghostCount,
    ghostSpacing,
    ghostThreshold,
    haloThickness,
    haloRadius,
    haloThreshold,
  );

  @override
  String toString() {
    return 'BloomOptions(enabled: $enabled, strength: $strength, threshold: $threshold, '
        'dirt: ${dirt?.getNativeHandle()}, dirtStrength: $dirtStrength, resolution: $resolution, levels: $levels, '
        'blendMode: $blendMode, highlight: $highlight, quality: $quality, lensFlare: $lensFlare, '
        'starburst: $starburst, chromaticAberration: $chromaticAberration, ghostCount: $ghostCount, '
        'ghostSpacing: $ghostSpacing, ghostThreshold: $ghostThreshold, haloThickness: $haloThickness, '
        'haloRadius: $haloRadius, haloThreshold: $haloThreshold)';
  }
}

///
/// The viewport currently attached to a [View].
///
/// The dimensions here are guaranteed to be in physical pixels.
///
class Viewport {
  final int left;
  final int bottom;
  final int width;
  final int height;

  Viewport(this.left, this.bottom, this.width, this.height);
}

enum QualityLevel { LOW, MEDIUM, HIGH, ULTRA }

enum LutFormat { INTEGER, FLOAT }

/// Immutable color grading configuration.
///
/// Created via `View.createColorGradingBuilder().build()` and applied to one
/// or more views with `View.setColorGrading()`.
///
/// Like Filament, ownership is entirely the CALLER's responsibility:
/// `View.setColorGrading` performs no ownership transfer and no reference
/// counting - the view merely holds a non-owning reference. A single
/// ColorGrading may be attached to multiple views simultaneously, but you
/// must dissociate it from every view (via `setColorGrading` with a
/// replacement or null) BEFORE calling [dispose]. Disposing a grading that
/// is still attached to a view leaves that view with a dangling pointer
/// (undefined behaviour on the next render).
abstract class ColorGrading extends NativeHandle<dynamic> {
  /// Destroys the underlying native ColorGrading. Idempotent.
  ///
  /// The caller is responsible for the grading's lifetime: dissociate it
  /// from every view first (see [ColorGrading]) - destroying a grading that
  /// is still attached to a view is undefined behaviour.
  Future dispose();
}

///
/// Builder for creating ColorGrading objects with the full Filament color pipeline.
///
/// Usage:
/// ```dart
/// final builder = await view.createColorGradingBuilder();
/// final toneMapper = await ToneMapper.aces(FilamentApp.instance!);
/// final colorGrading = await builder
///   .toneMapper(toneMapper)
///   .exposure(1.0)
///   .contrast(1.1)
///   .saturation(1.05)
///   .build();
/// await builder.dispose();
/// // safe once the builder is disposed (no further builds will read it):
/// await toneMapper.dispose();
/// await view.setColorGrading(colorGrading);
/// // ...later, once no view uses it:
/// await view.setColorGrading(null);
/// await colorGrading.dispose();
/// ```
///
/// All methods return this builder for method chaining.
///
/// Like Filament's ColorGrading::Builder, this builder is REUSABLE: [build]
/// may be called any number of times (settings may also be changed between
/// builds), and each call creates an independent ColorGrading. Free the
/// builder itself with [dispose] when you are done building.
///
abstract class ColorGradingBuilder {
  // ============================================================================
  // Quality and format
  // ============================================================================

  /// Sets the quality level of the color grading LUT.
  ///
  /// - LOW: 16x16x16 10-bit LUT
  /// - MEDIUM: 32x32x32 10-bit LUT (default)
  /// - HIGH: 32x32x32 16-bit LUT
  /// - ULTRA: 64x64x64 16-bit LUT
  ColorGradingBuilder quality(QualityLevel level);

  /// Sets the internal storage format of the color grading LUT.
  ///
  /// Overrides the format implied by [quality]. INTEGER is 10-bit, FLOAT is 16-bit.
  ColorGradingBuilder format(LutFormat format);

  /// Sets the dimensions of the color grading LUT cube (e.g. 16, 32, 64).
  ///
  /// Overrides the dimensions implied by [quality]. Clamped to [8, 64] internally.
  ColorGradingBuilder dimensions(int dim);

  /// Sets the tone mapping operator.
  ///
  /// Default is ACESLegacy. The builder stores a reference to [mapper] and
  /// copies its state each time [build] executes on the render thread, so the
  /// mapper must NOT be disposed while this builder is still usable - dispose
  /// it only after [dispose]ding the builder (or after your final build if
  /// you are certain no more builds will run). Each built ColorGrading holds
  /// a copy, never a reference, so an applied grading is never affected by
  /// disposing the mapper.
  ColorGradingBuilder toneMapper(ToneMapper mapper);

  // ============================================================================
  // Basic adjustments
  // ============================================================================

  /// Adjusts the exposure in stops (EV).
  ///
  /// Each stop brightens (positive) or darkens (negative) by a factor of 2.
  /// Applied after all post-processing. Default: 0.0
  ColorGradingBuilder exposure(double exposure);

  /// Controls night adaptation (0.0 = none, 1.0 = full).
  ///
  /// Simulates human vision in low-light: darker tones appear brighter,
  /// contrast reduces, and colors shift blue. Default: 0.0
  ColorGradingBuilder nightAdaptation(double adaptation);

  /// Adjusts white balance.
  ///
  /// - [temperature]: -1.0 (cool/blue, 50000K) to +1.0 (warm/yellow, 2000K)
  /// - [tint]: -1.0 (green) to +1.0 (magenta)
  ///
  /// Default: temperature=0.0, tint=0.0
  ColorGradingBuilder whiteBalance(double temperature, double tint);

  // ============================================================================
  // Color adjustments
  // ============================================================================

  /// Adjusts contrast (0.0 to 2.0, default 1.0).
  ///
  /// Lower values narrow the tonal range, higher values widen it.
  /// Applied in log space.
  ColorGradingBuilder contrast(double contrast);

  /// Adjusts vibrance (0.0 to 2.0, default 1.0).
  ///
  /// Saturation adjustment that affects low-saturation colors more than
  /// high-saturation colors. Applied in linear space.
  ColorGradingBuilder vibrance(double vibrance);

  /// Adjusts saturation (0.0 to 2.0, default 1.0).
  ///
  /// Lower values desaturate, higher values increase color intensity.
  /// Applied in linear space.
  ColorGradingBuilder saturation(double saturation);

  // ============================================================================
  // Advanced controls
  // ============================================================================

  /// Modifies each output color channel using a mix of source channels.
  ///
  /// Default: outRed=(1,0,0), outGreen=(0,1,0), outBlue=(0,0,1)
  /// Each component can be -2.0 to +2.0.
  ///
  /// Example (sepia tone):
  /// ```dart
  /// .channelMixer(
  ///   Vector3(0.393, 0.769, 0.189),  // outRed
  ///   Vector3(0.349, 0.686, 0.168),  // outGreen
  ///   Vector3(0.272, 0.534, 0.131),  // outBlue
  /// )
  /// ```
  ColorGradingBuilder channelMixer(Vector3 outRed, Vector3 outGreen, Vector3 outBlue);

  /// Adjusts colors in shadows, mid-tones, and highlights separately.
  ///
  /// Each zone is a Vector4 with RGB color and weight (.w).
  /// [ranges] defines zone transitions (x,y = shadows->midtones, z,w = midtones->highlights)
  ///
  /// Default: all (1,1,1,0), ranges (0, 0.333, 0.550, 1)
  /// Applied in linear space.
  ColorGradingBuilder shadowsMidtonesHighlights(Vector4 shadows, Vector4 midtones, Vector4 highlights, Vector4 ranges);

  /// Applies ASC CDL slope/offset/power adjustment.
  ///
  /// Similar to lift/gamma/gain controls.
  /// - [slope]: Multiplier (must be > 0, default 1.0)
  /// - [offset]: Added value (can be negative, default 0.0)
  /// - [power]: Exponent (must be > 0, default 1.0)
  ///
  /// Applied in log space.
  ColorGradingBuilder slopeOffsetPower(Vector3 slope, Vector3 offset, Vector3 power);

  /// Applies per-channel curves.
  ///
  /// - [shadowGamma]: Power for shadows (must be > 0, default 1.0)
  /// - [midPoint]: Where shadows end and highlights begin (must be > 0, default 1.0)
  /// - [highlightScale]: Scale for highlights (any value, default 1.0)
  ///
  /// Applied in linear space.
  ColorGradingBuilder curves(Vector3 shadowGamma, Vector3 midPoint, Vector3 highlightScale);

  // ============================================================================
  // Flags
  // ============================================================================

  /// Enables luminance scaling (EVILS/LICH) for more natural high-chroma rendering.
  ///
  /// When enabled, tone mapping is performed on luminance instead of per-channel.
  /// Helps avoid hue skews in out-of-gamut colors. Default: false
  ColorGradingBuilder luminanceScaling(bool enabled);

  /// Enables gamut mapping to prevent hue skews from out-of-gamut colors.
  ///
  /// Preserves perceived chroma and lightness when bringing colors back in gamut.
  /// Default: false
  ColorGradingBuilder gamutMapping(bool enabled);

  // ============================================================================
  // Build
  // ============================================================================

  /// Builds the ColorGrading object.
  ///
  /// Like Filament's ColorGrading::Builder, this does NOT consume the
  /// builder: it may be called any number of times, and each call creates an
  /// independent ColorGrading owned by the caller (see [ColorGrading] for
  /// the caller-managed lifetime). Each build reads the builder's current
  /// settings and the current state of its tone mapper.
  ///
  /// Throws if the build fails on the render thread or the builder has been
  /// disposed.
  Future<ColorGrading> build();

  /// Destroys the native builder.
  ///
  /// Required once you are done building - a builder that is never disposed
  /// leaks its native resources. Idempotent; using a disposed builder
  /// (building or setting values) throws. Dispose the builder before
  /// disposing any tone mapper it references (each build reads the mapper).
  Future dispose();
}

abstract class View<T> extends NativeHandle<T> {
  static int STENCIL_HIGHLIGHT_REFERENCE_VALUE = 1;

  /// Gets the scene currently associated with this View.
  Future<Scene> getScene();

  /// Sets the scene currently associated with this View, or detaches the
  /// current scene when [scene] is null.
  Future setScene(Scene? scene);

  // Sets the (debug) name for this View.
  Future setName(String name);

  // Gets the (debug) name for this View.
  Future<String?> getName();

  Future<Viewport> getViewport();
  Future setViewport(int width, int height);

  /// Sets the rectangle in which this view renders, in pixels.
  ///
  /// The origin is the bottom-left corner of the canvas. Call
  /// [setViewport] with the full canvas size to return to the full canvas.
  Future setViewportRect(int left, int bottom, int width, int height);
  Future<RenderTarget?> getRenderTarget();

  /// Binds a render target directly to this Filament view.
  ///
  /// Presentation systems that can insert additional render passes should use
  /// [setPresentationRenderTarget] for the platform-owned output target.
  Future setRenderTarget(covariant RenderTarget? renderTarget);

  /// Sets the platform-owned target that should receive this view's final
  /// presented image.
  ///
  /// Most views render directly into that target. Composite render pipelines
  /// can override this method and route intermediate passes without changing
  /// the low-level semantics of [setRenderTarget].
  Future setPresentationRenderTarget(covariant RenderTarget? renderTarget) => setRenderTarget(renderTarget);

  Future setCamera(Camera? camera);

  /// Returns the attached camera, or null if the view has no camera.
  Future<Camera?> getCamera();

  Future setPostProcessing(bool enabled);
  Future setAntiAliasing(bool msaa, bool fxaa, bool taa);
  Future setMultiSampleAntiAliasingOptions(MultiSampleAntiAliasingOptions options);
  MultiSampleAntiAliasingOptions getMultiSampleAntiAliasingOptions();
  Future setTemporalAntiAliasingOptions(TemporalAntiAliasingOptions options);
  TemporalAntiAliasingOptions getTemporalAntiAliasingOptions();
  Future<void> setMotionVectorsOptions(MotionVectorsOptions options);
  MotionVectorsOptions getMotionVectorsOptions();
  Future setFrustumCullingEnabled(bool enabled);
  Future setStencilBufferEnabled(bool enabled);
  Future<bool> isStencilBufferEnabled();
  Future setDithering(bool enabled);
  Future<bool> isDitheringEnabled();

  /// Enables or disables bloom at [strength].
  ///
  /// Every other bloom field is reset to the engine default on each call. In
  /// particular `threshold` stays on, so only pixels at or above 1.0 on the
  /// HDR colour buffer after the camera's exposure feed the bloom: a scene
  /// that stays below that level never blooms, whatever the strength. Use
  /// [setBloomOptions] for the full set.
  @Deprecated('Resets every other bloom field to the engine default on each call. Use setBloomOptions instead.')
  Future setBloom(bool enabled, double strength);

  /// Sets every bloom option on this view (see [BloomOptions]).
  ///
  /// Unlike [setBloom], nothing is reset: each field is copied exactly as
  /// passed. Bloom is a post-processing effect, so [setPostProcessing] must
  /// also be enabled for it to show.
  Future setBloomOptions(BloomOptions options);

  /// Reads the bloom options currently set on this view (the engine's
  /// defaults if nothing has been set), copied on the job thread. The dirt
  /// texture comes back as a borrowed wrapper; see [BloomOptions.dirt].
  Future<BloomOptions> getBloomOptions();

  /// Sets how this view composites into its render target or swapchain.
  ///
  /// Views created via [FilamentApp.createView] start in
  /// [BlendMode.transparent]. When rendering to an offscreen [RenderTarget]
  /// whose hardware depth attachment will be sampled in a later pass, set
  /// [BlendMode.opaque] (together with `setPostProcessing(false)` and MSAA
  /// disabled); [BlendMode.transparent] routes through an internal color blit
  /// that does not populate the external depth attachment.
  Future setBlendMode(BlendMode blendMode);
  Future setRenderQuality(QualityLevel quality);
  Future setShadowsEnabled(bool enabled);

  /// Cull directional shadow casters more tightly against the view frustum.
  /// Off by default. With VSM, DPCF, PCSS or shadow mipmaps, offscreen
  /// casters can contribute to visible soft shadows and may be clipped.
  Future<void> setTighterShadowCasterCullingEnabled(bool enabled);
  bool isTighterShadowCasterCullingEnabled();

  Future setShadowType(ShadowType shadowType);
  Future<ShadowType> getShadowType();
  Future setSoftShadowOptions(SoftShadowOptions options);
  SoftShadowOptions getSoftShadowOptions();
  Future setVsmShadowOptions(VsmShadowOptions options);
  VsmShadowOptions getVsmShadowOptions();

  /// Returns the number of renderables visible during the most recent render.
  ///
  /// Returns -1 before the first render or while the visibility cache is
  /// invalid.
  int getVisibleRenderableCount();

  Future setLayerVisibility(VisibilityLayers layer, bool visible);

  /// Creates a builder for configuring color grading.
  ///
  /// Use the returned builder to configure the full Filament color pipeline
  /// (exposure, white balance, tone mapping, curves, etc.), then call build()
  /// to create a ColorGrading object that can be applied to this view.
  ///
  /// Example:
  /// ```dart
  /// final builder = await view.createColorGradingBuilder();
  /// final toneMapper = await ToneMapper.aces(FilamentApp.instance!);
  /// final colorGrading = await builder
  ///   .toneMapper(toneMapper)
  ///   .exposure(1.0)
  ///   .contrast(1.1)
  ///   .build();
  /// await builder.dispose();
  /// await toneMapper.dispose(); // safe: builder disposed, grading holds a copy
  /// await view.setColorGrading(colorGrading);
  /// // ...later, once no view uses it:
  /// await view.setColorGrading(null);
  /// await colorGrading.dispose();
  /// ```
  Future<ColorGradingBuilder> createColorGradingBuilder();

  /// Sets the color grading for this view.
  ///
  /// The ColorGrading object must be created via createColorGradingBuilder().
  /// Like Filament's `View::setColorGrading`, this performs NO ownership
  /// transfer and NO reference counting - the view holds a non-owning
  /// reference and the caller remains responsible for the grading's lifetime
  /// (see [ColorGrading]). A grading may be attached to several views at
  /// once, but it must be dissociated from every view before being disposed.
  ///
  /// Pass null to clear any existing color grading from this view (this does
  /// NOT destroy the grading - dispose it yourself once no view uses it).
  Future setColorGrading(ColorGrading? colorGrading);

  /// Gets the current color grading from this view.
  ///
  /// Returns null if no color grading is currently set. The returned object
  /// is a non-owning wrapper; the grading's lifetime is the caller's
  /// responsibility (see [setColorGrading]). Do not dispose the returned
  /// wrapper - dispose the ColorGrading instance you created instead (both
  /// wrap the same native object; disposing both would destroy it twice).
  /// Note that a view with no grading set still reports Filament's internal
  /// default grading here - never dispose that either.
  Future<ColorGrading?> getColorGrading();

  Future setTransparentPickingEnabled(bool enabled);
  Future<bool> isTransparentPickingEnabled();

  // Enables the highlight overlay system for this view.
  //
  // Must be called before [setStencilHighlight]. This initializes the overlay
  // manager with the current viewport dimensions and creates the necessary
  // render targets for silhouette and edge detection passes.
  //
  // The edge detection view composites the main scene with edge outlines
  // into a single texture output. Requires a render target or swapchain.
  //
  // Returns true if initialization succeeded, false if already enabled.
  Future setHighlightOverlayEnabled(bool enabled);

  /// Renders a screen-space outline around [entity] with the given color.
  ///
  /// The overlay system must be enabled first via [enableHighlightOverlay].
  ///
  /// The outline width is specified in pixels via [outlineWidth] and remains
  /// constant regardless of camera distance (screen-space expansion).
  ///
  /// Uses a two-pass silhouette and edge-detection rendering approach for clean,
  /// flicker-free outlines.
  ///
  /// The [scale] and [geometrySource] parameters are deprecated and ignored;
  /// use [outlineWidth] instead.
  Future setStencilHighlight(
    ThermionAsset asset, {
    double r = 1.0,
    double g = 0.0,
    double b = 0.0,
    int? entity,
    @Deprecated('Use outlineWidth instead') double scale = 1.05,
    double outlineWidth = 3.0,
    int primitiveIndex = 0,
    ThermionAsset? geometrySource,
  });

  /// Removes the outline around [entity]. Noop if there was no highlight.
  Future removeStencilHighlight(ThermionAsset asset);

  /// Sets the fog options for this view.
  /// Fog is disabled by default
  ///
  Future setFogOptions(FogOptions options);

  /// Gets the current fog options from this view.
  ///
  FogOptions getFogOptions();

  /// Sets the ambient occlusion options for this view.
  /// Ambient occlusion is disabled by default.
  ///
  Future setAmbientOcclusionOptions(AmbientOcclusionOptions options);

  /// Gets the current ambient occlusion options from this view.
  ///
  AmbientOcclusionOptions getAmbientOcclusionOptions();

  /// Inverts the winding order of front faces.
  ///
  Future setFrontFaceWindingInverted(bool inverted);

  ///
  /// Call [pick] to hit-test renderable entities at given viewport coordinates
  /// (or use one of the provided [InputHandler] classes which does this for you under the hood)
  ///
  /// Picking is an asynchronous operation that will usually take 2-3 frames to complete (so ensure you are calling render).
  /// Destroying this view cancels pending picks. Their result handlers are not called.
  ///
  /// [x] and [y] must be in local logical coordinates (i.e. where 0,0 is at top-left of the viewport).
  ///
  Future pick(int x, int y, void Function(PickResult) resultHandler);

  /// Registers [materialInstance] to temporarily override every non-skybox
  /// renderable primitive in this view's scene while this view renders,
  /// restoring original materials immediately afterward.
  ///
  /// Pass `null` to clear any registered override.
  Future setMaterialOverride(MaterialInstance? materialInstance);

  /// Sets the near and far planes used for froxelized dynamic lighting.
  Future setDynamicLightingOptions(double zLightNear, double zLightFar);

  /// Enables or disables screen-space refraction for this view.
  Future setScreenSpaceRefractionEnabled(bool enabled);

  /// Returns whether screen-space refraction is enabled for this view.
  Future<bool> isScreenSpaceRefractionEnabled();

  /// Sets dynamic resolution and spatial upscaling options (SGSR 1.0 / AMD FSR 1.0).
  Future setDynamicResolutionOptions(DynamicResolutionOptions options);

  /// Gets the current dynamic resolution options from this view.
  Future<DynamicResolutionOptions> getDynamicResolutionOptions();
}
