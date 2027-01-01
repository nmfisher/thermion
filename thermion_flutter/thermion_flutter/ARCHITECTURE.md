This document is a work-in-progress.

# Architecture

This document goes through implementation details for constructing rendering surfaces, frame synchronization, and rendering backends. 

It's important to remember that most of the below is *specific to the Flutter plugin*.  If you want to use `thermion_dart` as a standalone Dart-only renderer outside a Flutter application, you are free to create your own rendering surface/frame render loop/etc. The details below will be useful as a reference but there's nothing forcing you to follow this exactly.  

## Rendering surface 

On macOS, iOS, Windows, and Linux, Thermion creates a hardware texture. Flutter can composite these textures inside the widget hierarchy via a `Texture` widget. This means the Filament view can be manipulated entirely within the Flutter hierarchy; i.e. you could rotate/scale/translate the ThermionWidget in Flutter if you wanted, or insert other widgets above/below.

The same hardware texture can be imported and used as the backing surface for a Filament `RenderTarget`. Multi-view rendering may be possible but is not thoroughly tested (one render target per view, each render target getting its own texture). When the application window is resized, the textures are destroyed and recreated.

On Android, we create multiple `SurfaceTexture` (each having their own ANativeWindow), and use multiple Filament swapchains. I'm not sure if this is the most efficient approach, so this may change in future.

[See the web section below](#web) for the web implementation details.

## Threading / Task Queue

Filament requires certain tasks to be performed on the same thread that created an `Engine`. Since Dart/Flutter applications cannot (currently) pin isolates to threads, we need to create our own thread and task queue (see `JobThread.hpp`). On the Dart side, we never call Filament methods directly, we always call the binding method to enqueue the task on the render thread (see `ThermionDartJobThreadApi.cpp`).

`JobThread.hpp` selects `NativeJobThread` or `WebJobThread` at compile time. Both inherit job submission and queue storage from `JobThreadBase`. They override `enqueue()` and `isStopping()` and keep their own scheduling, stop state and worker lifetime. Both provide `create()` and `destroy()`; destruction consumes the caller's unique owner. The base destructor is protected, so owning pointers use the concrete platform type.

`FFIFilamentApp` stores its job-thread handle. Every queued C API takes that
handle as its first argument and submits directly to it. FFI wrappers retain
the app or its handle, including resources such as images and samplers that
have no engine pointer. There is no resource-to-thread registry or active-thread
fallback. An app destroys its resources and awaits their jobs before destroying
its job thread. Creating another thread leaves existing threads alive.

Tasks run FIFO. Native workers wait on a condition variable and drain accepted work before joining. Web workers wake when commands arrive and check a 2 ms budget between commands. They yield to browser events between batches. Destruction transfers ownership to the stopping worker, which drains accepted work, deletes itself and exits. Drawing is scheduled separately by each render manager. `THERMION_WEB_MAIN_THREAD` runs commands inline without a worker.

The deque is lock-protected (`_taskMutex`). The worker releases the lock while running each task, so Dart can enqueue work while another task runs.

Every Dart → Filament call (e.g. moving a camera, adding an entity) goes through a `*_JobThread` shim that queues a task onto the same `JobThread::_tasks` deque used by `RenderManager_renderWithSubmissionResultJobThread`.  Most FFI operations complete in microseconds so this is rarely visible, but bulk operations (e.g. loading a large glTF) can cause a single dropped frame because `_rendering` is still `true` when the next vsync fires.

## Frame synchronization

At a high level, Flutter renders its own UI frames like so:

PlatformDispatcher.scheduleFrame ---> VSYNC ---> handleBeginFrame ---> drawFrame

Since Thermion/Filament renders off the main thread into a texture which is then composited by Flutter, we are racing Flutter's own render sequence. 


        |
        -----> FrameScheduler

> A simpler method is to use the embedding API, which will be explained elsewhere.


On macOS, iOS, Windows, Android, Thermion use the platform vsync signal to synchronize rendering: 

- `CVDisplayLinkScheduler` (macOS)
- `CADisplayLinkScheduler` (iOS)
- `DXGIFrameScheduler` (DXGI `WaitForVBlank`)  (Windows)
- `AChoreographerFrameScheduler` (Android)

On Linux, vsync is not reliably available, so Thermion uses Flutter's own `SchedulerBinding`. Its persistent frame callback feeds the same Dart `FrameScheduler` frame-handler pipeline used by the other platforms. This keeps Thermion in lockstep with Flutter's Skia compositor without introducing a separate Linux render loop: request-frame hooks, `FilamentApp.render()`, and post-render texture notification run in the same order everywhere.

The native `FrameScheduler` only produces rate-limited timing ticks. It delivers accepted ticks to Dart in one of two ways:

- **Release**: a raw C function pointer (`ffi.NativeCallable`) — minimum latency.
- **Debug** (hot-restart safe): `Dart_PostCObject_DL` onto a `ReceivePort`. `Dart_PostCObject` silently drops messages to dead ports, so stale native schedulers created in a previous isolate can't crash the new one.

Linux does not need either native-to-Dart transport because Flutter invokes the persistent frame callback in Dart directly. It still uses the same active, pause, in-flight, diagnostics, and frame-handler logic after that platform-specific entry point.

Android intentionally keeps render admission on these Dart callback paths.
Flutter's `ImageReaderSurfaceProducer` receives images through a listener on
Android's main looper. A fully native producer loop can continue submitting
buffers while that consumer is delayed, filling the ImageReader pipeline and
blocking `acquireLatestImage()` on the main thread. The Dart in-flight guard
provides the required backpressure.

### Framerate limiting

By default the viewer renders on **every vsync** — i.e. at the display's native refresh rate (60 fps on a 60 Hz panel, 120 on a 120 Hz panel, etc.). Nothing pins it to 60.

`FilamentApp.instance.setTargetFramerate(fps)` caps the rate *below* the display refresh by skipping vsyncs at the source, so dropped native frames never wake Dart. It's an engine-level API — the same native scheduler paces the headless CLI path — and it cannot raise the rate above the refresh. An absolute target deadline preserves the requested average on displays whose refresh is not an integer multiple of the target. For example, 60 fps on a 90 Hz display alternates one- and two-vsync presentation intervals rather than falling to 45 fps. That cadence necessarily has some judder; exact, evenly spaced 60 fps is physically impossible on a fixed 90 Hz presentation clock.

The native display-link sources apply the cap in `FrameScheduler::handleSourceTick`, fed by `FrameScheduler_setTargetFps`. Linux applies the same absolute-deadline algorithm to Flutter's frame timestamps before entering the common frame-handler pipeline. Web applies it directly in its `requestAnimationFrame` loop.

Native admission uses `FrameRateGate`. Android registers on every vsync, so a
lower cap reduces Dart/render work but does not reduce native callback frequency.
The native scheduler reports steady-clock nanoseconds. Apple frame times are
mapped approximately from their source clocks; invalid timing metadata falls
back to delivery time and recovery cannot move timestamps backwards. This
normalization alone does not change rendering's clock: forwarding the timestamp
through the Dart frame handler and render call is tracked in #319. See the
[native scheduling tests](../../thermion_dart/native/test/rendering/README.md)
for coverage and platform validation limits.

Framerate is a property of the **shared render loop**, not of any one viewer. All viewers on the same engine are pace-locked to the same rate (one scheduler drives a single `renderManager.render()` that renders every attached view each tick), so there is no per-view pacing — the last `setTargetFramerate` call wins for all viewers.

Values less than or equal to zero remove the cap. The in-flight guards still drop work when rendering takes longer than the available frame budget, so the configured value is an upper bound rather than a guarantee that the renderer can sustain that rate.

### Per-frame sequence

On each vsync tick, the following runs:

1. The frame scheduler admits a tick when rendering is active and the previous pass has finished.
2. **`NativeRenderingLifecycleController.renderFrame()`** awaits `FFIFilamentApp.renderTrackingViews()` on native engines.
3. The app runs request-frame hooks and queues a full render pass. The scheduler supplies a reusable buffer of view and presentation target pairs. The buffer is rebuilt only when texture bindings change.
4. **`NativeJobThread::run()`** waits on a condition variable, pops a task from the deque and runs it. It wakes when work arrives or shutdown is requested.
5. **`RenderManager::render()`** runs synchronously on the render thread under `mMutex`:
   - `updateAnimationsAndPlugins(frameTimeInNanos)`
   - for each attached swapchain: `Renderer::beginFrame` → `Renderer::render(view)` per view → `Renderer::endFrame`
   - returns `true` if any swapchain committed a frame
6. The completion callback passes `(requestId, submitted)` to Dart. The registry resolves the matching future.
7. **`renderFrame`** skips publication and Windows render-target retirement when the result is `false`. After a successful pass, Flutter publishes each live descriptor whose view submitted to its current presentation target. The render thread records these pairs after each successful `endFrame` while the attachment list is locked. An implementation without tracking retains pass-wide publication.
8. The Texture widget schedules a repaint; Flutter's compositor samples the updated hardware texture on its next frame.

Steps 3–6 are represented by a single Dart `Future`. The timing callback starts that work without awaiting it; the `_rendering` guard skips later ticks until the future completes. Rendering runs on the dedicated `JobThread`, not the platform thread or Dart isolate.

### `markTextureFrameAvailable`

`markTextureFrameAvailable` is how we tell Flutter "the texture you imported has new contents; please sample it on the next compositor pass." It is called **after** `endFrame` returns on the render thread (i.e. after the callback has crossed back to the main thread). Implementations:

- **Darwin**: direct Objective-C call — `SwiftThermionFlutterPluginObjCAPI.markTextureFrameAvailableWithFlutterTextureId_` (`darwin_platform_texture_descriptor.dart`).
- **Windows** queues a copy through `channel.invokeMethod("markTextureFrameAvailable", flutterTextureId)`.
- **Android** publishes buffers through its surface automatically.
- **Linux** uses one direct FFI call to `thermion_flutter_mark_textures` for a complete batch. Partial passes use individual texture IDs so paused views skip Vulkan export copies.

### Composite path

The Flutter side is a standard `Texture(textureId: descriptor.flutterTextureId, filterQuality: none, freeze: false)` widget. The hardware texture backing it is platform-specific:

- **Metal** (macOS/iOS): Filament writes into a Metal texture whose handle is passed in via `importedTextureHandle`.
- **Vulkan** (Windows, Linux fallback): see [Linux § Vulkan](#vulkan) — either a single exportable `VkImage` or a Filament→Flutter blit pair.
- **OpenGL** (Android, Linux preferred): imported GL texture handle.

Compositing itself is Flutter's responsibility — the Texture widget participates in the normal widget tree, so transforms/opacity/clipping all work. The trade-off is one extra texture sample per frame versus drawing directly into the Flutter surface (which Thermion does not do).

### Desktop resize handoff

macOS and Linux resize with a staged texture handoff. The replacement texture
is first mounted underneath the previous texture (Linux may need this mount for
its deferred `populate()` callback), then the camera/viewport state is updated
and one frame is rendered into the replacement while the scheduler is paused.
Only after platform publication work completes does the widget reveal the new
texture. The previous descriptor remains registered until Flutter's post-frame
callback confirms that the replacement has entered the composited widget tree.

Windows keeps its existing native in-place descriptor swap: Flutter continues
to reference the same texture ID while the plugin blits the old surface, primes
the replacement, and swaps the underlying D3D handle. Deferred cleanup advances
only when the owning texture is published. Unregistering the texture releases
any remaining deferred targets for its view. Android and web retain
their platform-specific resize behavior.

### Pause/resume

**The invariant (both platforms): pause stops rendering only. The task queue keeps draining.**

`pauseFrameScheduler()` / `resumeFrameScheduler()` gate the **render pipeline** — on native, Dart declines to dispatch the frame handler (so no `RenderManager_render` task is queued); on web, `RenderManager::tick()` skips `updateAnimationsAndPlugins` + the swapchain loop. Neither path touches `JobThread::_tasks`, so every `*_JobThread` FFI call (`setTransform`, `addEntity`, material/camera updates, etc.) continues to queue and execute exactly as it does when running. `await`-ing an FFI call during pause will not hang; state accumulated during pause is visible on the first render after resume.

App lifecycle suspension is separate from an explicit caller pause. `hidden`,
`paused`, and `detached` suspend rendering; `inactive` does not, because the app
can remain visible while unfocused. Native platforms stop their scheduler while
hidden, except Linux, whose persistent Flutter-synchronized callback remains
registered but paused. Web keeps its requestAnimationFrame loop available so
backend tasks can drain, while pausing the render pipeline. A `resumed`
transition restores rendering without overriding an explicit caller pause or a
resize already in progress.

On native this means:

- the platform `FrameScheduler` keeps ticking — Dart just ignores the callbacks. Scheduler vsync subscription stays warm so resume is free. If you need the scheduler itself stopped (e.g. to avoid penalties from active display-link subscriptions when backgrounded), call `FrameScheduler_stop` explicitly.
- `_renderPaused` (`thermion_flutter_plugin_native.dart`) is the Dart-side gate. It is checked only in `_onFrame`; nothing else in the plugin reads it.

On web this means:

- `mRenderPaused` on `RenderManager` is flipped via `RenderManager_setPaused`. `tick()` consults it around the animation + render block; `mEngine->execute()` stays unconditional so the Filament WebGL backend command buffer keeps draining (otherwise GL-queuing tasks like texture uploads would pile up and burst on resume).
- animations freeze during pause because `updateAnimationsAndPlugins` is part of the render pipeline. This matches native (where `render()` is not called at all, so animations also don't advance). Callers who need the animation clock to keep running without visible frames should not use pause — render into an offscreen swapchain instead.
- pause leaves the manager's browser drawing loop scheduled. Detachment and destruction cancel its pending request on the owning worker. Commands wake independently and flush backend work after each batch.

### Diagnostics

`FrameScheduler` measures each handler with a stopwatch and logs a summary every 120 completed handlers. A handler counts as slow when its duration exceeds one period at the lower of the display refresh rate and the requested FPS cap. An unknown display rate defaults to 60 Hz. For example, a 120 Hz display allows 8.33 ms uncapped or 33.33 ms at a 30 FPS cap. The warning measures handler duration only. A tick that arrives while a handler is still running counts as a drop. In port mode (debug), port transit latency is measured separately and logged when it exceeds 2ms.

## Linux

Flutter on Linux/Wayland uses EGL/GDK for rendering with Skia. 

Thermion will create an "EGL-compatible" texture that is passed to Flutter for compositing. Both Vulkan and OpenGL backends are available, but patchy driver support means performance characteristics may vary. EGL + OpenGL is the recommended pathway. This will change when Impeller is stable on Linux.

### Vulkan

My current understanding* is that, with the Skia backend, Flutter can register/import a `VkImage` as a texture provided it was created with the following flags:
- `VK_EXTERNAL_MEMORY_HANDLE_TYPE_DMA_BUF_BIT_EXT`
- `VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT`
- `VK_FORMAT_R8G8B8A8_UNORM`
- `VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_TRANSFER_SRC_BIT | VK_IMAGE_USAGE_SAMPLED_BIT`

* may not be 100% correct, if you have any input feel free to correct me.

However, Filament also requires `VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT` for this to be used as a render target. This combination may not be supported by all drivers.

#### Zero-copy (DMA-BUF only) vs Blit 

The preferred pathway is to use a single `VkImage` for Filament rendering and importing into Flutter (i.e. with `VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT`). See `createExportable` in `LinuxVulkanTexture.cpp`.

If this fails, Thermion allocates two `VkImage`:
- the first is passed to Filament as the backing texture for the render target
- the second is imported into Flutter as the imported texture 
- on every frame, we blit from the first to the second.

See `createWithBlit` in `LinuxVulkanTexture.cpp`.

### EGL/OpenGL

The EGL/OpenGL backend has two pathways for context acquisition:

1. **Flutter context sharing** (preferred): When the Flutter render context is available via deferred populate, Thermion shares that EGL context. This uses the same EGL display as Flutter's Skia renderer, avoiding driver mismatches.

2. **DMA-BUF/GBM fallback**: When no Flutter render context is available yet, Thermion creates its own EGL context via a GBM device (`eglGetPlatformDisplayEXT(EGL_PLATFORM_GBM_KHR, ...)`). On NVIDIA systems, this selects NVIDIA's EGL implementation (via egl-wayland) rather than Mesa's software fallback. A `ThermionPlatformEGLHeadless` is provided to Filament's `GetPlatform()` so it uses this NVIDIA-backed display instead of creating its own default `PlatformEGL`.

Context acquisition from the Flutter plugin side is deterministic: if no deferred populate has fired, a GDK GL context is explicitly created and made current before querying EGL state (rather than relying on `eglGetCurrentContext()`, which is non-deterministic since GDK may or may not have its context active on the platform thread).

The previous EGL context is saved and restored after Thermion's initialization to avoid clobbering Flutter/GDK state.

`ThermionPlatformEGLHeadless` also has a surfaceless swapchain fallback for EGL configs that only support window surfaces (e.g. Mesa/llvmpipe on Wayland) — when pbuffer creation fails, it proceeds with a surfaceless swapchain instead.


## macOS

TODO

## iOS

TODO

## Android

TODO

## Web

On web, Thermion compiles to a single emscripten pthread + WebGL build. Native C++ (`thermion_dart.wasm`) runs inside the browser, Flutter's Dart code calls into it via generated JS-interop bindings, and rendering happens on a separate WebWorker thread that owns the canvas.

### Build-time artifacts

The emscripten build produces two files — `thermion_dart.js` and `thermion_dart.wasm` — that need to sit alongside the Flutter app's `web/index.html`. In normal use, `thermion_dart`'s build hook (`hook/build.dart`, `_downloadWebArtifacts`) reads `native/web/web.version`, downloads the matching zip from Cloudflare R2, caches it under `.dart_tool/thermion_dart/web/<sha>/`, and copies the two files into the consuming package's `web/` directory. CI rebuilds and uploads these artifacts when `web.version` is bumped.

For local iteration on native C++ that needs to ship to web: add `web_local: true` under `hooks.user_defines.thermion_dart` in the consuming app's pubspec.yaml, build the emscripten target (`native/web/build/build/out/thermion_dart.{js,wasm}`), and the build hook will copy from that local path instead of hitting R2. See `_downloadWebArtifacts` in `hook/build.dart`.

### Single-swapchain invariant

Web is fundamentally single-swapchain. `emscripten_pthread_attr_settransferredcanvases(&attr, "#thermion_canvas")` transfers exactly one canvas to the render worker, and the WebGL context lives on that canvas. There is no second canvas to bind a second swapchain to without re-architecting the worker model. The `RenderManager::tick()` loop over `mViewAttachments` is therefore always a one-iteration loop in practice — the generality is kept for parity with the native `render()` path, not because multiple swapchains are expected. Anything that would require a second render target on web (picture-in-picture, offscreen capture) has to be built on views + RTT into a texture, not additional swapchains.

### Threading model

Two threads matter:

- **Main browser thread**: where Dart executes (Flutter's engine runs on the main thread on web). All `FilamentApp` method calls originate here.
- **Render worker**: a pthread spun up at startup by `WebJobThread::WebJobThread()` via `pthread_create` with `emscripten_pthread_attr_settransferredcanvases(&attr, "#thermion_canvas")`. This transfers ownership of the OffscreenCanvas to the worker, which then owns the WebGL context for the lifetime of the app. The worker's entry point keeps its event loop alive with `emscripten_exit_with_live_runtime()`. Commands wake it through an asynchronous proxy queue. The attached render manager owns a separate browser `requestAnimationFrame` request for drawing.

Dart and the worker communicate via emscripten's proxying queue + a lock-protected task deque (`JobThread::_tasks`). Dart never calls Filament directly from the main thread — every call crosses the thread boundary as a packaged task.

Canvas selection is local to the executing `WebJobThread`. A scoped thread-local binding covers task batches, inline main-thread jobs and the existing shutdown drain. Nested inline jobs restore the caller's binding. The web engine-creation code obtains its selector through an internal web helper; it does not read the most recently created thread from the registry. Context creation remains lazy. A web engine-creation call outside a job returns null.

### Dart → worker call pattern

For void and boolean jobs, Dart uses `withVoidCallback` and `withBoolCallback`. Each helper reuses one callback and tracks pending requests by ID.

1. The helper assigns a fresh `requestId` and stores a completer for that ID.
2. Dart passes the ID and the shared callback to a function such as `Renderer_beginFrameJobThread(..., requestId, onComplete)`. The C wrapper queues the work on the job thread and returns immediately.
3. The worker reports completion with the same ID and, for a boolean job, the result. The helper removes the matching completer and resolves its future, even when jobs finish out of order.

On the worker, `WebJobThread::pumpTasks()` drains queued commands until the queue is empty or the 2 ms budget expires between commands. It then invokes the installed backend-flush callback and yields before another batch. A single command or the flush can take longer than 2 ms. Completions are posted asynchronously through the module-lifetime callback queue. Drawing can run between batches, so a sequence of queued commands can span frames.

The net effect is that Dart code can `await` a Filament call as if it were synchronous, but the actual GL work happens on the worker where the canvas lives.

### Render loop

`FFIRenderManager.render()` selects the entry point using `FILAMENT_WASM`.

- **Native** awaits the pass-wide boolean via `RenderManager_renderWithSubmissionResultJobThread`. Flutter uses `RenderManager_renderTrackingViewsJobThread` when it has presentation targets to track.
- **Web** keeps `RenderManager_renderJobThread` and returns no submission result. In worker mode the call completes immediately and drawing runs independently. In main-thread mode the call drives the render manager's tick.

Each web render manager applies its own FPS gate before animation updates and
drawing. A target of zero is unlimited. Pause changes reset that gate on the
owning thread so rendering can resume promptly. Backend commands and release callbacks are
processed even when drawing is paused or `beginFrame` rejects. The command
pump also flushes backend work after each batch, so uploads can progress when
browser animation-frame callbacks stop arriving.

`RenderManager::startFrameLoop()` schedules browser `requestAnimationFrame` callbacks on the engine's worker. Each callback calls `tick()` and schedules the next request. Detaching or destroying the manager cancels its pending request on that same worker. Workers without `requestAnimationFrame` support use the previous timer fallback. `JobThread` does not reference `RenderManager`; the C API installs a generic after-batch callback to flush backend commands in main-thread mode. The same callback runs after worker command batches, so uploads can complete without drawing or browser animation frames.

`tick()`:

1. Runs `updateAnimationsAndPlugins(now)`.
2. For each attached swapchain: `renderSwapChainAt(i)` (beginFrame → render each view → endFrame).
3. **Always** calls `mEngine->execute()` — even if every `beginFrame` rejected.

All three steps happen in a single `tick()` invocation, matching the pre-refactor `RenderTicker::render()` pattern exactly. One frame per worker rAF = ~60fps at display vsync.

### Render loop invariants 

Two things about this loop are load-bearing and easy to break accidentally. Both were discovered through failed attempts to restructure it:

1. **`mEngine->execute()` runs every rAF, unconditionally.** Filament's WebGL backend queues commands in a backend command buffer; `execute()` drains it on the GL context. Skipping `execute()` when every `beginFrame` rejected (which seems like it should be a safe optimization — nothing was queued) stalls the backend entirely after startup. The command buffer needs to be drained each rAF regardless of whether a visible frame was produced.

2. **`beginFrame`, `endFrame`, and `execute` must all happen in the same `tick()` invocation.** Earlier attempts split these across ticks to fit a clean state machine ("tick N renders, tick N+1 executes"), to pipeline across frames (execute previous at top of tick, render next at bottom), or to schedule execute as a `setTimeout(0)` microtask. Every variation either hung, rejected every `beginFrame` after the first, or dropped rendering entirely. The pre-refactor shape — begin/render/end/execute inline under the RenderManager mutex — is the only arrangement empirically shown to work on this combination of emscripten pthreads + OffscreenCanvas + Filament WebGL backend. Don't try to pipeline or split these phases without first understanding why it broke before.

### Why web rendering does not wait for Dart frame requests

Dart's main-thread `_tick` and the render manager's worker callbacks run on independent browser animation frames. Gating worker rendering on a flag set by Dart could skip a frame whenever the worker ran first. The worker therefore renders on its own animation frames, without a request flag or exported request function.

The former request call also took the render-manager mutex on the browser main thread. A worker holding that mutex could be waiting for an upload callback on the main thread, creating a circular wait. Removing the unused call eliminates that path; pause uses an atomic flag so it does not wait for the worker either.

### Pause/resume on web

See [Pause/resume](#pauseresume) in the native lifecycle section — the invariant and the web-specific notes (`mRenderPaused`, `mEngine->execute()` staying unconditional, animation freeze) are documented together.

### Key files

- `thermion_dart/native/include/rendering/JobThread.hpp` — compile-time platform alias.
- `thermion_dart/native/src/rendering/NativeJobThread.cpp` — native FIFO worker and drain/join.
- `thermion_dart/native/web/src/cpp/WebJobThread.cpp` — browser pthread, command wakeups and asynchronous drain/exit.
- `thermion_dart/native/src/rendering/RenderManager.cpp` — `render()` (native), `tick()` (web).
- `thermion_dart/native/web/src/cpp/RenderManagerWeb.cpp` — manager-owned browser drawing requests and cancellation.
- `thermion_dart/native/src/c_api/ThermionDartJobThreadApi.cpp` — `*_JobThread` C shims + proxy-back callbacks.
- `thermion_dart/lib/src/filament/src/implementation/ffi_filament_app.dart` — `FFIFilamentApp.render()` branches on `FILAMENT_SINGLE_THREADED`.
- `thermion_dart/hook/build.dart` — web artifact download + `THERMION_WEB_LOCAL` override.

## Windows

TODO
