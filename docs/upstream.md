# Upstream Issues

## Filament WebGPU Blitter: blending enabled on non-blendable formats

**Repository:** google/filament
**Status:** Unfiled
**Date:** 2026-06-07

### Summary

The WebGPU `WebGPUBlitter::createRenderPipeline` creates render pipelines with blending enabled unconditionally. When the destination texture format is non-blendable (e.g. `RGBA32Float`), Dawn rejects the pipeline with:

```
VALIDATION Blending is enabled but color format (TextureFormat::RGBA32Float) is not blendable.
 - While validating targets[0] framebuffer output.
 - While validating fragment state.
 - While calling [Device "graphics_device"].CreateRenderPipeline([RenderPipelineDescriptor ""blitLow""]).
```

This invalidates the command buffer, causing any subsequent operations in the same encoder (including `CopyTextureToBuffer` for `readPixels`) to be silently discarded.

### Affected Code

- `filament/backend/src/webgpu/WebGPUBlitter.cpp` — `createRenderPipeline()` constructs `wgpu::ColorTargetState` without disabling blending for non-blendable destination formats.

### Reproduction

1. Create a headless WebGPU swapchain (format: `RGBA8Unorm`).
2. Request `readPixels` with `PixelDataType::FLOAT` (maps to `RGBA32Float`).
3. `conversionNecessary()` detects format mismatch (`RGBA8Unorm` != `RGBA32Float`).
4. Blitter creates an intermediate `RGBA32Float` staging texture and attempts to create a render pipeline with blending enabled against it.
5. Dawn validation rejects the pipeline → command encoder becomes invalid → staging buffer stays empty → pixel buffer is all zeros.

Also reproducible when reading from an `RGBA32Float` render target (e.g. a user-created `TextureFormat.RGBA32F` used as a color attachment), since the blit destination inherits the non-blendable format.

### Suggested Fix

In `WebGPUBlitter::createRenderPipeline()`, check whether the destination format supports blending using `wgpu::TextureFormat::supportsBlend()` (or check `wgpu::TextureFormat` capabilities). When the format is not blendable, set `colorTargetState.blend = nullptr` (no blending) instead of the default blended state.

Alternatively, the readback path in `readTextureToBuffer` could avoid the blit entirely when the only difference is the channel type (e.g., normalized vs. float) by using `CopyTextureToBuffer` directly and handling the type conversion on the CPU side.

### Workaround

Match the pixel data format/type to the source texture format to avoid triggering the conversion blit:
- For headless swapchains (RGBA8Unorm): use `PixelDataFormat::RGBA` + `PixelDataType::UBYTE`.
- Avoid `PixelDataType::FLOAT` when reading from non-float textures.
- Avoid RGBA32Float render targets when readback is needed.

---

## Filament RenderTarget: Sampleable Depth Attachment Empty After Translucent or MSAA Blit

**Repository:** google/filament
**Version Observed:** v1.81.0
**Status:** Unfiled
**Date:** 2026-12-27

### Summary

When a `View` renders to an offscreen `RenderTarget` that has a `SAMPLEABLE` `DEPTH32F` attachment with post-processing disabled, the depth attachment receives the scene's depth only when `View::BlendMode::OPAQUE` and single-sample rendering (`samples == 1`) are both active. Enabling MSAA (`samples > 1`) or setting `View::BlendMode::TRANSLUCENT` causes Filament to render into an internal render target and blit only color to the user's `RenderTarget`, leaving the external depth attachment at zero.

| View blend mode | Samples | External `DEPTH32F` populated? |
|---|---:|---|
| `OPAQUE` | 1 | Yes |
| `OPAQUE` | 4 | No (zeros) |
| `TRANSLUCENT` | 1 | No (zeros) |
| `TRANSLUCENT` | 4 | No (zeros) |

This reproduces directly in standalone C++ against Filament v1.81.0's static libraries (without Thermion), including when the depth attachment is primed beforehand with a different gradient.

### Affected Code

- `filament/src/details/Renderer.cpp` — internal MSAA/translucent render passes resolve/blit color to the final external `RenderTarget`, omitting a corresponding depth resolve/blit into `RenderTarget::AttachmentPoint::DEPTH`.
- `filament/include/filament/RenderTarget.h` — documents disabling post-processing and setting `Texture::Usage::SAMPLEABLE`, without calling out the `BlendMode::TRANSLUCENT` and MSAA constraints.

### Suggested Upstream Fix

Document the exact supported combinations in `RenderTarget.h`, and consider an opt-in resolved scene-depth output (or depth resolve/blit into `AttachmentPoint::DEPTH` when `Usage::SAMPLEABLE` is set on the external depth attachment).

### Workaround in Thermion

- To sample the hardware `DEPTH32F` attachment directly, explicitly configure the producing view with `view.setPostProcessing(false)`, `view.setBlendMode(BlendMode.opaque)`, and `view.setAntiAliasing(false, false, false)` (note that `FilamentApp.createView()` defaults to `BlendMode.transparent`), and sample with a `NEAREST` filter (`compareMode: TextureCompareMode.NONE`).
- When MSAA or `BlendMode.transparent` is required, render linear eye distance or clip depth into a dedicated single-channel `TextureFormat.R32F` color render target pass (for example using `BuiltInMaterial.linearDepth` or a custom eye-depth material).
