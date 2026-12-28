#pragma once

#include "APIExport.h"
#include "APIBoundaryTypes.h"

#ifdef __cplusplus
extern "C"
{
#endif

    // ============================================================================
    // InstanceBufferBuilder
    // ============================================================================

    // Creates a builder for an InstanceBuffer that holds [instanceCount] local
    // transforms. Filament requires instanceCount to be at least 1 (0 returns
    // nullptr with a logged error) and at most
    // Engine_getMaxAutomaticInstances() when the buffer is used
    // (RenderableManager::Builder::instances(size_t, InstanceBuffer*)).
    EMSCRIPTEN_KEEPALIVE TInstanceBufferBuilder* InstanceBufferBuilder_create(size_t instanceCount);

    // Sets the initial local transform of [count] instances starting at
    // [offset]. transforms is an array of count 4x4 matrices, 16 floats each,
    // in Filament's math::mat4f layout (column-major, like the bone matrices of
    // RenderableManager_setBonesFromMat4). Instances outside
    // [offset, offset + count) start with the identity. The array is copied
    // before this returns, so callers may release it immediately.
    EMSCRIPTEN_KEEPALIVE void InstanceBufferBuilder_localTransforms(
        TInstanceBufferBuilder* builder,
        const float* transforms,
        size_t count,
        size_t offset);

    // Builds the buffer against the engine. Filament keeps reading the initial
    // transforms until build() returns, so the builder stays valid until
    // InstanceBufferBuilder_destroy; the built buffer is independent of it.
    // Returns nullptr with a logged error if the instance count exceeds
    // Engine_getMaxAutomaticInstances() (Filament itself panics there).
    EMSCRIPTEN_KEEPALIVE TInstanceBuffer* InstanceBufferBuilder_build(TInstanceBufferBuilder* builder, TEngine* engine);

    // Frees the builder. Buffers already built from it are unaffected.
    EMSCRIPTEN_KEEPALIVE void InstanceBufferBuilder_destroy(TInstanceBufferBuilder* builder);

    // ============================================================================
    // InstanceBuffer operations
    // ============================================================================

    // Returns the instance count the buffer was created with.
    EMSCRIPTEN_KEEPALIVE size_t InstanceBuffer_getInstanceCount(TInstanceBuffer* buffer);

    // Replaces the local transforms of [count] instances starting at [offset]
    // (same layout as InstanceBufferBuilder_localTransforms). Each local
    // transform is relative to the transform of the renderable using the
    // buffer. Filament copies the transforms during the call. A range that
    // runs past the instance count is clamped with a logged error.
    EMSCRIPTEN_KEEPALIVE void InstanceBuffer_setLocalTransforms(
        TInstanceBuffer* buffer,
        const float* transforms,
        size_t count,
        size_t offset);

#ifdef __cplusplus
}
#endif
