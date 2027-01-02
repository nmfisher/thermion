#pragma once

#include "APIBoundaryTypes.h"
#include "APIExport.h"

#ifdef __cplusplus
extern "C"
{
#endif

	// Stable IDs used by the Dart and native material factory.
	typedef enum TBuiltInMaterial {
	    BUILT_IN_IMAGE = 1,
	    BUILT_IN_GRID = 2,
	    BUILT_IN_GIZMO = 3,
	    BUILT_IN_TRANSLATION_AXIS = 4,
	    BUILT_IN_BONE_OVERLAY = 5,
	    BUILT_IN_SILHOUETTE = 6,
	    BUILT_IN_EDGE_OUTLINE = 7,
	    BUILT_IN_WIREFRAME = 8,
	    BUILT_IN_NORMAL_COLOR = 9,
	    BUILT_IN_SHARP_EDGE = 10,
	    BUILT_IN_CAPTURE_UV = 11,
	    BUILT_IN_LINEAR_DEPTH = 12,
	    BUILT_IN_UNLIT_FIXED_SIZE = 13,
	    // Not user-selectable through `materials.*`: the hook compiles and links
	    // it only for features.gltf: false builds (UNLIT_FALLBACK_ENABLED), where
	    // Dart's createUnlitMaterialInstance builds it through
	    // Material_createBuiltIn instead of the gltfio ubershader provider.
	    BUILT_IN_UNLIT_FALLBACK = 14,
	} TBuiltInMaterial;

	// copied from SamplerCompareFunc in DriverEnums.h
	enum TSamplerCompareFunc
	{
		// don't change the enums values
		LE = 0, //!< Less or equal
		GE,		//!< Greater or equal
		L,		//!< Strictly less than
		G,		//!< Strictly greater than
		E,		//!< Equal
		NE,		//!< Not equal
		A,		//!< Always. Depth / stencil testing is deactivated.
		N		//!< Never. The depth / stencil test always fails.
	};
	typedef enum TSamplerCompareFunc TSamplerCompareFunc;

	// StencilOperation equivalent
	enum TStencilOperation
	{
		KEEP = 0,  // Keep the current value
		ZERO,	   // Set the value to zero
		REPLACE,   // Set the value to reference value
		INCR,	   // Increment the current value with saturation
		INCR_WRAP, // Increment the current value without saturation
		DECR,	   // Decrement the current value with saturation
		DECR_WRAP, // Decrement the current value without saturation
		INVERT	   // Invert the current value
	};
	typedef enum TStencilOperation TStencilOperation;

	enum TStencilFace
	{
		STENCIL_FACE_FRONT = 1,
		STENCIL_FACE_BACK = 2,
		STENCIL_FACE_FRONT_AND_BACK = 3
	};
	typedef enum TStencilFace TStencilFace;

	enum TCullingMode
	{
		CULLING_MODE_NONE = 0,
		CULLING_MODE_FRONT,
		CULLING_MODE_BACK,
		CULLING_MODE_FRONT_AND_BACK
	};
	typedef enum TCullingMode TCullingMode;

	enum TTransparencyMode {
		//! the transparent object is drawn honoring the raster state
		DEFAULT,
		/**
		 * the transparent object is first drawn in the depth buffer,
		 * then in the color buffer, honoring the culling mode, but ignoring the depth test function
		 */
		TWO_PASSES_ONE_SIDE,

		/**
		 * the transparent object is drawn twice in the color buffer,
		 * first with back faces only, then with front faces; the culling
		 * mode is ignored. Can be combined with two-sided lighting
		 */
		TWO_PASSES_TWO_SIDES
	};
	typedef enum TTransparencyMode TTransparencyMode;

	enum TBlendingMode {
		BLENDING_MODE_OPAQUE = 0,
		BLENDING_MODE_TRANSPARENT,
		BLENDING_MODE_ADD,
		BLENDING_MODE_MASKED,
		BLENDING_MODE_FADE,
		BLENDING_MODE_MULTIPLY,
		BLENDING_MODE_SCREEN,
		BLENDING_MODE_CUSTOM
	};
	typedef enum TBlendingMode TBlendingMode;

	// copied from CompilerPriorityQueue in backend/DriverEnums.h
	typedef enum TCompilerPriorityQueue {
		COMPILER_PRIORITY_CRITICAL = 0, //!< We need this program NOW (compiled synchronously where the platform cannot compile in parallel)
		COMPILER_PRIORITY_HIGH = 1, //!< We will need this program soon
		COMPILER_PRIORITY_LOW = 2 //!< We will need this program eventually
	} TCompilerPriorityQueue;

	// Bits of UserVariantFilterBit in filament/MaterialEnums.h. The variants
	// argument of Material_compile is a bitwise OR of these values.
	typedef enum TUserVariantFilterBit {
		USER_VARIANT_DIRECTIONAL_LIGHTING = 0x01,
		USER_VARIANT_DYNAMIC_LIGHTING = 0x02,
		USER_VARIANT_SHADOW_RECEIVER = 0x04,
		USER_VARIANT_SKINNING = 0x08,
		USER_VARIANT_FOG = 0x10,
		USER_VARIANT_VSM = 0x20,
		USER_VARIANT_SSR = 0x40,
		USER_VARIANT_STE = 0x80,
		USER_VARIANT_MOTION_VECTORS = 0x100,
		USER_VARIANT_ALL = 0x1FF,
	} TUserVariantFilterBit;

	EMSCRIPTEN_KEEPALIVE TMaterialInstance *Material_createInstance(TMaterial *tMaterial);
	EMSCRIPTEN_KEEPALIVE TFeatureLevel Material_getFeatureLevel(TMaterial *tMaterial);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createImageMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createGridMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createGizmoMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createSilhouetteMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createEdgeOutlineMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createWireframeMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createTranslationAxisMaterial(TEngine *tEngine);
	EMSCRIPTEN_KEEPALIVE TMaterial *Material_createBoneOverlayMaterial(TEngine *tEngine);
	struct TMaterialParameterInfo {
		const char *name;
		bool isSampler;
		bool isSubpass;
		uint8_t type;
		uint32_t count;
		uint8_t precision;
	};
	typedef struct TMaterialParameterInfo TMaterialParameterInfo;

	EMSCRIPTEN_KEEPALIVE const char *Material_getName(TMaterial *tMaterial);
	EMSCRIPTEN_KEEPALIVE TMaterial *MaterialInstance_getMaterial(TMaterialInstance *tMaterialInstance);
	EMSCRIPTEN_KEEPALIVE size_t Material_getParameterCount(TMaterial *tMaterial);
	EMSCRIPTEN_KEEPALIVE size_t Material_getParameters(
		TMaterial *tMaterial,
		TMaterialParameterInfo *outParameters,
		size_t count);
	EMSCRIPTEN_KEEPALIVE bool Material_hasParameter(TMaterial *tMaterial, const char *propertyName);
	EMSCRIPTEN_KEEPALIVE uint32_t MaterialInstance_getRequiredAttributes(TMaterialInstance *materialInstance);
	EMSCRIPTEN_KEEPALIVE bool MaterialInstance_isStencilWriteEnabled(TMaterialInstance *materialInstance);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilWrite(TMaterialInstance *materialInstance, bool enabled);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setCullingMode(TMaterialInstance *materialInstance, TCullingMode culling);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setDoubleSided(TMaterialInstance *materialInstance, bool doubleSided);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setDepthWrite(TMaterialInstance *materialInstance, bool enabled);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setDepthCulling(TMaterialInstance *materialInstance, bool enabled);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterFloat(TMaterialInstance *materialInstance, const char *propertyName, double value);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterFloat2(TMaterialInstance *materialInstance, const char *propertyName, double x, double y);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterFloat3(TMaterialInstance *materialInstance, const char *propertyName, double x, double y, double z);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterFloat3Array(TMaterialInstance *tMaterialInstance, const char *propertyName, double *raw, uint32_t length);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterFloat4(TMaterialInstance *materialInstance, const char *propertyName, double x, double y, double w, double z);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterMat3(TMaterialInstance *materialInstance, const char *propertyName, double *matrix);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterMat4(TMaterialInstance *materialInstance, const char *propertyName, double *matrix);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterInt(TMaterialInstance *materialInstance, const char *propertyName, int value);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterBool(TMaterialInstance *materialInstance, const char *propertyName, bool value);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setParameterTexture(TMaterialInstance *materialInstance, const char *propertyName, TTexture *texture, TTextureSampler *sampler);
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setDepthFunc(TMaterialInstance *materialInstance, TSamplerCompareFunc depthFunc);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilOpStencilFail(
		TMaterialInstance *materialInstance,
		TStencilOperation op,
		TStencilFace face);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilOpDepthFail(
		TMaterialInstance *materialInstance,
		TStencilOperation op,
		TStencilFace face);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilOpDepthStencilPass(
		TMaterialInstance *materialInstance,
		TStencilOperation op,
		TStencilFace face);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilCompareFunction(
		TMaterialInstance *materialInstance,
		TSamplerCompareFunc func,
		TStencilFace face);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilReferenceValue(
		TMaterialInstance *materialInstance,
		uint8_t value,
		TStencilFace face);
	
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilReadMask(
		TMaterialInstance *materialInstance,
		uint8_t mask);
	
	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setStencilWriteMask(
		TMaterialInstance *materialInstance,
		uint8_t mask);

	EMSCRIPTEN_KEEPALIVE void MaterialInstance_setTransparencyMode(
            TMaterialInstance *materialInstance,
            TTransparencyMode transparencyMode);

	EMSCRIPTEN_KEEPALIVE TTransparencyMode MaterialInstance_getTransparencyMode(
            TMaterialInstance *materialInstance);

	EMSCRIPTEN_KEEPALIVE TBlendingMode Material_getBlendingMode(TMaterial *material);

	// Asynchronously compiles the shaders of [variants] (a TUserVariantFilterBit
	// mask; variants the material does not support are ignored) at [priority],
	// so later renders do not stall on shader compilation. Returns false, and
	// never calls onComplete, only when tMaterial is null. Otherwise onComplete
	// is invoked exactly once after every requested variant is compiled, or
	// when the engine is destroyed first, possibly from a Filament-internal
	// thread and not inside this call. Filament recommends flushing the engine
	// right after issuing compile requests so the work starts immediately.
	EMSCRIPTEN_KEEPALIVE bool Material_compile(
		TMaterial *tMaterial,
		TCompilerPriorityQueue priority,
		uint32_t variants,
		void (*onComplete)(void *userData),
		void *userData);

	typedef struct TMaterialBuilder TMaterialBuilder;

	typedef enum TShadowSamplingQuality {
		TSHADOW_SAMPLING_QUALITY_HARD = 0,
		TSHADOW_SAMPLING_QUALITY_LOW = 1,
	} TShadowSamplingQuality;

	typedef enum TUboBatchingMode {
		TUBO_BATCHING_MODE_DEFAULT = 0,
		TUBO_BATCHING_MODE_DISABLED = 1,
	} TUboBatchingMode;

	EMSCRIPTEN_KEEPALIVE TMaterialBuilder *MaterialBuilder_create(void);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_destroy(TMaterialBuilder *builder);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_package(TMaterialBuilder *builder, const uint8_t *data, size_t length);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_shadowSamplingQuality(TMaterialBuilder *builder, TShadowSamplingQuality quality);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_sphericalHarmonicsBandCount(TMaterialBuilder *builder, size_t bandCount);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_uboBatching(TMaterialBuilder *builder, TUboBatchingMode mode);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_constantBool(TMaterialBuilder *builder, const char *name, bool value);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_constantInt(TMaterialBuilder *builder, const char *name, int32_t value);
	EMSCRIPTEN_KEEPALIVE void MaterialBuilder_constantFloat(TMaterialBuilder *builder, const char *name, float value);
	EMSCRIPTEN_KEEPALIVE TMaterial *MaterialBuilder_build(TMaterialBuilder *builder, TEngine *tEngine);

#ifdef __cplusplus
}

namespace thermion {
    using BuiltInMaterialFactory = TMaterial* (*)(TEngine*);
    BuiltInMaterialFactory builtInMaterialFactory(TBuiltInMaterial id);
}
#endif
