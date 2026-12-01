#include "rendering/EngineApiLock.hpp"


#include "ThermionFeatures.h"
#include "c_api/TGltfResourceLoader.h"

#include <filament/Engine.h>
#include <filament/Fence.h>
#include <filament/Material.h>
#include <filament/RenderableManager.h>
#include <filament/Scene.h>
#include <filament/Skybox.h>
#include <filament/Texture.h>
#include <filament/TextureSampler.h>
#include <filament/TransformManager.h>
#include <filament/View.h>

#if THERMION_ENABLE_GLTF
#include <gltfio/Animator.h>
#include <gltfio/AssetLoader.h>
#include <gltfio/FilamentAsset.h>
#include <gltfio/ResourceLoader.h>
#include <gltfio/TextureProvider.h>
#include <gltfio/math.h>
#include <gltfio/materials/uberarchive.h>
#endif

#include <utils/EntityManager.h>
#include <utils/NameComponentManager.h>

#include <mutex>
#include <unordered_map>

#include "Log.hpp"

#if THERMION_ENABLE_GLTF
namespace
{
    // gltfio::ResourceLoader does not own its texture providers. They hold the
    // decoder state of every texture they decoded (for KTX2, a copy of the
    // compressed image), so they are deleted with the loader, after it: its
    // destructor still calls cancelDecoding() on them.
    struct TextureProviders
    {
        filament::gltfio::TextureProvider *stb = nullptr;
        filament::gltfio::TextureProvider *ktx2 = nullptr;
#if THERMION_ENABLE_WEBP
        filament::gltfio::TextureProvider *webp = nullptr;
#endif
    };
    std::mutex gTextureProvidersMutex;
    std::unordered_map<filament::gltfio::ResourceLoader *, TextureProviders> gTextureProviders;
}
#endif

#ifdef __cplusplus
namespace thermion
{
    extern "C"
    {
        using namespace filament;
        
#endif

#if THERMION_ENABLE_GLTF

EMSCRIPTEN_KEEPALIVE TGltfResourceLoader *GltfResourceLoader_create(TEngine *tEngine) {
    THERMION_ENGINE_API_GUARD;
    auto *engine = reinterpret_cast<Engine *>(tEngine);
    auto *gltfResourceLoader = new gltfio::ResourceLoader({
        .engine = engine,
    });
    // TODO - to support slimmer builds, we shouldn't hardcode
    // these (particularly for web, can't we use browser texture decoding?).
    // We should consider making texture decoders a build time option,
    // supporting PNG/JPEG via stb & KTX2 by default, but allowing user to disable/enable as needed.
    // We can then expose GltfResourceLoader_addTextureProvider and allow callers 
    // to register their own.
    //
    // The hook rejects `features.gltf: true` with `features.ktx: false` or
    // `features.image_decoding: false`, so a glTF
    // build always links both decoders and registers both providers here.
    // Guarded registration is the intended implementation once that
    // combination is enabled:
    //   #if THERMION_ENABLE_IMAGE_DECODING ... createStbProvider ...
    //   #if THERMION_ENABLE_KTX        ... createKtx2Provider ...
    TextureProviders providers{gltfio::createStbProvider(engine), gltfio::createKtx2Provider(engine)};
    gltfResourceLoader->addTextureProvider("image/ktx2", providers.ktx2);
    gltfResourceLoader->addTextureProvider("image/png", providers.stb);
    gltfResourceLoader->addTextureProvider("image/jpeg", providers.stb);
#if THERMION_ENABLE_WEBP
    providers.webp = gltfio::createWebpProvider(engine);
    if (providers.webp) {
        gltfResourceLoader->addTextureProvider("image/webp", providers.webp);
    }
#endif
    {
        std::lock_guard<std::mutex> lock(gTextureProvidersMutex);
        gTextureProviders[gltfResourceLoader] = providers;
    }

    return reinterpret_cast<TGltfResourceLoader *>(gltfResourceLoader);
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_destroy(TEngine *tEngine, TGltfResourceLoader *tGltfResourceLoader) {
    THERMION_ENGINE_API_GUARD;
    auto *gltfResourceLoader = reinterpret_cast<gltfio::ResourceLoader *>(tGltfResourceLoader);
    TextureProviders providers;
    {
        std::lock_guard<std::mutex> lock(gTextureProvidersMutex);
        auto found = gTextureProviders.find(gltfResourceLoader);
        if (found != gTextureProviders.end()) {
            providers = found->second;
            gTextureProviders.erase(found);
        }
    }
    delete gltfResourceLoader;
    delete providers.stb;
    delete providers.ktx2;
#if THERMION_ENABLE_WEBP
    delete providers.webp;
#endif
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_addResourceData(
    TGltfResourceLoader *loader, const char *uri, uint8_t *data, size_t length,
    void (*onRelease)(void *, size_t, void *), void *userData) {
    THERMION_ENGINE_API_GUARD;
    TRACE("Adding data (length %d) for glTF resource URI %s", length, uri);
    auto *gltfResourceLoader = reinterpret_cast<filament::gltfio::ResourceLoader *>(loader);
    gltfResourceLoader->addResourceData(uri, {data, length, onRelease, userData});
}

EMSCRIPTEN_KEEPALIVE bool GltfResourceLoader_loadResources(TGltfResourceLoader *tGltfResourceLoader, TFilamentAsset *tFilamentAsset) {
    THERMION_ENGINE_API_GUARD;
    auto *gltfResourceLoader = reinterpret_cast<gltfio::ResourceLoader *>(tGltfResourceLoader);
    auto *filamentAsset = reinterpret_cast<gltfio::FilamentAsset *>(tFilamentAsset);
    return gltfResourceLoader->loadResources(filamentAsset);
}

EMSCRIPTEN_KEEPALIVE bool GltfResourceLoader_asyncBeginLoad(TGltfResourceLoader *tGltfResourceLoader, TFilamentAsset *tFilamentAsset) {
    THERMION_ENGINE_API_GUARD;
    auto *gltfResourceLoader = reinterpret_cast<gltfio::ResourceLoader *>(tGltfResourceLoader);
    auto *filamentAsset = reinterpret_cast<gltfio::FilamentAsset *>(tFilamentAsset);
    return gltfResourceLoader->asyncBeginLoad(filamentAsset);
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_asyncUpdateLoad(TGltfResourceLoader *tGltfResourceLoader) {
    THERMION_ENGINE_API_GUARD;
    auto *gltfResourceLoader = reinterpret_cast<gltfio::ResourceLoader *>(tGltfResourceLoader);
    gltfResourceLoader->asyncUpdateLoad();
}

EMSCRIPTEN_KEEPALIVE float GltfResourceLoader_asyncGetLoadProgress(TGltfResourceLoader *tGltfResourceLoader) {
    THERMION_ENGINE_API_GUARD;
    auto *gltfResourceLoader = reinterpret_cast<gltfio::ResourceLoader *>(tGltfResourceLoader);
    return gltfResourceLoader->asyncGetLoadProgress();
}

#else // !THERMION_ENABLE_GLTF
// Stub contract: same symbols,
// same signatures, no gltfio references. Loads report failure rather than
// hanging a poller (progress stays 0, begin/load return false).

EMSCRIPTEN_KEEPALIVE TGltfResourceLoader *GltfResourceLoader_create(TEngine *tEngine) {
    Log("GltfResourceLoader_create: glTF support is disabled in this build (features.gltf: false)");
    return nullptr;
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_destroy(TEngine *tEngine, TGltfResourceLoader *tGltfResourceLoader) {
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_addResourceData(
    TGltfResourceLoader *loader, const char *uri, uint8_t *data, size_t length,
    void (*onRelease)(void *, size_t, void *), void *userData) {
    // Filament never takes ownership in this build; hand the buffer straight
    // back so a caller that reached the raw binding does not leak it.
    if (onRelease) {
        onRelease(data, length, userData);
    }
}

EMSCRIPTEN_KEEPALIVE bool GltfResourceLoader_loadResources(TGltfResourceLoader *tGltfResourceLoader, TFilamentAsset *tFilamentAsset) {
    return false;
}

EMSCRIPTEN_KEEPALIVE bool GltfResourceLoader_asyncBeginLoad(TGltfResourceLoader *tGltfResourceLoader, TFilamentAsset *tFilamentAsset) {
    return false;
}

EMSCRIPTEN_KEEPALIVE void GltfResourceLoader_asyncUpdateLoad(TGltfResourceLoader *tGltfResourceLoader) {
}

EMSCRIPTEN_KEEPALIVE float GltfResourceLoader_asyncGetLoadProgress(TGltfResourceLoader *tGltfResourceLoader) {
    return 0.0f;
}

#endif // THERMION_ENABLE_GLTF


#ifdef __cplusplus
    }
}
#endif
