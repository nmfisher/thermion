#include "rendering/RenderManager.hpp"
#include "Plugin.hpp"

#include <emscripten/eventloop.h>
#include <filament/Material.h>
#include <filament/MaterialInstance.h>
#include <filament/RenderTarget.h>
#include <filament/Scene.h>
#include <filament/Texture.h>
#include <algorithm>
#include <chrono>
#include <memory>
#include <cstdio>
#include <cstdlib>
#include <utility>
#include <vector>

static void check(bool value, const char* message) {
    if (!value) {
        std::fprintf(stderr, "FAIL: %s\n", message);
        std::abort();
    }
}

namespace test {
// Use the actual Filament API types, with scripted implementations below.
struct Material : filament::Material {};
struct MaterialInstance : filament::MaterialInstance {
    Material material;
};
struct RenderableManager : filament::RenderableManager {
    explicit RenderableManager(const unsigned& collections) : collections(collections) {}
    MaterialInstance original;
    MaterialInstance overrideMaterial;
    const filament::MaterialInstance* current = &original;
    unsigned restores = 0;
    const unsigned& collections;
};
struct Engine : filament::Engine {
    bool failed = false;
    unsigned executions = 0;
    unsigned pumps = 0;
    unsigned collections = 0;
    RenderableManager renderables{collections};
};
struct SwapChain : filament::SwapChain {
    explicit SwapChain(std::vector<bool> results) : results(std::move(results)) {}
    std::vector<bool> results;
    size_t next = 0;
};
struct Scene : filament::Scene {};
struct View : filament::View {
    Scene* scene = nullptr;
};
struct Renderer : filament::Renderer {
    std::vector<std::pair<filament::SwapChain*, uint64_t>> attempts;
    std::vector<filament::SwapChain*> draws;
    std::vector<filament::SwapChain*> submissions;
    filament::SwapChain* active = nullptr;
    std::vector<filament::backend::PixelBufferDescriptor> pending;
    unsigned standaloneDraws = 0;
    std::vector<std::pair<uint64_t, SkipFrameHint>> skips;
};
struct CountingPlugin final : thermion::plugin::Plugin {
    uint64_t lastDelta = 0;
    void update(uint64_t delta) override {
        lastDelta = delta;
        ++updates;
    }
    const char* getName() const override { return "test"; }
    unsigned updates = 0;
};
}

namespace filament {
bool Renderer::beginFrame(SwapChain* swapChain, uint64_t timestamp) {
    auto& renderer = static_cast<test::Renderer&>(*this);
    auto& chain = static_cast<test::SwapChain&>(*swapChain);
    renderer.attempts.emplace_back(swapChain, timestamp);
    check(chain.next < chain.results.size(), "unexpected admission attempt");
    const bool accepted = chain.results[chain.next++];
    if (accepted) renderer.active = swapChain;
    return accepted;
}
void Renderer::skipFrame(uint64_t timestamp, SkipFrameHint hint) {
    auto& renderer = static_cast<test::Renderer&>(*this);
    check(!renderer.active, "skip inside a frame");
    renderer.skips.emplace_back(timestamp, hint);
    renderer.pending.clear();
}
void Renderer::render(View const*) {
    auto& renderer = static_cast<test::Renderer&>(*this);
    check(renderer.active != nullptr, "rejected frame was drawn");
    renderer.draws.push_back(renderer.active);
}
void Renderer::endFrame() {
    auto& renderer = static_cast<test::Renderer&>(*this);
    check(renderer.active != nullptr, "rejected frame was submitted");
    renderer.submissions.push_back(renderer.active);
    renderer.active = nullptr;
}
void Renderer::renderStandaloneView(View const*) {
    ++static_cast<test::Renderer&>(*this).standaloneDraws;
}
void Engine::gc() { ++static_cast<test::Engine&>(*this).collections; }
void Renderer::readPixels(uint32_t, uint32_t, uint32_t, uint32_t, backend::PixelBufferDescriptor&& buffer) {
    static_cast<test::Renderer&>(*this).pending.emplace_back(std::move(buffer));
}
bool Engine::hasUnrecoverableFailure() const noexcept {
    return static_cast<const test::Engine&>(*this).failed;
}
void Renderer::readPixels(RenderTarget*, uint32_t, uint32_t, uint32_t, uint32_t, backend::PixelBufferDescriptor&&) {}
void Engine::execute() { ++static_cast<test::Engine&>(*this).executions; }
void Engine::flush() {}
void Engine::pumpMessageQueues() { ++static_cast<test::Engine&>(*this).pumps; }
RenderableManager& Engine::getRenderableManager() noexcept {
    return static_cast<test::Engine&>(*this).renderables;
}
Scene* View::getScene() noexcept { return static_cast<test::View&>(*this).scene; }
RenderTarget* View::getRenderTarget() const noexcept { return nullptr; }
Texture* RenderTarget::getTexture(AttachmentPoint) const noexcept { return nullptr; }
size_t Texture::getLevels() const noexcept { return 1; }
Texture::Sampler Texture::getTarget() const noexcept { return Sampler::SAMPLER_2D; }
Texture::InternalFormat Texture::getFormat() const noexcept { return InternalFormat::RGBA8; }
bool Texture::isTextureFormatMipmappable(Engine const&, InternalFormat) noexcept { return false; }
void Texture::generateMipmaps(Engine&) {}
void Scene::forEach(utils::Invocable<void(utils::Entity)>&& visitor) const noexcept {
    visitor(utils::Entity::import(1));
}
bool RenderableManager::hasComponent(utils::Entity) const noexcept { return true; }
RenderableManager::Instance RenderableManager::getInstance(utils::Entity) const noexcept {
    return Instance{1};
}
size_t RenderableManager::getPrimitiveCount(Instance) const noexcept { return 1; }
MaterialInstance* RenderableManager::getMaterialInstanceAt(Instance, size_t) const noexcept {
    return const_cast<MaterialInstance*>(static_cast<const test::RenderableManager&>(*this).current);
}
void RenderableManager::setMaterialInstanceAt(Instance, size_t, MaterialInstance const* material) {
    auto& manager = static_cast<test::RenderableManager&>(*this);
    if (material == &manager.original) {
        check(manager.current == &manager.overrideMaterial, "original material was never overridden");
        check(manager.collections == manager.restores, "collected before restoring the material");
        ++manager.restores;
    }
    manager.current = material;
}
void RenderableManager::clearMaterialInstanceAt(Instance, size_t) {}
Material const* MaterialInstance::getMaterial() const noexcept {
    return &static_cast<const test::MaterialInstance&>(*this).material;
}
const char* Material::getName() const noexcept { return ""; }
}

namespace utils {
void panic(const char*, const char*, int, const char*) noexcept { std::abort(); }
}

namespace thermion {
void AnimationManager::update(uint64_t) {}
}

static void checkStandaloneCollection() {
    test::Engine engine;
    test::Renderer renderer;
    test::Scene scene;
    test::View view;
    view.scene = &scene;
    thermion::RenderManager manager(&engine, &renderer);
    auto& renderables = engine.renderables;
    manager.setMaterialOverride(&view, &renderables.overrideMaterial);

    for (unsigned draw = 1; draw <= 2; ++draw) {
        manager.renderView(&view, true);
        check(renderer.standaloneDraws == draw, "expected one standalone draw per call");
        check(engine.collections == draw, "expected one collection per standalone draw");
        check(renderables.current == &renderables.original, "standalone draw did not restore the material");
        check(renderables.restores == draw, "standalone draw did not restore the material exactly once");
    }

    test::SwapChain chain({true});
    check(renderer.beginFrame(&chain, 0), "test frame was rejected");
    manager.renderView(&view, false);
    check(renderables.current == &renderables.original && renderables.restores == 3,
          "normal draw did not restore the material");
    check(engine.collections == 2, "normal draw must leave collection to endFrame");
    renderer.endFrame();
}

struct CapturePumpFixture {
    using RenderManager = thermion::RenderManager;

    test::Engine engine;
    test::Renderer renderer;
    test::View view;
    test::SwapChain chain{{true, true, true, true}};
    RenderManager manager{&engine, &renderer};
    RenderManager::CaptureViewRequest request{&view, nullptr, 1, 1};
    unsigned successes = 0;
    unsigned failures = 0;
    std::weak_ptr<int> failureCallbackLifetime;

    bool capture(std::shared_ptr<int> completionLifetime = {}) {
        return manager.capture(&chain, 0, true, {request},
            [this, completionLifetime = std::move(completionLifetime)](
                std::unique_ptr<RenderManager::CaptureResult> result) {
                if (result) ++successes;
                else ++failures;
            });
    }
};

// Keep the fixture alive across timer turns and destroy it before runtime exit.
static void testCapturePump() {
    using RenderManager = thermion::RenderManager;
    using Hint = filament::Renderer::SkipFrameHint;
    auto* fixture = new CapturePumpFixture;
    filament::View* views[] = {&fixture->view};
    fixture->manager.setRenderable(&fixture->chain, views, 1);
    fixture->manager.setPaused(true);
    check(fixture->capture(), "capture admission");
    check(fixture->renderer.beginFrame(&fixture->chain, 0), "manual frame admission");
    RenderManager::setManualFrameInProgress(&fixture->renderer, true);
    emscripten_set_timeout([](void* data) {
        auto& fixture = *static_cast<CapturePumpFixture*>(data);
        check(fixture.renderer.skips.empty() && !fixture.successes, "pump must wait for the manual frame");
        fixture.renderer.endFrame();
        RenderManager::setManualFrameInProgress(&fixture.renderer, false);
        emscripten_set_timeout([](void* data) {
            auto& fixture = *static_cast<CapturePumpFixture*>(data);
            const auto& skips = fixture.renderer.skips;
            check(skips.size() == 1 && skips.back().second == Hint::SPURIOUS && fixture.successes == 1,
                  "readback must progress without aging caches after endFrame");
            check(!fixture.manager.tick(0), "capture resumed drawing");
            check(skips.size() == 2 && skips.back().second == Hint::RECLAIM_MEMORY,
                  "only the paused tick should request cache eviction");
            auto completionLifetime = std::make_shared<int>();
            fixture.failureCallbackLifetime = completionLifetime;
            check(fixture.capture(completionLifetime), "first pending capture");
            check(fixture.capture(completionLifetime), "second pending capture");
            fixture.engine.failed = true;
            emscripten_set_timeout([](void* data) {
                std::unique_ptr<CapturePumpFixture> fixture(static_cast<CapturePumpFixture*>(data));
                check(fixture->failures == 2 && fixture->renderer.skips.size() == 2,
                      "fatal failure must settle both captures without a skip");
                check(fixture->renderer.pending.size() == 2, "readback buffers must outlive failure callbacks");
                check(fixture->failureCallbackLifetime.expired(), "capture retained failed callbacks");
                fixture->renderer.pending.clear();
                check(fixture->successes == 1 && fixture->failures == 2, "late buffer release repeated a completion");
                check(!fixture->capture(), "failed engine admitted capture");
                std::puts("PASS: suspended capture waits for manual frames and handles engine failure");
            }, 40, data);
        }, 40, data);
    }, 40, fixture);
}

int main() {
    checkStandaloneCollection();
    const uint64_t timestamp = std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    test::Engine other;
    test::CountingPlugin otherPlugin;
    thermion::plugin::RegisterPlugin(&other, "test", &otherPlugin);
    auto run = [&](std::vector<bool> results, bool accepted) {
        test::Engine engine;
        test::Renderer renderer;
        test::View view;
        test::SwapChain chain(std::move(results));
        thermion::RenderManager manager(&engine, &renderer);
        filament::View* views[] = {&view};
        manager.setRenderable(&chain, views, 1);
        test::CountingPlugin plugin;
        thermion::plugin::RegisterPlugin(&engine, "test", &plugin);
        check(manager.tick(timestamp) == accepted, "wrong admission result");
        check(manager.getSubmittedFrameCount() == (accepted ? 1u : 0u),
              "only a successful tick should advance the frame count");
        check(renderer.skips.empty(), "beginFrame already handled admission");
        check(chain.next == chain.results.size(), "expected attempts were skipped");
        check(renderer.draws.size() == (accepted ? 1u : 0u), "wrong draw count");
        check(renderer.submissions.size() == renderer.draws.size(), "wrong submission count");
        check(plugin.updates == 1, "retry repeated plugin updates");
        check(engine.executions == 1 && engine.pumps == 1,
              "retry added an execute or repeated the end-of-tick drain");
        for (const auto& attempt : renderer.attempts) {
            check(attempt.first == &chain && attempt.second == timestamp,
                  "retry changed swapchain or timestamp");
        }
        check(engine.collections == 0, "normal frames must leave collection to endFrame");
        thermion::plugin::CleanupPlugins(&engine);
    };
    run({true}, true);
    run({false, true}, true);
    run({false, false}, false);

    test::Engine engine;
    test::Renderer renderer;
    test::View view;
    test::SwapChain ready({true}), stale({false, true});
    thermion::RenderManager manager(&engine, &renderer);
    filament::View* views[] = {&view};
    manager.setRenderable(&ready, views, 1);
    manager.setRenderable(&stale, views, 1);
    test::CountingPlugin plugin;
    thermion::plugin::RegisterPlugin(&engine, "test", &plugin);
    check(manager.tick(timestamp), "both swapchains were rejected");
    check(manager.getSubmittedFrameCount() == 1, "two swapchains should count as one frame");
    check(renderer.attempts.size() == 3 && renderer.attempts[0].first == &ready &&
          renderer.attempts[1].first == &stale && renderer.attempts[2].first == &stale,
          "retry resubmitted a previously accepted swapchain");
    check(renderer.draws == std::vector<filament::SwapChain*>({&ready, &stale}) &&
          renderer.submissions == renderer.draws, "swapchains were not submitted once each");
    check(plugin.updates == 1 && engine.executions == 1,
          "multiple swapchains repeated updates or backend execution");
    using Hint = filament::Renderer::SkipFrameHint;
    manager.setTargetFps(30);
    ready.results.push_back(true);
    stale.results.push_back(true);
    check(manager.tick(timestamp), "first paced frame was skipped");
    check(!manager.tick(timestamp + 8000000), "early tick rendered");
    check(renderer.skips.size() == 1 && renderer.skips[0].first == timestamp + 8000000 &&
          renderer.skips[0].second == Hint::SPURIOUS, "expected one spurious skip across both chains");
    manager.setPaused(true);
    check(!manager.tick(timestamp + 16000000), "paused tick rendered");
    check(!manager.tick(timestamp + 24000000), "second paused tick rendered");
    check(renderer.skips.size() == 2 && renderer.skips[1].second == Hint::RECLAIM_MEMORY,
          "pause must request eviction exactly once");
    check(engine.executions == 5 && engine.pumps == 5 && plugin.updates == 2,
          "skips must drain commands without updating plugins");
    check(manager.getSubmittedFrameCount() == 2, "skip advanced the submitted frame count");
    manager.setPaused(false);
    check(!manager.tick(0), "a pre-resume tick rendered");
    check(plugin.updates == 2 && engine.executions == 6 && engine.pumps == 6,
          "stale tick must drain commands without advancing simulation");
    ready.results.push_back(true);
    stale.results.push_back(true);
    const uint64_t now = std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
    const auto resumed = std::max(now, timestamp + 25000000);
    check(manager.tick(resumed), "resume must reset the FPS gate");
    check(plugin.updates == 3 && plugin.lastDelta == 0, "resume advanced simulation");
    check(renderer.attempts.back().second == resumed, "resume changed the display timestamp");
    check(manager.getSubmittedFrameCount() == 3, "resume should submit one more frame");
    // Flutter calls render() to draw into a replacement texture while paused.
    manager.setPaused(true);
    ready.results.push_back(true);
    stale.results.push_back(true);
    check(manager.render(resumed + 5000000000ULL), "paused manual render could not draw");
    check(plugin.updates == 3, "paused manual render updated plugins");
    check(otherPlugin.updates == 0, "a tick updated another engine's plugin");
    thermion::plugin::CleanupPlugins(&engine);
    thermion::plugin::CleanupPlugins(&other);
    std::puts("PASS: production render loop bounds admission retries and updates once");
    testCapturePump();
}
