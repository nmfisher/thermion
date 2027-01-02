#pragma once

#include "APIExport.h"

#ifdef __cplusplus
namespace thermion {
extern "C"
{
#endif

#include "APIBoundaryTypes.h"

struct TViewport { 
    int32_t left;
    int32_t bottom;
    uint32_t width;
    uint32_t height;
};
typedef struct TViewport TViewport;

/**
 * Copied from FogOptions in View.h
 */
struct TFogOptions {
    float distance;
    float cutOffDistance;
    float maximumOpacity;
    float height;
    float heightFalloff;
    float density;
    float inScatteringStart;
    float inScatteringSize;
    TTexture* skyColor;
    float linearColorR;
    float linearColorG;
    float linearColorB;
    bool fogColorFromIbl;
    bool enabled;
};
typedef struct TFogOptions TFogOptions;

typedef struct TToneMapper TToneMapper;

// copied from Options.h
enum TQualityLevel { 
    LOW,
    MEDIUM,
    HIGH,
    ULTRA
};
typedef enum TQualityLevel TQualityLevel;

enum TBlendMode {
    OPAQUE,
    TRANSLUCENT
};
typedef enum TBlendMode TBlendMode;

enum TLutFormat {
    INTEGER,
    FLOAT
};
typedef enum TLutFormat TLutFormat;

// View
EMSCRIPTEN_KEEPALIVE TViewport View_getViewport(TView *view);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createLinear(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createACES(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createACESLegacy(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createFilmic(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createPBRNeutral(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createAGX(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createAGXWithLook(TEngine* tEngine, int look);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createGeneric(TEngine* tEngine, float contrast, float midGrayIn, float midGrayOut, float hdrMax);
EMSCRIPTEN_KEEPALIVE TToneMapper *ToneMapper_createDisplayRange(TEngine* tEngine);
EMSCRIPTEN_KEEPALIVE void ToneMapper_destroy(TToneMapper *toneMapper);

// ColorGrading Builder API
typedef struct TColorGradingBuilder TColorGradingBuilder;

EMSCRIPTEN_KEEPALIVE TColorGradingBuilder* ColorGradingBuilder_create();
EMSCRIPTEN_KEEPALIVE TColorGrading* ColorGradingBuilder_build(TColorGradingBuilder* builder, TEngine* engine);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_destroy(TColorGradingBuilder* builder);
EMSCRIPTEN_KEEPALIVE void ColorGrading_destroy(TEngine* engine, TColorGrading* colorGrading);

// Quality and format
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_quality(TColorGradingBuilder* builder, TQualityLevel level);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_format(TColorGradingBuilder* builder, TLutFormat format);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_dimensions(TColorGradingBuilder* builder, uint8_t dim);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_toneMapper(TColorGradingBuilder* builder, TToneMapper* toneMapper);

// Basic adjustments
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_exposure(TColorGradingBuilder* builder, float exposure);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_nightAdaptation(TColorGradingBuilder* builder, float adaptation);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_whiteBalance(TColorGradingBuilder* builder, float temperature, float tint);

// Color adjustments
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_contrast(TColorGradingBuilder* builder, float contrast);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_vibrance(TColorGradingBuilder* builder, float vibrance);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_saturation(TColorGradingBuilder* builder, float saturation);

// Advanced controls
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_channelMixer(TColorGradingBuilder* builder,
    float outRedR, float outRedG, float outRedB,
    float outGreenR, float outGreenG, float outGreenB,
    float outBlueR, float outBlueG, float outBlueB);

EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_shadowsMidtonesHighlights(TColorGradingBuilder* builder,
    float shadowsR, float shadowsG, float shadowsB, float shadowsW,
    float midtonesR, float midtonesG, float midtonesB, float midtonesW,
    float highlightsR, float highlightsG, float highlightsB, float highlightsW,
    float rangesX, float rangesY, float rangesZ, float rangesW);

EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_slopeOffsetPower(TColorGradingBuilder* builder,
    float slopeR, float slopeG, float slopeB,
    float offsetR, float offsetG, float offsetB,
    float powerR, float powerG, float powerB);

EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_curves(TColorGradingBuilder* builder,
    float shadowGammaR, float shadowGammaG, float shadowGammaB,
    float midPointR, float midPointG, float midPointB,
    float highlightScaleR, float highlightScaleG, float highlightScaleB);

// Flags
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_luminanceScaling(TColorGradingBuilder* builder, bool enabled);
EMSCRIPTEN_KEEPALIVE void ColorGradingBuilder_gamutMapping(TColorGradingBuilder* builder, bool enabled);

EMSCRIPTEN_KEEPALIVE void View_setColorGrading(TView *tView, TColorGrading *tColorGrading);
EMSCRIPTEN_KEEPALIVE TColorGrading* View_getColorGrading(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setBlendMode(TView *view, TBlendMode blendMode);
EMSCRIPTEN_KEEPALIVE void View_setViewport(TView *view, uint32_t width, uint32_t height);
EMSCRIPTEN_KEEPALIVE void View_setViewportRect(TView *view, uint32_t left, uint32_t bottom, uint32_t width, uint32_t height);
EMSCRIPTEN_KEEPALIVE void View_setRenderTarget(TView *view, TRenderTarget *renderTarget);
EMSCRIPTEN_KEEPALIVE void View_setFrustumCullingEnabled(TView *view, bool enabled);
EMSCRIPTEN_KEEPALIVE int32_t View_getVisibleRenderableCount(TView *view);
EMSCRIPTEN_KEEPALIVE void View_setRenderTarget(TView* tView, TRenderTarget* tRenderTarget);
EMSCRIPTEN_KEEPALIVE TRenderTarget *View_getRenderTarget(TView* tView);
EMSCRIPTEN_KEEPALIVE void View_setFrustumCullingEnabled(TView* tView, bool enabled);
EMSCRIPTEN_KEEPALIVE void View_setPostProcessing(TView* tView, bool enabled);
EMSCRIPTEN_KEEPALIVE void View_setShadowsEnabled(TView* tView, bool enabled);
EMSCRIPTEN_KEEPALIVE void View_setTighterShadowCasterCullingEnabled(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_isTighterShadowCasterCullingEnabled(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setShadowType(TView* tView, int shadowType);
EMSCRIPTEN_KEEPALIVE int View_getShadowType(TView* tView);

/**
 * Options for DPCF and PCSS Shadowing.
 */
struct TSoftShadowOptions {
    float penumbraScale;
    float penumbraRatioScale;
    float maxPenumbraRatio;
    float maxSearchRadius;
};
typedef struct TSoftShadowOptions TSoftShadowOptions;

EMSCRIPTEN_KEEPALIVE void View_setSoftShadowOptions(TView* tView, TSoftShadowOptions options);
EMSCRIPTEN_KEEPALIVE TSoftShadowOptions View_getSoftShadowOptions(TView* tView);

/**
 * Options for VSM Shadowing.
 */
struct TVsmShadowOptions {
    uint8_t anisotropy;
    bool mipmapping;
    uint8_t msaaSamples;
    bool highPrecision;
    float minVarianceScale;
    float lightBleedReduction;
};
typedef struct TVsmShadowOptions TVsmShadowOptions;

EMSCRIPTEN_KEEPALIVE void View_setVsmShadowOptions(TView* tView, TVsmShadowOptions options);
EMSCRIPTEN_KEEPALIVE TVsmShadowOptions View_getVsmShadowOptions(TView* tView);

EMSCRIPTEN_KEEPALIVE void View_setBloom(TView* tView, bool enabled, float strength);

/**
 * How the bloom effect is applied (filament::View::BloomOptions::BlendMode).
 */
enum TBloomBlendMode {
    /** Bloom is modulated by the strength parameter and added to the scene. */
    BLOOM_BLEND_ADD,
    /** Bloom is interpolated with the scene using the strength parameter. */
    BLOOM_BLEND_INTERPOLATE
};
typedef enum TBloomBlendMode TBloomBlendMode;

/**
 * Mirrors filament::View::BloomOptions (filament/Options.h). Every field is
 * copied in and out by View_setBloomOptions / View_getBloomOptions.
 *
 * View_setBloom resets every field to the engine default and only sets
 * enabled/strength, which leaves `threshold` on. The engine then thresholds
 * the bloom source at a level fixed at 1.0, measured on the HDR colour buffer
 * after the camera's exposure (so the level is reached through scene
 * brightness, exposure or emissive materials alike), and a scene that stays
 * below it never blooms. Set `threshold` to false here to bloom from sub-1.0
 * content.
 */
struct TBloomOptions {
    TTexture* dirt;            //!< user provided dirt texture
    float dirtStrength;           //!< strength of the dirt texture
    float strength;              //!< bloom's strength between 0.0 and 1.0
    uint32_t resolution;           //!< resolution of vertical axis (2^levels to 2048)
    uint8_t levels;                  //!< number of blur levels (1 to 11)
    TBloomBlendMode blendMode; //!< how the bloom effect is applied
    bool threshold;               //!< whether to threshold the source (level fixed at 1.0 after exposure)
    bool enabled;                //!< enable or disable bloom
    float highlight;           //!< limit highlights to this value before bloom [10, +inf]
    TQualityLevel quality;         //!< bloom quality level
    bool lensFlare;              //!< enable screen-space lens flare
    bool starburst;               //!< enable starburst effect on lens flare
    float chromaticAberration;  //!< amount of chromatic aberration
    uint8_t ghostCount;              //!< number of flare "ghosts"
    float ghostSpacing;           //!< spacing of the ghost in screen units [0, 1[
    float ghostThreshold;        //!< hdr threshold for the ghosts
    float haloThickness;          //!< thickness of halo in vertical screen units, 0 to disable
    float haloRadius;             //!< radius of halo in vertical screen units [0, 0.5]
    float haloThreshold;         //!< hdr threshold for the halo
};
typedef struct TBloomOptions TBloomOptions;

EMSCRIPTEN_KEEPALIVE void View_setBloomOptions(TView* tView, TBloomOptions options);
EMSCRIPTEN_KEEPALIVE TBloomOptions View_getBloomOptions(TView* tView);

EMSCRIPTEN_KEEPALIVE void View_setRenderQuality(TView* tView, TQualityLevel qualityLevel);
EMSCRIPTEN_KEEPALIVE void View_setAntiAliasing(TView *tView, bool msaa, bool fxaa, bool taa);

/**
 * Tuning for multi-sample anti-aliasing. MSAA itself is switched on/off via
 * View_setAntiAliasing; these values are preserved across that call.
 */
struct TMultiSampleAntiAliasingOptions {
    /** number of samples (0 is treated as 1; 1 disables MSAA). The effective
     *  count may be lower, depending on GPU capabilities. */
    uint8_t sampleCount;
    /** custom resolve improves quality for HDR scenes, but may impact performance. */
    bool customResolve;
};
typedef struct TMultiSampleAntiAliasingOptions TMultiSampleAntiAliasingOptions;

EMSCRIPTEN_KEEPALIVE void View_setMultiSampleAntiAliasingOptions(TView *tView, TMultiSampleAntiAliasingOptions options);
EMSCRIPTEN_KEEPALIVE TMultiSampleAntiAliasingOptions View_getMultiSampleAntiAliasingOptions(TView *tView);

/**
 * Tuning for temporal anti-aliasing. TAA itself is switched on/off via
 * View_setAntiAliasing; these values are preserved across that call.
 */
struct TTemporalAntiAliasingOptions {
    /** history feedback, between 0 (maximum temporal AA) and 1 (no temporal AA). */
    float feedback;
    /** post-TAA sharpen, between 0 (none) and 1. */
    float sharpness;
    /** texturing lod bias (typically -1 or -2). */
    float lodBias;
    /** history rejection variance gamma, range [0.75, 1.25]. Higher values
     *  increase ghosting, lower values increase jittering. */
    float varianceGamma;
    /** adjust the feedback dynamically to reduce flickering. */
    bool preventFlickering;
    /** filament::TemporalAntiAliasingOptions::BoxType (0 = AABB, 1 = AABB_VARIANCE). */
    uint8_t boxType;
    /** filament::TemporalAntiAliasingOptions::BoxClipping (0 = ACCURATE, 1 = CLAMP, 2 = NONE). */
    uint8_t boxClipping;
    /** filament::TemporalAntiAliasingOptions::JitterPattern (0 = RGSS_X4,
     *  1 = UNIFORM_HELIX_X4, 2 = HALTON_23_X8, 3 = HALTON_23_X16, 4 = HALTON_23_X32,
     *  5 = HALTON_23_SCALED). */
    uint8_t jitterPattern;
    /** reject history on newly exposed surfaces using the previous depth buffer. */
    bool depthDisocclusion;
    /** whether TAA is enabled on the view (readback only; ignored by
     *  View_setTemporalAntiAliasingOptions). Toggle TAA via View_setAntiAliasing. */
    bool enabled;
    /** Temporal upscaling factor, 1.0 for native resolution. */
    float upscaling;
};
typedef struct TTemporalAntiAliasingOptions TTemporalAntiAliasingOptions;

EMSCRIPTEN_KEEPALIVE void View_setTemporalAntiAliasingOptions(TView *tView, TTemporalAntiAliasingOptions options);
EMSCRIPTEN_KEEPALIVE TTemporalAntiAliasingOptions View_getTemporalAntiAliasingOptions(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setMotionVectorsOptions(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_getMotionVectorsEnabled(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setLayerEnabled(TView *tView, int layer, bool visible);
EMSCRIPTEN_KEEPALIVE void View_setCamera(TView *tView, TCamera *tCamera);
EMSCRIPTEN_KEEPALIVE TScene* View_getScene(TView *tView);
EMSCRIPTEN_KEEPALIVE TCamera* View_getCamera(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setStencilBufferEnabled(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_isStencilBufferEnabled(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setDitheringEnabled(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_isDitheringEnabled(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setScene(TView *tView, TScene *tScene);
EMSCRIPTEN_KEEPALIVE void View_setFrontFaceWindingInverted(TView *tView, bool inverted);

/**
 * Screen Space Cone Tracing (SSCT) options
 * Ambient shadows from dominant light
 */
struct TSsct {
    float lightConeRad;       //!< full cone angle in radian, between 0 and pi/2
    float shadowDistance;     //!< how far shadows can be cast
    float contactDistanceMax; //!< max distance for contact
    float intensity;          //!< intensity
    float lightDirectionX;    //!< light direction X
    float lightDirectionY;   //!< light direction Y
    float lightDirectionZ;    //!< light direction Z
    float depthBias;         //!< depth bias in world units (mitigate self shadowing)
    float depthSlopeBias;    //!< depth slope bias (mitigate self shadowing)
    uint8_t sampleCount;         //!< tracing sample count, between 1 and 255
    uint8_t rayCount;            //!< # of rays to trace, between 1 and 255
    bool enabled;           //!< enables or disables SSCT
};
typedef struct TSsct TSsct;

enum TAmbientOcclusionType {
    SAO,
    GTAO
};
typedef enum TAmbientOcclusionType TAmbientOcclusionType;

/**
 * Ground Truth-based Ambient Occlusion (GTAO) options
 */
struct TGtao {
    uint8_t sampleSliceCount;        //!< number of slices; higher values reduce noise
    uint8_t sampleStepsPerSlice;     //!< integration steps per slice; higher values reduce bias
    float thicknessHeuristic;   //!< ignored when visibility bitmasks are enabled
    bool useVisibilityBitmasks;  //!< enables visibility bitmasks mode
    float constThickness;         //!< world-space thickness used by visibility bitmasks
    bool linearThickness;        //!< increases thickness with distance
};
typedef struct TGtao TGtao;

/**
 * Options for ambient occlusion, Screen Space Cone Tracing (SSCT), and GTAO
 */
struct TAmbientOcclusionOptions {
    float radius;            //!< Ambient Occlusion radius in meters, between 0 and ~10
    float power;             //!< Controls ambient occlusion's contrast. Must be positive
    float bias;           //!< Self-occlusion bias in meters. Use to avoid self-occlusion. Between 0 and a few mm
    float resolution;        //!< How each dimension of the AO buffer is scaled. Must be either 0.5 or 1.0
    float intensity;         //!< Strength of the Ambient Occlusion effect
    float bilateralThreshold; //!< depth distance that constitute an edge for filtering
    TQualityLevel quality;    //!< affects # of samples used for AO
    TQualityLevel lowPassFilter; //!< affects AO smoothness
    TQualityLevel upsampling; //!< affects AO buffer upsampling quality
    bool enabled;           //!< enables or disables screen-space ambient occlusion
    bool bentNormals;       //!< enables bent normals computation from AO, and specular AO
    float minHorizonAngleRad; //!< min angle in radian to consider
    TSsct ssct;
    TGtao gtao;
    TAmbientOcclusionType aoType; //!< ambient occlusion algorithm
};

typedef struct TAmbientOcclusionOptions TAmbientOcclusionOptions;

EMSCRIPTEN_KEEPALIVE void View_setAmbientOcclusionOptions(TView *tView, TAmbientOcclusionOptions options);
EMSCRIPTEN_KEEPALIVE TAmbientOcclusionOptions View_getAmbientOcclusionOptions(TView *tView);

EMSCRIPTEN_KEEPALIVE void View_setFogOptions(TView *tView, TFogOptions tFogOptions);
EMSCRIPTEN_KEEPALIVE TFogOptions View_getFogOptions(TView *tView);
struct TDynamicResolutionOptions {
    float minScaleX;
    float minScaleY;
    float maxScaleX;
    float maxScaleY;
    float sharpness;
    bool enabled;
    bool homogeneousScaling;
    TQualityLevel quality;
};
typedef struct TDynamicResolutionOptions TDynamicResolutionOptions;

EMSCRIPTEN_KEEPALIVE void View_setDynamicResolutionOptions(TView *tView, TDynamicResolutionOptions options);
EMSCRIPTEN_KEEPALIVE void View_getDynamicResolutionOptions(TView *tView, TDynamicResolutionOptions *out);

EMSCRIPTEN_KEEPALIVE void View_setTransparentPickingEnabled(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_isTransparentPickingEnabled(TView *tView);
EMSCRIPTEN_KEEPALIVE void View_setDynamicLightingOptions(TView *tView, float zLightNear, float zLightFar);
EMSCRIPTEN_KEEPALIVE void View_setScreenSpaceRefractionEnabled(TView *tView, bool enabled);
EMSCRIPTEN_KEEPALIVE bool View_isScreenSpaceRefractionEnabled(TView *tView);

typedef void (*PickCallback)(uint32_t requestId, EntityId entityId, float depth, float fragX, float fragY, float fragZ);
EMSCRIPTEN_KEEPALIVE void View_pick(TView* tView, uint32_t requestId, uint32_t x, uint32_t y, PickCallback callback);
EMSCRIPTEN_KEEPALIVE void View_setName(TView* tView, const char *name);
EMSCRIPTEN_KEEPALIVE const char *View_getName(TView* tView);

#ifdef __cplusplus
}
}
#endif
