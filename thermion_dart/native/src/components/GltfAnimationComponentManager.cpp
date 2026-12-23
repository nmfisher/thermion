#include "ThermionFeatures.h"

// gltfio-backed class, reachable only through the glTF entry points that
// THERMION_ENABLE_GLTF=0 compiles to stubs: compiled out of
// `features.gltf: false` builds so no gltfio symbol is referenced there.
#if THERMION_ENABLE_GLTF

#include <cmath>
#include <cstdint>
#include <variant>

#include "components/GltfAnimationComponentManager.hpp"
#include "components/BoneAnimationComponentManager.hpp"

#include "Log.hpp"

namespace thermion
{

    void GltfAnimationComponentManager::addAnimationComponent(FilamentInstance *target, bool manualUpdates) {
        std::lock_guard lock(mMutex);
        if(!hasComponent(target->getRoot())) {
            EntityInstanceBase::Type componentInstance = addComponent(target->getRoot());
            this->elementAt<0>(componentInstance) = { target };
        }
        if (manualUpdates) {
            elementAt<0>(getInstance(target->getRoot())).manualUpdates = true;
        }
    }

    bool GltfAnimationComponentManager::addGltfAnimation(FilamentInstance *target, int index, bool loop, bool reverse, bool replaceActive, float crossfade, float startOffset, float speed) {
        std::lock_guard lock(mMutex);

        EntityInstanceBase::Type componentInstance = getInstance(target->getRoot());

        auto &animationComponent = this->elementAt<0>(componentInstance);

        animationComponent.target = target;

        if (replaceActive)
        {
            if (animationComponent.animations.size() > 0)
            {
                auto &last = animationComponent.animations.back();
                auto &fadeOutAnimation = animationComponent.fadeOutAnimation;
                fadeOutAnimation.index = last.index;
                fadeOutAnimation.startTimeInNanos = last.startTimeInNanos;
                animationComponent.fadeOutAnimation = fadeOutAnimation;
                animationComponent.fadeOutDuration = crossfade;
                animationComponent.animations.clear();
            }
            else
            {
                animationComponent.fadeOutAnimation.index = -1;
            }
        }
        else if (crossfade > 0)
        {
            Log("ERROR: crossfade only supported when replaceActive is true.");
            return false;
        }
        else
        {
            animationComponent.fadeOutAnimation.index = -1;
            animationComponent.fadeOutDuration = 0.0f;
        }

        GltfAnimation animation;
        animation.startOffset = startOffset;
        animation.index = index;
        animation.startTimeInNanos = 0; // Will be set by AnimationManager
        animation.loop = loop;
        animation.reverse = reverse;
        animation.durationInSecs = target->getAnimator()->getAnimationDuration(index);
        animation.speed = speed;

        bool found = false;

        // don't play the animation if it's already running
        for (int i = 0; i < animationComponent.animations.size(); i++)
        {
            if (animationComponent.animations[i].index == index)
            {
                found = true;
                break;
            }
        }
        if (!found)
        {
            animationComponent.animations.push_back(animation);
        }
        return true;
    }   

    void GltfAnimationComponentManager::removeGltfAnimation(FilamentInstance *target, int index) {
        std::lock_guard lock(mMutex);
        // Stopping a clip on an asset that never played one is a no-op;
        // getInstance() on a missing component would assert/UB.
        if (!hasComponent(target->getRoot())) {
            return;
        }
        auto animationComponentInstance = getInstance(target->getRoot());
        auto &animationComponent = elementAt<0>(animationComponentInstance);

        auto erased = std::remove_if(animationComponent.animations.begin(),
                                     animationComponent.animations.end(),
                                     [=](GltfAnimation &anim)
                                     { return anim.index == index; });
        animationComponent.animations.erase(erased,
                                            animationComponent.animations.end());
    }

    void GltfAnimationComponentManager::setGltfAnimationTime(FilamentInstance *target, int animationIndex, float timeInSeconds) {
        std::lock_guard lock(mMutex);
        target->getAnimator()->applyAnimation(animationIndex, timeInSeconds);
        target->getAnimator()->updateBoneMatrices();
    }

    float GltfAnimationComponentManager::getGltfAnimationDuration(FilamentInstance *target, int animationIndex) {
        std::lock_guard lock(mMutex);
        return target->getAnimator()->getAnimationDuration(animationIndex);
    }

    void GltfAnimationComponentManager::removeAnimationComponent(FilamentInstance *target) {
        std::lock_guard lock(mMutex);
        if(hasComponent(target->getRoot())) {
            removeComponent(target->getRoot());
            TRACE("Found component, component removed");
        } else {
            TRACE("Component not found, skipping removal");
        }
    }

    void GltfAnimationComponentManager::update(uint64_t frameTimeInNanos) {
        std::lock_guard lock(mMutex);
 
        mPendingSkins.clear();
        TRACE("Updating %d glTF animation components at %lu", getComponentCount(), frameTimeInNanos);
        for (auto it = begin(); it < end(); it++)
        {
            const auto &entity = getEntity(it);

            auto componentInstance = getInstance(entity);
            auto &animationComponent = elementAt<0>(componentInstance);

            if (animationComponent.animations.empty() && !animationComponent.manualUpdates) continue;
            // Retain an entity, never a borrowed animator, across the two phases.
            mPendingSkins.push_back(entity);
            auto target = animationComponent.target;
            auto animator = target->getAnimator();
            auto &gltfAnimations = animationComponent.animations;

            for (int i = ((int)gltfAnimations.size()) - 1; i >= 0; i--)
            {
                auto &animationStatus = gltfAnimations[i];

                // Initialize start time on first use, then fall through so the
                // animation is also applied on this first call (at elapsed 0).
                // Previously this `continue`d, skipping applyAnimation and
                // leaving the first rendered frame at the asset's rest/export
                // pose instead of animation-frame-0.
                if (animationStatus.startTimeInNanos == 0) {
                    animationStatus.startTimeInNanos = frameTimeInNanos;
                }

                uint64_t elapsedInNanos = frameTimeInNanos - animationStatus.startTimeInNanos;

                float elapsedInSeconds = float(elapsedInNanos) / 1'000'000'000.0f;
                auto animationTargetTime = (animationStatus.startOffset + elapsedInSeconds) * animationStatus.speed;

                if (animationTargetTime >= animationStatus.durationInSecs)
                {
                    if (!animationStatus.loop)
                    {
                        TRACE("glTF animation at index %d finished", animationStatus.index);
                        float endTime = animationStatus.durationInSecs - 1e-8;
                        if(endTime >= 0.0f) {
                            animator->applyAnimation(animationStatus.index, endTime);
                        }
                        gltfAnimations.erase(gltfAnimations.begin() + i);
                        animationComponent.fadeOutAnimation.index = -1;
                        continue;
                    }
                    animationTargetTime = std::fmod(animationTargetTime, animationStatus.durationInSecs);
                    TRACE("Looping glTF animation at index %d", animationStatus.index);
                }
                TRACE("Applying glTF animation at index %d and time %f", animationStatus.index, animationTargetTime);
                animator->applyAnimation(animationStatus.index, animationTargetTime);

                auto &fadeOutAnimation = animationComponent.fadeOutAnimation;

                if (fadeOutAnimation.index != -1) {
                    auto fadeAnimationElapsed = float(frameTimeInNanos - fadeOutAnimation.startTimeInNanos)  / 1'000'000'000.0f;
                    
                    if(elapsedInSeconds > animationComponent.fadeOutDuration) {
                        fadeOutAnimation.index = -1;
                    } else {
                        // cross-fade
                        auto alpha = elapsedInSeconds / animationComponent.fadeOutDuration;

                        if(alpha > 1.0f) {
                            alpha = 1.0f;
                        }
                        
                        TRACE("Applying cross fade at time %f with alpha %f", fadeAnimationElapsed, alpha);
                        animator->applyCrossFade(
                            fadeOutAnimation.index, 
                            fadeAnimationElapsed,
                            alpha);
                    }
                } else { 
                    // Log("fade index is -1 (time %lu)", frameTimeInNanos);
                }
            }
        }
        mLastUpdateTime = frameTimeInNanos;
    }

    uint32_t GltfAnimationComponentManager::finishFrame(BoneAnimationComponentManager& bones) {
        std::lock_guard lock(mMutex);
        uint32_t uploads = 0;
        for (auto entity : mPendingSkins) {
            if (!hasComponent(entity) || bones.updatedSkin(entity)) continue;
            auto& component = elementAt<0>(getInstance(entity));
            component.target->getAnimator()->updateBoneMatrices();
            uploads++;
        }
        mPendingSkins.clear();
        return uploads;
    }
}

#endif // THERMION_ENABLE_GLTF
