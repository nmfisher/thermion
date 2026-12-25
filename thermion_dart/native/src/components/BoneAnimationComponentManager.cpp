#include <cstdint>
#include <variant>

#include "components/BoneAnimationComponentManager.hpp"

#include "Log.hpp"

namespace thermion
{

    void BoneAnimationComponentManager::addAnimationComponent(SceneAsset *target)
    {
        if (!hasComponent(target->getEntity()))
        {
            EntityInstanceBase::Type componentInstance = addComponent(target->getEntity());
            this->elementAt<0>(componentInstance) = {target};
        }
    }

    void BoneAnimationComponentManager::removeAnimationComponent(SceneAsset *target)
    {
        if (hasComponent(target->getEntity()))
        {
            removeComponent(target->getEntity());
        }
    }

    void BoneAnimationComponentManager::update(uint64_t frameTimeInNanos)
    {
        TRACE("Updating %d BoneAnimation components at frame time %d", getComponentCount(), frameTimeInNanos);
        mSkinUploads = 0;
        for (auto it = begin(); it < end(); it++)
        {
            const auto &entity = getEntity(it);

            auto componentInstance = getInstance(entity);
            auto &animationComponent = elementAt<0>(componentInstance);

            auto &boneAnimations = animationComponent.animations;

            auto target = animationComponent.target;

            // When fading in/out, interpolate between the "current" transform (which has possibly been set by the glTF animation loop above)
            // and the first (for fading in) or last (for fading out) frame.
            bool updated = false;
            for (int i = (int)boneAnimations.size() - 1; i >= 0; i--)
            {
                auto &animationStatus = boneAnimations[i];

                // Initialize start time on first use
                if (animationStatus.startTimeInNanos == 0)
                {
                    animationStatus.startTimeInNanos = frameTimeInNanos;
                    continue;
                }

                uint64_t elapsedInNanos = frameTimeInNanos - animationStatus.startTimeInNanos;
                float elapsedInSeconds = float(elapsedInNanos) / 1'000'000'000.0f;
                auto animationTargetTime = (animationStatus.startOffset + elapsedInSeconds) * animationStatus.speed;
                auto elapsedInMillis = animationTargetTime * 1000.0f;

                // if we're not looping and the amount of time elapsed is greater than the animation duration plus the fade-in/out buffer,
                // then the animation is completed and we can delete it
                if (animationTargetTime >= (animationStatus.durationInSecs + animationStatus.fadeInInSecs + animationStatus.fadeOutInSecs))
                {
                    if (!animationStatus.loop)
                    {
                        boneAnimations.erase(boneAnimations.begin() + i);
                        continue;
                    }
                }

                // if we're fading in, treat elapsedFrames is zero (and fading out, treat elapsedFrames as lengthInFrames)
                float elapsedInFrames = (elapsedInMillis - (1000 * animationStatus.fadeInInSecs)) / animationStatus.frameLengthInMs;
                int currFrame = std::floor(elapsedInFrames);
                int nextFrame = currFrame;

                // offset from the end if reverse
                if (animationStatus.reverse)
                {
                    currFrame = animationStatus.lengthInFrames - currFrame;
                    if (currFrame > 0)
                    {
                        nextFrame = currFrame - 1;
                    }
                    else
                    {
                        nextFrame = 0;
                    }
                }
                else
                {
                    if (currFrame < animationStatus.lengthInFrames - 1)
                    {
                        nextFrame = currFrame + 1;
                    }
                    else
                    {
                        nextFrame = currFrame;
                    }
                }
                currFrame = std::clamp(currFrame, 0, animationStatus.lengthInFrames - 1);
                nextFrame = std::clamp(nextFrame, 0, animationStatus.lengthInFrames - 1);

                float frameDelta = elapsedInFrames - currFrame;

                // linearly interpolate this animation between its last/current frames
                // this is to avoid jerky animations when the animation framerate is slower than our tick rate
                math::float3 currScale, newScale;
                math::quatf currRotation, newRotation;
                math::float3 currTranslation, newTranslation;
                math::mat4f curr = animationStatus.frameData[currFrame];
                decomposeMatrix(curr, &currTranslation, &currRotation, &currScale);

                if (frameDelta > 0)
                {
                    math::mat4f next = animationStatus.frameData[nextFrame];
                    decomposeMatrix(next, &newTranslation, &newRotation, &newScale);
                    newScale = mix(currScale, newScale, frameDelta);
                    newRotation = slerp(currRotation, newRotation, frameDelta);
                    newTranslation = mix(currTranslation, newTranslation, frameDelta);
                }
                else
                {
                    newScale = currScale;
                    newRotation = currRotation;
                    newTranslation = currTranslation;
                }

                const Entity joint = target->getBones(animationStatus.skinIndex)[animationStatus.boneIndex];

                // now calculate the fade out/in delta
                // if we're fading in, this will be 0.0 at the start of the fade and 1.0 at the end
                auto fadeDelta = elapsedInSeconds / animationStatus.fadeInInSecs;

                // if we're fading out, this will be 1.0 at the start of the fade and 0.0 at the end
                if (fadeDelta > 1.0f)
                {
                    fadeDelta = 1 - ((elapsedInSeconds - animationStatus.durationInSecs - animationStatus.fadeInInSecs) / animationStatus.fadeOutInSecs);
                }

                fadeDelta = std::clamp(fadeDelta, 0.0f, animationStatus.maxDelta);

                auto jointTransform = mTransformManager.getInstance(joint);

                // linearly interpolate this animation between its current (interpolated) frame and the current transform (i.e. as set by the gltf frame)
                // if we are fading in or out, apply a delta
                if (fadeDelta >= 0.0f && fadeDelta <= 1.0f)
                {
                    math::float3 fadeScale;
                    math::quatf fadeRotation;
                    math::float3 fadeTranslation;
                    auto currentTransform = mTransformManager.getTransform(jointTransform);
                    decomposeMatrix(currentTransform, &fadeTranslation, &fadeRotation, &fadeScale);
                    newScale = mix(fadeScale, newScale, fadeDelta);
                    newRotation = slerp(fadeRotation, newRotation, fadeDelta);
                    newTranslation = mix(fadeTranslation, newTranslation, fadeDelta);
                }

                mTransformManager.setTransform(jointTransform, composeMatrix(newTranslation, newRotation, newScale));
                updated = true;

                if (animationStatus.loop && elapsedInSeconds >= (animationStatus.durationInSecs + animationStatus.fadeInInSecs + animationStatus.fadeOutInSecs))
                {
                    animationStatus.startTimeInNanos = frameTimeInNanos;
                }
            }

            // updateBoneMatrices() recomputes and uploads the skinning matrices for the entire
            // skeleton, so call it once after all bone transforms for this asset have been
            // applied rather than once per bone. Skip it entirely on idle frames where no
            // bone transform was set.
            animationComponent.skinUpdated = updated;
            if (updated)
            {
                target->updateBoneMatrices();
                mSkinUploads++;
            }
        }
    }
}
