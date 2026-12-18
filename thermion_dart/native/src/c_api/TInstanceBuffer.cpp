#include "rendering/EngineApiLock.hpp"
#include <cstring>
#include <vector>

#include <filament/Engine.h>
#include <filament/InstanceBuffer.h>
#include <math/mat4.h>

#include "Log.hpp"
#include "c_api/TInstanceBuffer.h"

// Filament's Builder::localTransforms() only records a pointer that must
    // stay valid until build(); FFI callers cannot guarantee that, so the
// builder owns a staging copy sized to the instance count (identity by
// default) and hands that to Filament at build time.
struct TInstanceBufferBuilder
{
    filament::InstanceBuffer::Builder builder;
    std::vector<filament::math::mat4f> localTransforms;

    explicit TInstanceBufferBuilder(size_t instanceCount)
        : builder(instanceCount),
          localTransforms(instanceCount, filament::math::mat4f())
    {
    }
};

namespace thermion
{
    extern "C"
    {
        using namespace filament;

        EMSCRIPTEN_KEEPALIVE TInstanceBufferBuilder* InstanceBufferBuilder_create(size_t instanceCount)
        {
            THERMION_ENGINE_API_GUARD;
            if (instanceCount == 0) {
                ERROR("InstanceBufferBuilder_create: instanceCount must be at least 1");
                return nullptr;
            }
            return reinterpret_cast<TInstanceBufferBuilder*>(new TInstanceBufferBuilder(instanceCount));
        }

        EMSCRIPTEN_KEEPALIVE void InstanceBufferBuilder_localTransforms(
            TInstanceBufferBuilder* tBuilder,
            const float* transforms,
            size_t count,
            size_t offset)
        {
            THERMION_ENGINE_API_GUARD;
            auto* builder = reinterpret_cast<TInstanceBufferBuilder*>(tBuilder);
            if (offset >= builder->localTransforms.size()) {
                ERROR("InstanceBufferBuilder_localTransforms: offset %zu is out of range (instance count %zu)", offset, builder->localTransforms.size());
                return;
            }
            if (offset + count > builder->localTransforms.size()) {
                ERROR("InstanceBufferBuilder_localTransforms: offset %zu + count %zu exceeds the instance count %zu; clamping", offset, count, builder->localTransforms.size());
                count = builder->localTransforms.size() - offset;
            }
            if (count != 0 && transforms != nullptr) {
                std::memcpy(builder->localTransforms.data() + offset, transforms, count * sizeof(filament::math::mat4f));
            }
        }

        EMSCRIPTEN_KEEPALIVE TInstanceBuffer* InstanceBufferBuilder_build(TInstanceBufferBuilder* tBuilder, TEngine* tEngine)
        {
            THERMION_ENGINE_API_GUARD;
            auto* builder = reinterpret_cast<TInstanceBufferBuilder*>(tBuilder);
            auto* engine = reinterpret_cast<Engine*>(tEngine);
            // Filament's precondition check for an oversized buffer panics
            // (aborts the process) rather than failing; make that a logged
            // error and a null result for FFI callers.
            if (builder->localTransforms.size() > engine->getMaxAutomaticInstances()) {
                ERROR("InstanceBufferBuilder_build: instanceCount %zu exceeds Engine::getMaxAutomaticInstances() (%zu)", builder->localTransforms.size(), engine->getMaxAutomaticInstances());
                return nullptr;
            }
            auto* buffer = builder->builder.localTransforms(builder->localTransforms.data()).build(*engine);
            return reinterpret_cast<TInstanceBuffer*>(buffer);
        }

        EMSCRIPTEN_KEEPALIVE void InstanceBufferBuilder_destroy(TInstanceBufferBuilder* tBuilder)
        {
            THERMION_ENGINE_API_GUARD;
            delete reinterpret_cast<TInstanceBufferBuilder*>(tBuilder);
        }

        EMSCRIPTEN_KEEPALIVE size_t InstanceBuffer_getInstanceCount(TInstanceBuffer* tBuffer)
        {
            THERMION_ENGINE_API_GUARD;
            return reinterpret_cast<InstanceBuffer*>(tBuffer)->getInstanceCount();
        }

        EMSCRIPTEN_KEEPALIVE void InstanceBuffer_setLocalTransforms(
            TInstanceBuffer* tBuffer,
            const float* transforms,
            size_t count,
            size_t offset)
        {
            THERMION_ENGINE_API_GUARD;
            auto* buffer = reinterpret_cast<InstanceBuffer*>(tBuffer);
            size_t instanceCount = buffer->getInstanceCount();
            if (offset >= instanceCount) {
                ERROR("InstanceBuffer_setLocalTransforms: offset %zu is out of range (instance count %zu)", offset, instanceCount);
                return;
            }
            if (offset + count > instanceCount) {
                ERROR("InstanceBuffer_setLocalTransforms: offset %zu + count %zu exceeds the instance count %zu; clamping", offset, count, instanceCount);
                count = instanceCount - offset;
            }
            if (count == 0 || transforms == nullptr) {
                return;
            }
            auto* localTransforms = reinterpret_cast<const filament::math::mat4f*>(transforms);
            buffer->setLocalTransforms(localTransforms, count, offset);
        }
    }
}
