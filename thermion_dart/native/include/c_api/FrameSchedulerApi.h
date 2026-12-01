#pragma once

#include "APIBoundaryTypes.h"

#ifdef __cplusplus
namespace thermion
{
    extern "C"
    {
#endif
        // Nanoseconds in the native steady-clock time base, not wall-clock time.
        // Display sources estimate vsync time; missing Apple timing metadata and
        // timer sources use delivery time. Forward this value to render work to
        // retain source timing. See rendering/FrameScheduler.hpp for the contract.
        typedef void (*FrameTickCallback)(uint64_t frameTimeNanos);

        EMSCRIPTEN_KEEPALIVE void FrameScheduler_startWithCallback(FrameTickCallback tickCallback, int targetFps);
        EMSCRIPTEN_KEEPALIVE void FrameScheduler_stop();

        // Adapter around FrameScheduler_stop() matching Dart's NativeFinalizer
        // callback signature `void (*)(void*)` (calling 0-arg FrameScheduler_stop
        // through a `void (*)(void*)` function pointer is UB in C/C++).
        //
        // `token` is unused because FrameSchedulerApi manages a single static
        // scheduler instance rather than an opaque handle.
        EMSCRIPTEN_KEEPALIVE void FrameScheduler_finalize(void* token);

        EMSCRIPTEN_KEEPALIVE int FrameScheduler_initDartApi(void* data);
        EMSCRIPTEN_KEEPALIVE void FrameScheduler_startWithPort(int64_t port, int targetFps);

        EMSCRIPTEN_KEEPALIVE void FrameScheduler_setTargetFps(int fps);

        EMSCRIPTEN_KEEPALIVE int64_t FrameScheduler_steadyClockUs();

#ifdef __cplusplus
    }
}
#endif
