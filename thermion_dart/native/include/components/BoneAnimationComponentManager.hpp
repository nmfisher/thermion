#pragma once

#include <filament/Engine.h>
#include <filament/RenderableManager.h>
#include <filament/Renderer.h>
#include <filament/Scene.h>
#include <filament/Texture.h>
#include <filament/TransformManager.h>

#include <math/vec3.h>
#include <math/vec4.h>
#include <math/mat3.h>
#include <math/norm.h>

#include <utils/SingleInstanceComponentManager.h>

#include "Log.hpp"
#include "MathUtils.hpp"
#include "scene/AnimationComponentBase.hpp"
#include "scene/SceneAsset.hpp"

namespace thermion
{
    using namespace filament;
    using namespace utils;

    struct BoneAnimation : AnimationComponentBase {
        int lengthInFrames;
        size_t boneIndex;
        size_t skinIndex = 0;
        float frameLengthInMs = 0;
        std::vector<math::mat4f> frameData;
        float fadeOutInSecs = 0;
        float fadeInInSecs = 0;
        float maxDelta = 1.0f;
    };

    /// @brief 
    ///
    ///
    struct BoneAnimationComponent 
    {
        // The animated asset. Only the gltfio-free SceneAsset skin interface
        // (getEntity/getBones/updateBoneMatrices) is used.
        SceneAsset *target;
        std::vector<BoneAnimation> animations;
        bool skinUpdated = false;
    };
    
    class BoneAnimationComponentManager : public utils::SingleInstanceComponentManager<BoneAnimationComponent> {
        public:
            BoneAnimationComponentManager(
                utils::EntityManager &em,
                filament::TransformManager &transformManager,
                filament::RenderableManager &renderableManager) :
                    utils::SingleInstanceComponentManager<BoneAnimationComponent>(em, "BoneAnimationComponentManager"),
                    mTransformManager(transformManager), mRenderableManager(renderableManager) {};
            ~BoneAnimationComponentManager() {};
            
            bool updatedSkin(utils::Entity entity) {
                return hasComponent(entity) && elementAt<0>(getInstance(entity)).skinUpdated;
            }

            void addAnimationComponent(SceneAsset *target);
            void removeAnimationComponent(SceneAsset *target);
            void update(uint64_t frameTimeInNanos); 

            // Skin uploads (updateBoneMatrices calls) issued by the last update().
            uint32_t skinUploadsLastUpdate() const { return mSkinUploads; }

        private:
            uint32_t mSkinUploads = 0;
            filament::TransformManager &mTransformManager;
            filament::RenderableManager &mRenderableManager;
    };

   

}
