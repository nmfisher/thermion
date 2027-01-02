

#include <chrono>
#include <vector>

#include <filament/Engine.h>
#include <filament/Material.h>
#include <filament/RenderTarget.h>
#include <filament/Scene.h>
#include <filament/Texture.h>
#include <backend/DriverEnums.h>
#include <filament/TextureSampler.h>
#include <filament/TransformManager.h>
#include <filament/View.h>
#include <image/LinearImage.h>
#include <image/ColorTransform.h>
#include <backend/DriverEnums.h>

#include "ThermionFeatures.h"
#include "c_api/TTexture.h"

static_assert(TEXTUREFORMAT_R8 == static_cast<int>(filament::backend::TextureFormat::R8));
static_assert(TEXTUREFORMAT_SRGB_ALPHA_BPTC_UNORM == static_cast<int>(filament::backend::TextureFormat::SRGB_ALPHA_BPTC_UNORM));
static_assert(TEXTUREFORMAT_R16 == static_cast<int>(filament::backend::TextureFormat::R16));
static_assert(TEXTUREFORMAT_R16_SNORM == static_cast<int>(filament::backend::TextureFormat::R16_SNORM));
static_assert(TEXTUREFORMAT_RG16 == static_cast<int>(filament::backend::TextureFormat::RG16));
static_assert(TEXTUREFORMAT_RG16_SNORM == static_cast<int>(filament::backend::TextureFormat::RG16_SNORM));
static_assert(TEXTUREFORMAT_RGB16 == static_cast<int>(filament::backend::TextureFormat::RGB16));
static_assert(TEXTUREFORMAT_RGB16_SNORM == static_cast<int>(filament::backend::TextureFormat::RGB16_SNORM));
static_assert(TEXTUREFORMAT_RGBA16 == static_cast<int>(filament::backend::TextureFormat::RGBA16));
static_assert(TEXTUREFORMAT_RGBA16_SNORM == static_cast<int>(filament::backend::TextureFormat::RGBA16_SNORM));

static_assert(TEXTURE_USAGE_NONE == static_cast<int>(filament::backend::TextureUsage::NONE));
static_assert(TEXTURE_USAGE_COLOR_ATTACHMENT == static_cast<int>(filament::backend::TextureUsage::COLOR_ATTACHMENT));
static_assert(TEXTURE_USAGE_DEPTH_ATTACHMENT == static_cast<int>(filament::backend::TextureUsage::DEPTH_ATTACHMENT));
static_assert(TEXTURE_USAGE_STENCIL_ATTACHMENT == static_cast<int>(filament::backend::TextureUsage::STENCIL_ATTACHMENT));
static_assert(TEXTURE_USAGE_UPLOADABLE == static_cast<int>(filament::backend::TextureUsage::UPLOADABLE));
static_assert(TEXTURE_USAGE_SAMPLEABLE == static_cast<int>(filament::backend::TextureUsage::SAMPLEABLE));
static_assert(TEXTURE_USAGE_SUBPASS_INPUT == static_cast<int>(filament::backend::TextureUsage::SUBPASS_INPUT));
static_assert(TEXTURE_USAGE_BLIT_SRC == static_cast<int>(filament::backend::TextureUsage::BLIT_SRC));
static_assert(TEXTURE_USAGE_BLIT_DST == static_cast<int>(filament::backend::TextureUsage::BLIT_DST));
static_assert(TEXTURE_USAGE_PROTECTED == static_cast<int>(filament::backend::TextureUsage::PROTECTED));
static_assert(TEXTURE_USAGE_GEN_MIPMAPPABLE == static_cast<int>(filament::backend::TextureUsage::GEN_MIPMAPPABLE));
static_assert(TEXTURE_USAGE_DEFAULT == static_cast<int>(filament::backend::TextureUsage::DEFAULT));
static_assert(TEXTURE_USAGE_ALL_ATTACHMENTS == static_cast<int>(filament::backend::TextureUsage::ALL_ATTACHMENTS));

#include "Log.hpp"
#include "rendering/EngineApiLock.hpp"

#if THERMION_ENABLE_KTX
#include <ktxreader/Ktx1Reader.h>
#include <ktxreader/Ktx2Reader.h>
#endif

#if THERMION_ENABLE_IMAGE_DECODING
#include <third_party/stb/stb_image.h>
#endif

// Only the decoder-backed entry points are guarded. LinearImage itself
// (Image_createEmpty, Image_get*,
// Texture_loadImage) is core and unaffected.

#ifdef __cplusplus
namespace thermion
{
    extern "C"
    {
        using namespace filament::backend;
        using namespace image;

#endif

        EMSCRIPTEN_KEEPALIVE TLinearImage *Image_decode(uint8_t *data, size_t length, const char *name = "image", bool alpha = true, bool srgb = true)
        {
#if THERMION_ENABLE_IMAGE_DECODING
            auto start = std::chrono::high_resolution_clock::now();

            int width, height, channels;

            TRACE("Loading image from buffer of length %lu bytes (alpha : %s, srgb : %s)", length, alpha ? "true" : "false", srgb ? "true" : "false");

            uint8_t *imgData = stbi_load_from_memory(data, length, &width, &height, &channels, alpha ? 4 : 3);

            if (!imgData)
            {
                ERROR("Failed to decode image");
                return nullptr;
            }

            LinearImage *linearImage;

            // srgb=true folds sRGB-encoded colors into linear values for Filament's
            // lighting pipeline. srgb=false preserves the decoded bytes as raw
            // normalized values (asLinear/asLinearWithAlpha), so non-color data
            // (normals, roughness/metallic, coverage, depth, masks) is not
            // gamma-warped. Alpha is never color-transformed either way.
            if (srgb)
            {
                if (alpha)
                {
                    linearImage = new LinearImage(toLinearWithAlpha<uint8_t>(
                        width,
                        height,
                        width * 4,
                        imgData));
                }
                else
                {
                    linearImage = new LinearImage(toLinear<uint8_t>(
                        width,
                        height,
                        width * 3,
                        imgData));
                }
            }
            else
            {
                if (alpha)
                {
                    linearImage = new LinearImage(asLinearWithAlpha<uint8_t>(
                        width,
                        height,
                        width * 4,
                        imgData));
                }
                else
                {
                    linearImage = new LinearImage(asLinear<uint8_t>(
                        width,
                        height,
                        width * 3,
                        imgData));
                }
            }

            // stbi_load_from_memory returns a malloc'd buffer we own. The
            // LinearImage above copied/converted from it; release the
            // intermediate before returning so it doesn't leak per decode
            // (significant on repeated PNG decodes — see web heap-diag).
            stbi_image_free(imgData);

            auto end = std::chrono::high_resolution_clock::now();
            auto duration = std::chrono::duration_cast<std::chrono::milliseconds>(end - start);

            TRACE("Image decoded successfully in %lld ms (%dx%dx%d)", duration.count(), width, height, channels);

            if (!linearImage->isValid())
            {
                Log("Failed to decode image.");
                delete linearImage;
                return nullptr;
            }

            return reinterpret_cast<TLinearImage *>(linearImage);
#else
            // Stub: the stb decoder is not linked in this
            // build (features.image_decoding: false); Dart's decodeImage
            // throws UnsupportedError before reaching here.
            ERROR("Image_decode: image decoding is disabled in this build (features.image_decoding: false)");
            return nullptr;
#endif
        }

        EMSCRIPTEN_KEEPALIVE TKtx1Bundle *Ktx1Bundle_create(uint8_t *ktxData, size_t length)
        {
#if THERMION_ENABLE_KTX
            auto *bundle = new image::Ktx1Bundle(ktxData, static_cast<uint32_t>(length));
            return reinterpret_cast<TKtx1Bundle *>(bundle);
#else
            ERROR("Ktx1Bundle_create: KTX support is disabled in this build (features.ktx: false)");
            return nullptr;
#endif
        }

        EMSCRIPTEN_KEEPALIVE bool Ktx1Bundle_isCubemap(TKtx1Bundle *tBundle)
        {
#if THERMION_ENABLE_KTX
            auto *bundle = reinterpret_cast<image::Ktx1Bundle *>(tBundle);
            return bundle->isCubemap();
#else
            return false;
#endif
        }

        EMSCRIPTEN_KEEPALIVE void Ktx1Bundle_destroy(
            TKtx1Bundle *tBundle)
        {
#if THERMION_ENABLE_KTX
            auto *bundle = reinterpret_cast<image::Ktx1Bundle *>(tBundle);
            delete bundle;
#endif
        }

        EMSCRIPTEN_KEEPALIVE void Ktx1Bundle_getSphericalHarmonics(TKtx1Bundle *tBundle, float *sphericalHarmonics)
        {
#if THERMION_ENABLE_KTX
            auto *bundle = reinterpret_cast<image::Ktx1Bundle *>(tBundle);
            filament::math::float3 harmonics[9];
            if (sphericalHarmonics)
            {
                bundle->getSphericalHarmonics(harmonics);
                memcpy(sphericalHarmonics, harmonics, 27 * sizeof(float));
            }
#else
            (void)tBundle;
            (void)sphericalHarmonics;
#endif
        }

        EMSCRIPTEN_KEEPALIVE TTexture *Ktx2Reader_createTexture(TEngine *tEngine, uint8_t* data, size_t size) {
#if THERMION_ENABLE_KTX
            THERMION_ENGINE_API_GUARD;
            std::vector<uint8_t> copy(data, data + size);
            auto *engine = reinterpret_cast<filament::Engine *>(tEngine);
            auto reader = new ktxreader::Ktx2Reader(*engine);
            // Ktx2Reader selects the first backend-supported target matching the
            // source transfer function. Keep all four channels on every path.
            using Format = filament::Texture::InternalFormat;
            for (auto format : {
                    Format::RGBA_ASTC_4x4, Format::SRGB8_ALPHA8_ASTC_4x4,
                    Format::RGBA_BPTC_UNORM, Format::SRGB_ALPHA_BPTC_UNORM,
                    Format::ETC2_EAC_RGBA8, Format::ETC2_EAC_SRGBA8,
                    Format::DXT5_RGBA, Format::DXT5_SRGBA,
                    Format::RGBA8, Format::SRGB8_A8}) {
                reader->requestFormat(format);
            }

            Log("Finished requesting KTX2 formats, loading KTX2 data of length %zu bytes", size);
                
            auto *texture = reader->load(copy.data(), size, ktxreader::Ktx2Reader::TransferFunction::sRGB);

            if(!texture) {
                Log("Failed to load with sRGB transfer function");
                texture = reader->load(copy.data(), size, ktxreader::Ktx2Reader::TransferFunction::LINEAR);
                if(!texture) {
                    Log("Failed to load with LINEAR transfer function");
                }
            }

            delete reader;
            return reinterpret_cast<TTexture *>(texture);
#else
            (void)tEngine; (void)data; (void)size;
            ERROR("Ktx2Reader_createTexture: KTX support is disabled in this build (features.ktx: false)");
            return nullptr;
#endif

        }

        EMSCRIPTEN_KEEPALIVE TTexture *Ktx1Reader_createTexture(
            TEngine *tEngine,
            TKtx1Bundle *tBundle,
            uint32_t requestId,
            VoidCallback onTextureUploadComplete)
        {
#if THERMION_ENABLE_KTX
            THERMION_ENGINE_API_GUARD;

            auto engine = reinterpret_cast<filament::Engine *>(tEngine);

            auto *bundle = reinterpret_cast<image::Ktx1Bundle *>(tBundle);

            std::vector<void *> *callbackData = new std::vector<void *>{
                reinterpret_cast<void *>(onTextureUploadComplete),
                reinterpret_cast<void *>(requestId)};

            auto *texture =
                ktxreader::Ktx1Reader::createTexture(
                    engine, *bundle, false, [](void *userdata)
                    {
                        std::vector<void*>* vec = (std::vector<void*>*)userdata;
                        
                        void *callbackPtr = vec->at(0);
                        uintptr_t requestId = (uintptr_t)vec->at(1);

                        delete vec;
                        
                        if (callbackPtr)
                        {
                            auto callback = ((VoidCallback)callbackPtr);
                            thermion::deferDartCallback([callback, requestId] { callback(requestId); });
                        } },
                    (void *)callbackData);
            return reinterpret_cast<TTexture *>(texture);
#else
            // Stub (features.ktx: false). Dart's KTX guard throws before this
            // is reached, but a raw caller hands over borrowed bundle memory
            // and waits for onTextureUploadComplete to release it, so a stub
            // that never fires the callback would leave it hanging (the
            // GltfResourceLoader_addResourceData stub invokes onRelease for
            // the same reason).
            (void)tEngine; (void)tBundle;
            ERROR("Ktx1Reader_createTexture: KTX support is disabled in this build (features.ktx: false)");
            if (onTextureUploadComplete) {
                onTextureUploadComplete(requestId);
            }
            return nullptr;
#endif
        }

        EMSCRIPTEN_KEEPALIVE float *Image_getBytes(TLinearImage *tLinearImage)
        {
            auto *linearImage = reinterpret_cast<::image::LinearImage *>(tLinearImage);
            return linearImage->getPixelRef();
        }

        EMSCRIPTEN_KEEPALIVE uint32_t Image_getWidth(TLinearImage *tLinearImage)
        {
            auto *linearImage = reinterpret_cast<::image::LinearImage *>(tLinearImage);
            return linearImage->getWidth();
        }
        EMSCRIPTEN_KEEPALIVE uint32_t Image_getHeight(TLinearImage *tLinearImage)
        {
            auto *linearImage = reinterpret_cast<::image::LinearImage *>(tLinearImage);
            return linearImage->getHeight();
        }
        EMSCRIPTEN_KEEPALIVE uint32_t Image_getChannels(TLinearImage *tLinearImage)
        {
            auto *linearImage = reinterpret_cast<::image::LinearImage *>(tLinearImage);
            return linearImage->getChannels();
        }

        EMSCRIPTEN_KEEPALIVE void Image_destroy(TLinearImage *tLinearImage)
        {
            auto *linearImage = reinterpret_cast<::image::LinearImage *>(tLinearImage);
            delete linearImage;
        }

        ::filament::Texture::InternalFormat convertToFilamentFormat(TTextureFormat tFormat)
        {
            switch (tFormat)
            {
            // 8-bits per element
            case TEXTUREFORMAT_R8:
                return ::filament::Texture::InternalFormat::R8;
            case TEXTUREFORMAT_R8_SNORM:
                return ::filament::Texture::InternalFormat::R8_SNORM;
            case TEXTUREFORMAT_R8UI:
                return ::filament::Texture::InternalFormat::R8UI;
            case TEXTUREFORMAT_R8I:
                return ::filament::Texture::InternalFormat::R8I;
            case TEXTUREFORMAT_STENCIL8:
                return ::filament::Texture::InternalFormat::STENCIL8;

            // 16-bits per element
            case TEXTUREFORMAT_R16F:
                return ::filament::Texture::InternalFormat::R16F;
            case TEXTUREFORMAT_R16UI:
                return ::filament::Texture::InternalFormat::R16UI;
            case TEXTUREFORMAT_R16I:
                return ::filament::Texture::InternalFormat::R16I;
            case TEXTUREFORMAT_RG8:
                return ::filament::Texture::InternalFormat::RG8;
            case TEXTUREFORMAT_RG8_SNORM:
                return ::filament::Texture::InternalFormat::RG8_SNORM;
            case TEXTUREFORMAT_RG8UI:
                return ::filament::Texture::InternalFormat::RG8UI;
            case TEXTUREFORMAT_RG8I:
                return ::filament::Texture::InternalFormat::RG8I;
            case TEXTUREFORMAT_RGB565:
                return ::filament::Texture::InternalFormat::RGB565;
            case TEXTUREFORMAT_RGB9_E5:
                return ::filament::Texture::InternalFormat::RGB9_E5;
            case TEXTUREFORMAT_RGB5_A1:
                return ::filament::Texture::InternalFormat::RGB5_A1;
            case TEXTUREFORMAT_RGBA4:
                return ::filament::Texture::InternalFormat::RGBA4;
            case TEXTUREFORMAT_DEPTH16:
                return ::filament::Texture::InternalFormat::DEPTH16;

            // 24-bits per element
            case TEXTUREFORMAT_RGB8:
                return ::filament::Texture::InternalFormat::RGB8;
            case TEXTUREFORMAT_SRGB8:
                return ::filament::Texture::InternalFormat::SRGB8;
            case TEXTUREFORMAT_RGB8_SNORM:
                return ::filament::Texture::InternalFormat::RGB8_SNORM;
            case TEXTUREFORMAT_RGB8UI:
                return ::filament::Texture::InternalFormat::RGB8UI;
            case TEXTUREFORMAT_RGB8I:
                return ::filament::Texture::InternalFormat::RGB8I;
            case TEXTUREFORMAT_DEPTH24:
                return ::filament::Texture::InternalFormat::DEPTH24;

            // 32-bits per element
            case TEXTUREFORMAT_R32F:
                return ::filament::Texture::InternalFormat::R32F;
            case TEXTUREFORMAT_R32UI:
                return ::filament::Texture::InternalFormat::R32UI;
            case TEXTUREFORMAT_R32I:
                return ::filament::Texture::InternalFormat::R32I;
            case TEXTUREFORMAT_RG16F:
                return ::filament::Texture::InternalFormat::RG16F;
            case TEXTUREFORMAT_RG16UI:
                return ::filament::Texture::InternalFormat::RG16UI;
            case TEXTUREFORMAT_RG16I:
                return ::filament::Texture::InternalFormat::RG16I;
            case TEXTUREFORMAT_R11F_G11F_B10F:
                return ::filament::Texture::InternalFormat::R11F_G11F_B10F;
            case TEXTUREFORMAT_RGBA8:
                return ::filament::Texture::InternalFormat::RGBA8;
            case TEXTUREFORMAT_SRGB8_A8:
                return ::filament::Texture::InternalFormat::SRGB8_A8;
            case TEXTUREFORMAT_RGBA8_SNORM:
                return ::filament::Texture::InternalFormat::RGBA8_SNORM;
            case TEXTUREFORMAT_UNUSED:
                return ::filament::Texture::InternalFormat::UNUSED;
            case TEXTUREFORMAT_RGB10_A2:
                return ::filament::Texture::InternalFormat::RGB10_A2;
            case TEXTUREFORMAT_RGBA8UI:
                return ::filament::Texture::InternalFormat::RGBA8UI;
            case TEXTUREFORMAT_RGBA8I:
                return ::filament::Texture::InternalFormat::RGBA8I;
            case TEXTUREFORMAT_DEPTH32F:
                return ::filament::Texture::InternalFormat::DEPTH32F;
            case TEXTUREFORMAT_DEPTH24_STENCIL8:
                return ::filament::Texture::InternalFormat::DEPTH24_STENCIL8;
            case TEXTUREFORMAT_DEPTH32F_STENCIL8:
                return ::filament::Texture::InternalFormat::DEPTH32F_STENCIL8;

            // 48-bits per element
            case TEXTUREFORMAT_RGB16F:
                return ::filament::Texture::InternalFormat::RGB16F;
            case TEXTUREFORMAT_RGB16UI:
                return ::filament::Texture::InternalFormat::RGB16UI;
            case TEXTUREFORMAT_RGB16I:
                return ::filament::Texture::InternalFormat::RGB16I;

            // 64-bits per element
            case TEXTUREFORMAT_RG32F:
                return ::filament::Texture::InternalFormat::RG32F;
            case TEXTUREFORMAT_RG32UI:
                return ::filament::Texture::InternalFormat::RG32UI;
            case TEXTUREFORMAT_RG32I:
                return ::filament::Texture::InternalFormat::RG32I;
            case TEXTUREFORMAT_RGBA16F:
                return ::filament::Texture::InternalFormat::RGBA16F;
            case TEXTUREFORMAT_RGBA16UI:
                return ::filament::Texture::InternalFormat::RGBA16UI;
            case TEXTUREFORMAT_RGBA16I:
                return ::filament::Texture::InternalFormat::RGBA16I;

            // 96-bits per element
            case TEXTUREFORMAT_RGB32F:
                return ::filament::Texture::InternalFormat::RGB32F;
            case TEXTUREFORMAT_RGB32UI:
                return ::filament::Texture::InternalFormat::RGB32UI;
            case TEXTUREFORMAT_RGB32I:
                return ::filament::Texture::InternalFormat::RGB32I;

            // 128-bits per element
            case TEXTUREFORMAT_RGBA32F:
                return ::filament::Texture::InternalFormat::RGBA32F;
            case TEXTUREFORMAT_RGBA32UI:
                return ::filament::Texture::InternalFormat::RGBA32UI;
            case TEXTUREFORMAT_RGBA32I:
                return ::filament::Texture::InternalFormat::RGBA32I;

            // Compressed formats
            case TEXTUREFORMAT_EAC_R11:
                return ::filament::Texture::InternalFormat::EAC_R11;
            case TEXTUREFORMAT_EAC_R11_SIGNED:
                return ::filament::Texture::InternalFormat::EAC_R11_SIGNED;
            case TEXTUREFORMAT_EAC_RG11:
                return ::filament::Texture::InternalFormat::EAC_RG11;
            case TEXTUREFORMAT_EAC_RG11_SIGNED:
                return ::filament::Texture::InternalFormat::EAC_RG11_SIGNED;
            case TEXTUREFORMAT_ETC2_RGB8:
                return ::filament::Texture::InternalFormat::ETC2_RGB8;
            case TEXTUREFORMAT_ETC2_SRGB8:
                return ::filament::Texture::InternalFormat::ETC2_SRGB8;
            case TEXTUREFORMAT_ETC2_RGB8_A1:
                return ::filament::Texture::InternalFormat::ETC2_RGB8_A1;
            case TEXTUREFORMAT_ETC2_SRGB8_A1:
                return ::filament::Texture::InternalFormat::ETC2_SRGB8_A1;
            case TEXTUREFORMAT_ETC2_EAC_RGBA8:
                return ::filament::Texture::InternalFormat::ETC2_EAC_RGBA8;
            case TEXTUREFORMAT_ETC2_EAC_SRGBA8:
                return ::filament::Texture::InternalFormat::ETC2_EAC_SRGBA8;

            // DXT formats
            case TEXTUREFORMAT_DXT1_RGB:
                return ::filament::Texture::InternalFormat::DXT1_RGB;
            case TEXTUREFORMAT_DXT1_RGBA:
                return ::filament::Texture::InternalFormat::DXT1_RGBA;
            case TEXTUREFORMAT_DXT3_RGBA:
                return ::filament::Texture::InternalFormat::DXT3_RGBA;
            case TEXTUREFORMAT_DXT5_RGBA:
                return ::filament::Texture::InternalFormat::DXT5_RGBA;
            case TEXTUREFORMAT_DXT1_SRGB:
                return ::filament::Texture::InternalFormat::DXT1_SRGB;
            case TEXTUREFORMAT_DXT1_SRGBA:
                return ::filament::Texture::InternalFormat::DXT1_SRGBA;
            case TEXTUREFORMAT_DXT3_SRGBA:
                return ::filament::Texture::InternalFormat::DXT3_SRGBA;
            case TEXTUREFORMAT_DXT5_SRGBA:
                return ::filament::Texture::InternalFormat::DXT5_SRGBA;

            // ASTC formats
            case TEXTUREFORMAT_RGBA_ASTC_4x4:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_4x4;
            case TEXTUREFORMAT_RGBA_ASTC_5x4:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_5x4;
            case TEXTUREFORMAT_RGBA_ASTC_5x5:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_5x5;
            case TEXTUREFORMAT_RGBA_ASTC_6x5:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_6x5;
            case TEXTUREFORMAT_RGBA_ASTC_6x6:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_6x6;
            case TEXTUREFORMAT_RGBA_ASTC_8x5:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_8x5;
            case TEXTUREFORMAT_RGBA_ASTC_8x6:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_8x6;
            case TEXTUREFORMAT_RGBA_ASTC_8x8:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_8x8;
            case TEXTUREFORMAT_RGBA_ASTC_10x5:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_10x5;
            case TEXTUREFORMAT_RGBA_ASTC_10x6:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_10x6;
            case TEXTUREFORMAT_RGBA_ASTC_10x8:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_10x8;
            case TEXTUREFORMAT_RGBA_ASTC_10x10:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_10x10;
            case TEXTUREFORMAT_RGBA_ASTC_12x10:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_12x10;
            case TEXTUREFORMAT_RGBA_ASTC_12x12:
                return ::filament::Texture::InternalFormat::RGBA_ASTC_12x12;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_4x4:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_4x4;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_5x4:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_5x4;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_5x5:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_5x5;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_6x5:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_6x5;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_6x6:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_6x6;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_8x5:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_8x5;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_8x6:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_8x6;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_8x8:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_8x8;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_10x5:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_10x5;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_10x6:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_10x6;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_10x8:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_10x8;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_10x10:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_10x10;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_12x10:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_12x10;
            case TEXTUREFORMAT_SRGB8_ALPHA8_ASTC_12x12:
                return ::filament::Texture::InternalFormat::SRGB8_ALPHA8_ASTC_12x12;

            // RGTC formats
            case TEXTUREFORMAT_RED_RGTC1:
                return ::filament::Texture::InternalFormat::RED_RGTC1;
            case TEXTUREFORMAT_SIGNED_RED_RGTC1:
                return ::filament::Texture::InternalFormat::SIGNED_RED_RGTC1;
            case TEXTUREFORMAT_RED_GREEN_RGTC2:
                return ::filament::Texture::InternalFormat::RED_GREEN_RGTC2;
            case TEXTUREFORMAT_SIGNED_RED_GREEN_RGTC2:
                return ::filament::Texture::InternalFormat::SIGNED_RED_GREEN_RGTC2;

            // BPTC formats
            case TEXTUREFORMAT_RGB_BPTC_SIGNED_FLOAT:
                return ::filament::Texture::InternalFormat::RGB_BPTC_SIGNED_FLOAT;
            case TEXTUREFORMAT_RGB_BPTC_UNSIGNED_FLOAT:
                return ::filament::Texture::InternalFormat::RGB_BPTC_UNSIGNED_FLOAT;
            case TEXTUREFORMAT_RGBA_BPTC_UNORM:
                return ::filament::Texture::InternalFormat::RGBA_BPTC_UNORM;
            case TEXTUREFORMAT_SRGB_ALPHA_BPTC_UNORM:
                return ::filament::Texture::InternalFormat::SRGB_ALPHA_BPTC_UNORM;

            // 16-bit normalized formats
            case TEXTUREFORMAT_R16:
                return ::filament::Texture::InternalFormat::R16;
            case TEXTUREFORMAT_R16_SNORM:
                return ::filament::Texture::InternalFormat::R16_SNORM;
            case TEXTUREFORMAT_RG16:
                return ::filament::Texture::InternalFormat::RG16;
            case TEXTUREFORMAT_RG16_SNORM:
                return ::filament::Texture::InternalFormat::RG16_SNORM;
            case TEXTUREFORMAT_RGB16:
                return ::filament::Texture::InternalFormat::RGB16;
            case TEXTUREFORMAT_RGB16_SNORM:
                return ::filament::Texture::InternalFormat::RGB16_SNORM;
            case TEXTUREFORMAT_RGBA16:
                return ::filament::Texture::InternalFormat::RGBA16;
            case TEXTUREFORMAT_RGBA16_SNORM:
                return ::filament::Texture::InternalFormat::RGBA16_SNORM;

            default:
                // Fallback to a common format if an unknown format is provided
                return ::filament::Texture::InternalFormat::RGBA8;
            }
        }

        EMSCRIPTEN_KEEPALIVE bool Texture_isFormatSupported(TEngine *tEngine, TTextureFormat format)
        {
            THERMION_ENGINE_API_GUARD;
            auto *engine = reinterpret_cast<filament::Engine *>(tEngine);
            return filament::Texture::isTextureFormatSupported(*engine, convertToFilamentFormat(format));
        }

        EMSCRIPTEN_KEEPALIVE TTexture *Texture_build(
            TEngine *tEngine,
            uint32_t width,
            uint32_t height,
            uint32_t depth,
            uint8_t levels,
            uint16_t tUsage,
            intptr_t import,
            TTextureSamplerType tSamplerType,
            TTextureFormat tFormat)
        {
            THERMION_ENGINE_API_GUARD;
            TRACE("Creating texture %dx%d (depth %d), sampler type %d, format %d tUsage %d, %d levels", width, height, depth, static_cast<int>(tSamplerType), static_cast<int>(tFormat), tUsage, levels);
            auto *engine = reinterpret_cast<::filament::Engine *>(tEngine);
            auto format = convertToFilamentFormat(tFormat);
            auto samplerType = static_cast<::filament::Texture::Sampler>(static_cast<int>(tSamplerType));
            auto usage = static_cast<TextureUsage>(tUsage);

            auto builder = ::filament::Texture::Builder()
                               .width(width)
                               .height(height)
                               .depth(depth)
                               .levels(levels)
                               .sampler(samplerType)
                               .format(format)
                               .usage(usage);
            if (import == -1)
            {
                Log("Building external texture");
                builder.external();
            }
            else if (import)
            {
                Log("Importing texture with handle : %d", import);
                builder.import(import);
            }
            auto *texture = builder
                                .build(*engine);
            if (texture)
            {
                TRACE("Texture successfully created with %d levels", texture->getLevels());
            }
            else
            {
                Log("Error: failed to created texture");
            }

            return reinterpret_cast<TTexture *>(texture);
        }

        EMSCRIPTEN_KEEPALIVE void Texture_setExternalImage(TEngine *tEngine, TTexture *tTexture, void *externalImage)
        {
            THERMION_ENGINE_API_GUARD;
            auto *engine = reinterpret_cast<filament::Engine *>(tEngine);
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            auto *extImg = static_cast<filament::backend::Platform::ExternalImage *>(externalImage);
            auto handle = filament::backend::Platform::ExternalImageHandle(extImg);
            texture->setExternalImage(*engine, std::move(handle));
        }

        EMSCRIPTEN_KEEPALIVE size_t Texture_getLevels(TTexture *tTexture)
        {
            THERMION_ENGINE_API_GUARD;
            auto texture = reinterpret_cast<filament::Texture *>(tTexture);
            return texture->getLevels();
        }

        EMSCRIPTEN_KEEPALIVE bool Texture_loadImage(TEngine *tEngine, TTexture *tTexture, TLinearImage *tImage, TPixelDataFormat tBufferFormat, TPixelDataType tPixelDataType, int level)
        {
            THERMION_ENGINE_API_GUARD;
            auto engine = reinterpret_cast<filament::Engine *>(tEngine);
            auto image = reinterpret_cast<::image::LinearImage *>(tImage);
            auto texture = reinterpret_cast<filament::Texture *>(tTexture);
            auto bufferFormat = static_cast<PixelBufferDescriptor::PixelDataFormat>(static_cast<int>(tBufferFormat));
            auto pixelDataType = static_cast<PixelBufferDescriptor::PixelDataType>(static_cast<int>(tPixelDataType));

            uint32_t w = image->getWidth();
            uint32_t h = image->getHeight();
            uint32_t channels = image->getChannels();

            size_t size;
            switch (bufferFormat)
            {
            case PixelBufferDescriptor::PixelDataFormat::RGB:
            case PixelBufferDescriptor::PixelDataFormat::RGBA:
                size = w * h * channels * sizeof(float);
                break;
            case PixelBufferDescriptor::PixelDataFormat::RGB_INTEGER:
            case PixelBufferDescriptor::PixelDataFormat::RGBA_INTEGER:
                size = w * h * channels * sizeof(uint8_t);
                break;
            default:
                Log("Unsupported buffer format type : %d", bufferFormat);
                return false;
            }

            TRACE("Loading image from dimensions %d x %d, channels %d, size %d, buffer format %d and pixel data type %d", w, h, channels, size, bufferFormat, pixelDataType);

            // LinearImage stores floats, so an 8-bit (UBYTE) upload - e.g.
            // decodeToTexture() into an RGBA8/SRGB8_A8 texture - needs a
            // packed byte copy. Values are interpreted as the shader should
            // sample them: for sRGB-format textures, RGB is encoded to sRGB so
            // the GPU's sRGB decode recovers the LinearImage value, and alpha
            // stays linear. Integer formats store the raw value.
            const bool isIntegerFormat =
                bufferFormat == PixelBufferDescriptor::PixelDataFormat::RGB_INTEGER ||
                bufferFormat == PixelBufferDescriptor::PixelDataFormat::RGBA_INTEGER;
            if (pixelDataType == PixelBufferDescriptor::PixelDataType::UBYTE)
            {
                const size_t uploadChannels =
                    (bufferFormat == PixelBufferDescriptor::PixelDataFormat::RGB ||
                     bufferFormat == PixelBufferDescriptor::PixelDataFormat::RGB_INTEGER) ? 3 : 4;
                if (channels != uploadChannels)
                {
                    Log("Image channel count %d does not match buffer format %d", channels, bufferFormat);
                    return false;
                }
                auto internalFormat = texture->getFormat();
                const bool encodeSrgb = !isIntegerFormat &&
                    (internalFormat == ::filament::Texture::InternalFormat::SRGB8 ||
                     internalFormat == ::filament::Texture::InternalFormat::SRGB8_A8);

                const size_t byteCount = static_cast<size_t>(w) * h * uploadChannels;
                auto *bytes = new uint8_t[byteCount];
                const float *src = image->getPixelRef();
                for (size_t i = 0; i < byteCount; i++)
                {
                    const size_t channel = i % uploadChannels;
                    float value = src[i];
                    if (encodeSrgb && channel < 3)
                    {
                        value = ::image::linearToSRGB(filament::math::saturate(value));
                    }
                    bytes[i] = static_cast<uint8_t>(filament::math::saturate(value) * 255.0f + 0.5f);
                }

                filament::Texture::PixelBufferDescriptor buffer(
                    bytes,
                    byteCount,
                    bufferFormat,
                    pixelDataType,
                    1, // alignment
                    0, // left
                    0, // top
                    0, // stride
                    [](void *, size_t, void *user)
                    {
                        delete[] static_cast<uint8_t *>(user);
                    },
                    bytes);

                texture->setImage(*engine, level, std::move(buffer));
                return true;
            }

            // PixelBufferDescriptor retains the pixel pointer until the
            // backend has consumed the upload. Keep a shallow LinearImage
            // copy alive for that period; LinearImage copies share ownership
            // of their underlying pixel allocation.
            auto *retainedImage = new ::image::LinearImage(*image);
            filament::Texture::PixelBufferDescriptor buffer(
                retainedImage->getPixelRef(),
                size,
                bufferFormat,
                pixelDataType,
                1, // alignment
                0, // left
                0, // top
                0, // stride
                [](void *, size_t, void *user)
                {
                    delete static_cast<::image::LinearImage *>(user);
                },
                retainedImage);

            texture->setImage(*engine, level, std::move(buffer));
            return true;
        }

        EMSCRIPTEN_KEEPALIVE bool Texture_setImage(
            TEngine *tEngine,
            TTexture *tTexture,
            uint32_t level,
            uint8_t *data,
            size_t size,
            uint32_t x_offset,
            uint32_t y_offset,
            uint32_t z_offset,
            uint32_t width,
            uint32_t height,
            uint32_t depth,
            uint32_t tBufferFormat,
            uint32_t tPixelDataType,
            void (*onRelease)(void *, size_t, void *),
            void *userData)
        {
            THERMION_ENGINE_API_GUARD;
            auto engine = reinterpret_cast<filament::Engine *>(tEngine);

            auto texture = reinterpret_cast<filament::Texture *>(tTexture);
            auto bufferFormat = static_cast<PixelBufferDescriptor::PixelDataFormat>(tBufferFormat);
            auto pixelDataType = static_cast<PixelBufferDescriptor::PixelDataType>(tPixelDataType);
            TRACE("Setting texture image for level %d, offset %dx%dx%d, depth %d", level, x_offset, y_offset, z_offset, depth);

            filament::Texture::PixelBufferDescriptor pbd(
                data,
                size,
                bufferFormat,
                pixelDataType,
                1, // alignment
                0, // left
                0, // top
                0, // stride
                onRelease,
                userData);

            texture->setImage(
                *engine,
                level,
                x_offset,
                y_offset,
                z_offset,
                width,
                height,
                depth,
                std::move(pbd));

            return true;
        }

        EMSCRIPTEN_KEEPALIVE bool Texture_setMipChain(
            TEngine *tEngine,
            TTexture *tTexture,
            const TMipLevel *levels,
            uint32_t levelCount,
            void (*onRelease)(void *, size_t, void *),
            void *userData)
        {
            THERMION_ENGINE_API_GUARD;
            auto engine = reinterpret_cast<filament::Engine *>(tEngine);
            auto texture = reinterpret_cast<filament::Texture *>(tTexture);

            if (!levels || levelCount == 0 || levelCount > texture->getLevels())
            {
                ERROR("Texture_setMipChain: cannot upload %u levels into a texture with %zu levels",
                      levelCount, texture->getLevels());
                return false;
            }

            // Validate the whole chain before uploading anything, so a bad
            // level cannot leave the texture partially updated. Filament only
            // checks these in debug builds; a release build would read past
            // the caller's buffer instead.
            for (uint32_t level = 0; level < levelCount; level++)
            {
                const TMipLevel &mip = levels[level];
                if (!mip.data || mip.width == 0 || mip.height == 0 || mip.depth == 0 ||
                    mip.width > texture->getWidth(level) ||
                    mip.height > texture->getHeight(level) ||
                    mip.depth > texture->getDepth(level))
                {
                    ERROR("Texture_setMipChain: level %u region %ux%ux%u does not fit texture level %ux%ux%u",
                          level, mip.width, mip.height, mip.depth,
                          (uint32_t)texture->getWidth(level), (uint32_t)texture->getHeight(level),
                          (uint32_t)texture->getDepth(level));
                    return false;
                }

                // The caller's byte count must cover the whole level, using
                // Filament's own size computation with exactly the descriptor
                // geometry the upload loop below constructs (tightly packed:
                // stride 0 means width, alignment 1, no left/top offset).
                // Without this a short buffer in a later level would pass
                // validation, earlier levels would already be submitted, and
                // Filament would read past the caller's buffer.
                // computeTextureDataSize covers one slice, so multiply by
                // depth for 3D/array levels. The COMPRESSED pseudo-type is
                // not an unpacked upload: computeTextureDataSize yields 0 for
                // it, so reject it explicitly instead of trusting that 0.
                if (mip.type == PIXELDATATYPE_COMPRESSED)
                {
                    ERROR("Texture_setMipChain: level %u uses compressed pixel data, which setMipChain does not support",
                          level);
                    return false;
                }
                auto bufferFormat = static_cast<filament::Texture::Format>(mip.format);
                auto pixelDataType = static_cast<filament::Texture::Type>(mip.type);
                size_t required = filament::Texture::computeTextureDataSize(
                                      bufferFormat, pixelDataType, mip.width, mip.height, 1) *
                                  mip.depth;
                if (mip.size < required)
                {
                    ERROR("Texture_setMipChain: level %u buffer is %u bytes, needs %zu for %ux%ux%u",
                          level, mip.size, required, mip.width, mip.height, mip.depth);
                    return false;
                }
            }

            for (uint32_t level = 0; level < levelCount; level++)
            {
                const TMipLevel &mip = levels[level];
                auto bufferFormat = static_cast<PixelBufferDescriptor::PixelDataFormat>(mip.format);
                auto pixelDataType = static_cast<PixelBufferDescriptor::PixelDataType>(mip.type);

                filament::Texture::PixelBufferDescriptor pbd(
                    const_cast<uint8_t *>(mip.data),
                    mip.size,
                    bufferFormat,
                    pixelDataType,
                    1, // alignment
                    0, // left
                    0, // top
                    0, // stride
                    onRelease,
                    userData);

                texture->setImage(
                    *engine,
                    level,
                    0,
                    0,
                    0,
                    mip.width,
                    mip.height,
                    mip.depth,
                    std::move(pbd));
            }

            return true;
        }

        EMSCRIPTEN_KEEPALIVE uint32_t Texture_getWidth(TTexture *tTexture, uint32_t level)
        {
            THERMION_ENGINE_API_GUARD;
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            return texture->getWidth();
        }

        EMSCRIPTEN_KEEPALIVE uint32_t Texture_getHeight(TTexture *tTexture, uint32_t level)
        {
            THERMION_ENGINE_API_GUARD;
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            return texture->getHeight();
        }

        EMSCRIPTEN_KEEPALIVE uint32_t Texture_getDepth(TTexture *tTexture, uint32_t level)
        {
            THERMION_ENGINE_API_GUARD;
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            return texture->getDepth();
        }

        EMSCRIPTEN_KEEPALIVE TTextureFormat Texture_getFormat(TTexture *tTexture)
        {
            THERMION_ENGINE_API_GUARD;
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            return static_cast<TTextureFormat>(texture->getFormat());
        }

        EMSCRIPTEN_KEEPALIVE void Texture_generateMipMaps(TTexture *tTexture, TEngine *tEngine)
        {
            THERMION_ENGINE_API_GUARD;
            auto *texture = reinterpret_cast<filament::Texture *>(tTexture);
            auto *engine = reinterpret_cast<filament::Engine *>(tEngine);
            texture->generateMipmaps(*engine);
        }

        EMSCRIPTEN_KEEPALIVE TLinearImage *Image_createEmpty(uint32_t width, uint32_t height, uint32_t channel)
        {
            auto *image = new ::image::LinearImage(width, height, channel);
            return reinterpret_cast<TLinearImage *>(image);
        }

        EMSCRIPTEN_KEEPALIVE TTextureSampler *TextureSampler_create()
        {
            auto *sampler = new filament::TextureSampler();
            return reinterpret_cast<TTextureSampler *>(sampler);
        }

        EMSCRIPTEN_KEEPALIVE TTextureSampler *TextureSampler_createWithFiltering(
            TSamplerMinFilter minFilter,
            TSamplerMagFilter magFilter,
            TSamplerWrapMode wrapS,
            TSamplerWrapMode wrapT,
            TSamplerWrapMode wrapR)
        {

            filament::TextureSampler::MinFilter min = static_cast<filament::TextureSampler::MinFilter>(minFilter);
            filament::TextureSampler::MagFilter mag = static_cast<filament::TextureSampler::MagFilter>(magFilter);
            filament::TextureSampler::WrapMode s = static_cast<filament::TextureSampler::WrapMode>(wrapS);
            filament::TextureSampler::WrapMode t = static_cast<filament::TextureSampler::WrapMode>(wrapT);
            filament::TextureSampler::WrapMode r = static_cast<filament::TextureSampler::WrapMode>(wrapR);

            auto *sampler = new filament::TextureSampler(min, mag, s, t, r);
            return reinterpret_cast<TTextureSampler *>(sampler);
        }

        EMSCRIPTEN_KEEPALIVE TTextureSampler *TextureSampler_createWithComparison(
            TSamplerCompareMode compareMode,
            TSamplerCompareFunc compareFunc)
        {

            if (compareMode == COMPARE_MODE_NONE)
            {
                TRACE("COMPARE MODE NONE");
            }
            else if (compareMode == COMPARE_MODE_COMPARE_TO_TEXTURE)
            {
                TRACE("COMPARE MODE COMPARE TO TEXTURE");
            }
            else
            {
                TRACE("UNKNWON COMPARE MODE");
            }

            filament::TextureSampler::CompareMode mode = static_cast<filament::TextureSampler::CompareMode>(static_cast<int>(compareMode));
            filament::TextureSampler::CompareFunc func = static_cast<filament::TextureSampler::CompareFunc>(static_cast<int>(compareFunc));

            TRACE("Creating texture sampler with compare mode %d and compare func %d");

            auto *sampler = new filament::TextureSampler(mode, func);
            return reinterpret_cast<TTextureSampler *>(sampler);
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setMinFilter(
            TTextureSampler *sampler,
            TSamplerMinFilter filter)
        {
            auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
            textureSampler->setMinFilter(static_cast<filament::TextureSampler::MinFilter>(filter));
            TRACE("Set TextureSampler min filter to %d", filter);
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setAnisotropy(
            TTextureSampler *sampler,
            double anisotropy)
        {
            auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
            textureSampler->setAnisotropy(static_cast<float>(anisotropy));
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setMagFilter(
            TTextureSampler *sampler,
            TSamplerMagFilter filter)
        {

            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                textureSampler->setMagFilter(static_cast<filament::TextureSampler::MagFilter>(filter));
            }
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setWrapModeS(
            TTextureSampler *sampler,
            TSamplerWrapMode mode)
        {

            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                textureSampler->setWrapModeS(static_cast<filament::TextureSampler::WrapMode>(mode));
            }
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setWrapModeT(
            TTextureSampler *sampler,
            TSamplerWrapMode mode)
        {

            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                textureSampler->setWrapModeT(static_cast<filament::TextureSampler::WrapMode>(mode));
            }
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setWrapModeR(
            TTextureSampler *sampler,
            TSamplerWrapMode mode)
        {

            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                textureSampler->setWrapModeR(static_cast<filament::TextureSampler::WrapMode>(mode));
            }
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_setCompareMode(
            TTextureSampler *sampler,
            TSamplerCompareMode mode,
            TSamplerCompareFunc func)
        {

            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                textureSampler->setCompareMode(
                    static_cast<filament::TextureSampler::CompareMode>(mode),
                    static_cast<filament::TextureSampler::CompareFunc>(func));
            }
        }

        EMSCRIPTEN_KEEPALIVE void TextureSampler_destroy(TTextureSampler *sampler)
        {
            if (sampler)
            {
                auto *textureSampler = reinterpret_cast<filament::TextureSampler *>(sampler);
                delete textureSampler;
            }
        }

        EMSCRIPTEN_KEEPALIVE TTexture *RenderTarget_getColorTexture(TRenderTarget *tRenderTarget)
        {
            THERMION_ENGINE_API_GUARD;
            auto renderTarget = reinterpret_cast<filament::RenderTarget *>(tRenderTarget);
            auto texture = renderTarget->getTexture(filament::RenderTarget::AttachmentPoint::COLOR0);
            return reinterpret_cast<TTexture *>(texture);
        }

        EMSCRIPTEN_KEEPALIVE TTexture *RenderTarget_getDepthTexture(TRenderTarget *tRenderTarget)
        {
            THERMION_ENGINE_API_GUARD;
            auto renderTarget = reinterpret_cast<filament::RenderTarget *>(tRenderTarget);
            auto texture = renderTarget->getTexture(filament::RenderTarget::AttachmentPoint::DEPTH);
            return reinterpret_cast<TTexture *>(texture);
        }

#ifdef __cplusplus
    }
}
#endif
