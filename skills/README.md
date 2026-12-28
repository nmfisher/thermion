# Thermion agent skills

Give a coding agent working Dart and Flutter examples, Filament material recipes
and a way to measure rendering quality on the devices your app supports.

## Install in an application

From the application root, set `THERMION` to a checkout matching your dependency.
Copy complete directories, including `references/`. For Codex use the project’s
`.agents/skills`. For Claude Code use `.claude/skills`. Other agents can read
the same `SKILL.md` files and relative references.

```sh
THERMION=/path/to/thermion
DEST=.agents/skills
mkdir -p "$DEST"
cp -R "$THERMION"/skills/thermion-* "$DEST/"
```

For a smaller install copy only the directories you need. A product viewer
benefits from materials, lighting, camera input, animation and performance.
Keep project-specific overrides separately so you can refresh the copies
after an upgrade. Start a new agent session and ask it to use the installed
skill by name. Inspect the first result for the right package version, asset
paths and target backend.

## Give the agent a concrete brief

> Use thermion-materials, thermion-animation and thermion-performance. Build a
> six-second looping metallic paint turntable. Keep a smooth clear coat over
> stable flakes. Show the same frame with flakes disabled and enabled. Target
> 60 fps on the available phone and provide a cheaper 30 fps fallback. Report
> the tested device, backend, physical resolution, p50 and p95 GPU times,
> missed frames, visual compromises and any hardware you could not test.

For a new effect, first establish a neutral reference frame, then test the
surface under motion. Use the [eight shader recipes](thermion-materials/references/shader-recipes.md)
and [GPU timing helper](thermion-performance/references/frame-samples.dart).
Preview at the target size and compare the same camera and animation timestamps.
Keep shader compilation, visual inspection and sustained performance measurements
separate in the report.

## Skill directory

| Skill | When to use it |
|---|---|
| [Getting started](thermion-getting-started/SKILL.md) | Viewer ownership, Flutter bootstrap, pure Dart setup, optional build helpers |
| [Materials](thermion-materials/SKILL.md) | PBR, texture upload, custom .mat compilation, layered paint and effect recipes |
| [Performance](thermion-performance/SKILL.md) | GPU timing, device budgets, instancing, dynamic resolution and fallbacks |
| [Animation](thermion-animation/SKILL.md) | Clip blending, procedural motion, shaders, bone poses, morphs and frame export |
| [Lighting](thermion-lighting/SKILL.md) | Shape, exposure, key and fill, environment lighting and backgrounds |
| [Shadows](thermion-shadows/SKILL.md) | Casters, receivers, shadow filters, bias, range and cascades |
| [Post-processing](thermion-post-processing/SKILL.md) | AA, bloom, tone mapping, color grading, fog and AO |
| [Camera and input](thermion-camera-input/SKILL.md) | Product framing, lenses, orbit and flight controls |
| [Loading glTF](thermion-loading-gltf/SKILL.md) | Resource paths, instances, bounds, visibility and teardown |
| [Geometry](thermion-geometry/SKILL.md) | Primitives, vertex attributes, winding, silhouette and bounds |
| [Transforms and hierarchy](thermion-transforms-hierarchy/SKILL.md) | Local and world matrices, pivot control, batching and parenting |
| [Picking and selection](thermion-picking-selection/SKILL.md) | High-DPI coordinates, asynchronous hits, highlights and gizmos |
| [Headless capture](thermion-headless-capture/SKILL.md) | Offscreen targets, PNG output and reproducible comparisons |

## Version and examples

Reviewed against Thermion Dart 0.8.0 on [develop at 0c6a74192](https://github.com/nmfisher/thermion/tree/0c6a74192)
with Filament 1.81.0. Check the resolved package, its `filamentVersion` and the
app's build flags when upgrading. Recompile custom materials with the matching
tool release. The headless examples use an internal FFI import that may move.

Copy the chosen Dart file into a package with `thermion_dart`. Pass the path
to the checkout’s `examples/assets` directory as indicated in the file header.
The layered-paint renderer takes a compiled package and an IBL instead. For
Flutter examples use `thermion_flutter` and `material_ui` and declare the listed
assets, including nested directories. The skills do not bundle the example
models, environment textures, platform engines or Filament tools.
