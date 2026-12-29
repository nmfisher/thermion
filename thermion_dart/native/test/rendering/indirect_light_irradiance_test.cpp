#include "c_api/TEngine.h"

#include <filament/Engine.h>
#include <filament/IndirectLight.h>
#include <filament/Texture.h>

#include <cstdio>
#include <cstdlib>
#include <initializer_list>

static void check(bool condition, const char* message) {
    if (!condition) {
        std::fprintf(stderr, "FAIL: %s\n", message);
        std::abort();
    }
}

int main() {
    auto* engineHandle = Engine_create(BACKEND_NOOP, nullptr, nullptr, 1, false);
    check(engineHandle != nullptr, "could not create a Filament engine");
    auto* engine = reinterpret_cast<filament::Engine*>(engineHandle);
    auto makeCubemap = [&] {
        return filament::Texture::Builder()
            .width(1)
            .height(1)
            .sampler(filament::Texture::Sampler::SAMPLER_CUBEMAP)
            .format(filament::Texture::InternalFormat::RGBA8)
            .build(*engine);
    };
    auto* irradiance = makeCubemap();
    auto* reflections = makeCubemap();
    check(irradiance && reflections, "could not create cubemaps");

    for (auto* reflectionMap : {static_cast<filament::Texture*>(nullptr), reflections}) {
        auto* handle = Engine_buildIndirectLightFromIrradianceTexture(
            engineHandle, reinterpret_cast<TTexture*>(reflectionMap),
            reinterpret_cast<TTexture*>(irradiance), 30000.0f);
        check(handle != nullptr, "could not create an indirect light");
        auto* light = reinterpret_cast<filament::IndirectLight*>(handle);
        check(light->getIrradianceTexture() == irradiance, "the supplied irradiance cubemap was not bound");
        check(light->getReflectionsTexture() == reflectionMap, "the reflection cubemap changed");
        Engine_destroyIndirectLight(engineHandle, handle);
    }

    engine->destroy(irradiance);
    engine->destroy(reflections);
    Engine_destroy(engineHandle);
}
