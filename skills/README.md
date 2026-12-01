# Thermion agent skills

Installable [agent skills](https://code.claude.com/docs/en/skills) that teach AI
assistants to write correct [Thermion](https://thermion.dev) code — the calls,
parameter names, and footguns that aren't guessable from a generic 3D API.

The skills include inline snippets and runnable references for Flutter
(`thermion_flutter`) and pure Dart (`thermion_dart`), including headless rendering.

## Install

Copy the skill directories you want into your project's `.claude/skills/` (or
your agent harness's equivalent):

```bash
cp -r path/to/thermion/skills/thermion-lighting  your_project/.claude/skills/
cp -r path/to/thermion/skills/thermion-animation your_project/.claude/skills/
# ...or all of them:
cp -r path/to/thermion/skills/. your_project/.claude/skills/
```

Each skill directory contains a `SKILL.md` (the instructions your agent reads)
and a `references/` folder with complete example programs.

## Skills

| Skill | Use it for |
|---|---|
| `thermion-getting-started` | First scene, viewer creation and ownership, glTF, lighting, and camera setup |
| `thermion-loading-gltf` | Loading glTF/GLB, `loadGltf` parameters, entity queries, bounding boxes, GPU instancing, cleanup, visibility layers |
| `thermion-transforms-hierarchy` | Positioning and moving objects — everything is `Matrix4` (there are no `setPosition`/`setRotation` helpers), scene-graph parenting, local vs world transforms |
| `thermion-lighting` | `DirectLight` sun/point/spot, light color & intensity units, IBL, skybox, background color/image |
| `thermion-shadows` | Enabling shadows, shadow types (PCF/VSM/DPCF/PCSS), per-light and per-renderable cast/receive, `ShadowOptions` and cascades |
| `thermion-animation` | glTF clip playback and scrubbing, Flutter scheduling and headless frame timing, morph targets, skeletal animation |
| `thermion-materials` | PBR ubershader (metallic/roughness/emissive/clearcoat/…), unlit & wireframe, parameter setters, textures, swapping materials on assets |
| `thermion-geometry` | Procedural geometry without glTF: `GeometryUtils` primitives, custom vertex/index buffers, `createGeometry` |
| `thermion-camera-input` | Camera `lookAt`/projection/exposure, orbit & free-flight controls, input handlers and sensitivity |
| `thermion-picking-selection` | Click/tap picking via `View.pick`, silhouette outlines, transform gizmos |
| `thermion-post-processing` | Post-processing toggle, anti-aliasing, bloom, color grading & tone mappers, fog, ambient occlusion |
| `thermion-headless-capture` | Native headless PNG capture, offline render loops, browser WebGPU offscreen rendering |

## Run the reference examples

Copy a Dart reference into a package that depends on `thermion_dart` and
run it from the package root. For example, run
`dart run dart-headless-minimal.dart /path/to/thermion/examples/assets`
after copying that file to the root. Set any required build flags in the
app package's `pubspec.yaml`.

For a Flutter reference, use it as the app's `lib/main.dart`, add
`thermion_flutter`, and copy the assets referenced by the example. Declare
each asset directory used by the example, including directories containing
external glTF resources, under `flutter.assets`.

## Version

These skills target [Thermion Dart 0.8.0](https://pub.dev/packages/thermion_dart/versions/0.8.0)
and [Thermion Flutter 0.8.0](https://pub.dev/packages/thermion_flutter/versions/0.8.0).
See [thermion.dev](https://thermion.dev) and the repository's `examples/`
directory for additional examples.
