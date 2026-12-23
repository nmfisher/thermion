#pragma once

// Test-only diagnostic hooks.
//
// Deliberately kept OUTSIDE native/include/c_api so ffigen does not generate
// Dart/JS bindings for them: these are not part of the public C API. Native
// Dart tests look them up directly with an @Native declaration against the
// package:thermion_dart/thermion_dart.dart code asset.

#include <stdint.h>

#include "c_api/APIExport.h"
#include "c_api/APIBoundaryTypes.h"

#ifdef __cplusplus
extern "C"
{
#endif

    // Number of skin uploads (updateBoneMatrices calls) issued by the most
    // recent AnimationManager_update, across runtime bone animations and glTF
    // clip playback. Lock-free read of an atomic counter.
    EMSCRIPTEN_KEEPALIVE uint32_t AnimationManager_getLastUpdateSkinUploadCount(TAnimationManager *tAnimationManager);

#ifdef __cplusplus
}
#endif
