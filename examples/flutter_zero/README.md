# flutter_zero_basic

Thermion in a **Flutter Zero** app: plain Dart with no widgets or
`dart:ui`, using raw SDL3 (`package:sdl3`) for windowing and input, and
`thermion_dart` (not `thermion_flutter`) for rendering. On Linux it runs as
a standalone `dart` process; on macOS it runs inside the Flutter Zero
engine's macOS runner (see [Why macOS needs the Flutter Zero
runner](#why-macos-needs-the-flutter-zero-runner)).

Opens an 800×600 window, hands the window's backing native surface to
Filament, and renders a lit cube under an orbiting perspective camera at
60 fps. Escape or closing the window quits.

It is the windowed peer of `examples/dart/cli_headless`, and shows the app
model popularized by the
[`flutter_zero`](https://github.com/nmfisher/flutter_zero) project. The
Dart code depends only on `sdl3` + `thermion_dart`; the `macos/` runner
needs the Flutter Zero SDK to build.

## What it demonstrates

1. Booting the Filament backend against an externally-owned native surface
   (`CAMetalLayer` on macOS, X11 `Window` XID on Linux/X11).
2. `FFIFilamentApp.create()` + `createSwapChain()` + `ThermionViewerFFI`
   wired together without any Flutter machinery.
3. Continuous rendering driven by Thermion's port-based `FrameScheduler`
   coexisting with SDL3 event polling on the Dart event loop.
4. A full teardown path (scheduler stop → viewer/swapchain/app destroy →
   SDL shutdown).

## Requirements

- Dart SDK with native assets (3.10+; on by default — no experiment flag).
- A C/C++ toolchain: Thermion compiles its FFI glue locally and links
  against a precompiled Filament archive it downloads at build time.
- **macOS:** `brew install sdl3`, Xcode, and a local checkout of the
  [Flutter Zero SDK](https://github.com/nmfisher/flutter_zero) (the
  commands below use `$FLUTTER_ZERO` for its path).
- **Linux:** SDL3 ≥ 3.2 (Ubuntu 24.04's repos still ship SDL2 only — build
  SDL3 from source or use a distro that packages it), plus a Vulkan loader
  (`libvulkan1`) and Mesa's llvmpipe for headless/software rendering.

## Running

### macOS

```sh
cd examples/flutter_zero
$FLUTTER_ZERO/bin/flutter run -d macos
```

Smoke test that exits by itself after 120 frames:

```sh
$FLUTTER_ZERO/bin/flutter run -d macos --dart-entrypoint-args=--frames=120
```

`dart run lib/main.dart` does **not** work on macOS: it fails with
`Failed to initialize SDL: No available video device`.

### Linux

```sh
cd examples/flutter_zero
dart pub get
dart run lib/main.dart
```

Headless under Xvfb (Linux):

```sh
xvfb-run -s "-screen 0 800x600x24" dart run lib/main.dart
```

Smoke test that exits by itself after 120 frames (useful for CI):

```sh
xvfb-run -s "-screen 0 800x600x24" dart run lib/main.dart --frames=120
```

Expected output: a window (or Xvfb framebuffer) with a dark background and
a lit cube, and one `frame N` line per second on stdout (`frame 60`,
`frame 120`, …). Escape, closing the window, or `--frames` triggers
`Shutting down...` then `Goodbye!`.

Verified headless on Linux x86_64 (Ubuntu 24.04, Xvfb + llvmpipe software
Vulkan, SDL 3.4.14 built from source, `sdl3` 2.11.0): the app boots,
renders at ~60 fps, and shuts down cleanly.
Verified on macOS arm64 (Apple M2 Pro, Metal, Homebrew SDL 3.4.20,
Flutter Zero engine with Dart 3.13.0-beta) via `flutter run -d macos`:
renders at 60 fps and shuts down cleanly on Escape, SIGTERM, or
`--frames`.

## Why macOS needs the Flutter Zero runner

AppKit, and SDL3's Cocoa video driver with it, only works on the process
main thread. Standalone `dart` runs `main()` on a VM worker thread, and
nothing services the main thread's run loop or dispatch queue, so
`SDL_Init(SDL_INIT_VIDEO)` fails with "No available video device". The
standalone VM has no option to change this.

Flutter Zero runs all Dart code on the platform (main) thread, so the
same `main.dart` works unchanged inside its macOS runner (`macos/`, taken
from Flutter Zero's `thermion_basic` example). Two runner details matter:

- The app sandbox is off in `DebugProfile.entitlements` so `dlopen` can
  reach `/opt/homebrew/lib/libSDL3.dylib`. For a sandboxed release build,
  bundle the dylib into `Contents/Frameworks/` instead.
- `AppDelegate.applicationShouldTerminateAfterLastWindowClosed` returns
  `false`. Otherwise destroying the SDL window makes AppKit terminate the
  app (and the engine) while Dart is still inside `SDL_Quit`, which
  crashes. Instead, `main.dart` calls `exit(0)` once teardown is done.

## The Flutter Zero model, in brief

- One plain Dart `main()` — no `runApp`, no widgets, no Flutter engine.
- Windowing/input come from a native library (here SDL3) bound via FFI.
- Rendering talks to Thermion's native layer directly
  (`thermion_dart`'s FFI implementation), not through a Flutter plugin.

## Frames are NOT auto-driven — you must schedule them

This is the single most important thing to know when using Thermion
without Flutter. `setRendering(true)` only attaches a view to a swapchain;
it does **not** start a render loop. Something must call
`FilamentApp.instance!.render()` once per frame:

- Under Flutter, Thermion hooks the engine's vsync, so this is easy to miss.
- In a Flutter Zero app *you* own frame pacing. This example uses the
  port-based `FrameScheduler`: `FrameScheduler_startWithPort` spawns a
  native scheduler thread that posts one tick per frame to a Dart
  `ReceivePort` at the requested fps; the listener pumps SDL events,
  updates the camera, and calls `render()`. The same pattern is used by
  `examples/dart/cli_windows`.
- The alternative is a scheduler synced to your UI/compositor pulse if you
  build one — any mechanism that calls `render()` on a steady cadence works.

## Implementation notes

- **macOS Metal layer.** The `sdl3` 2.8–2.11 Dart bindings for
  `SDL_Metal_CreateView` / `SDL_Metal_GetLayer` have broken C signatures
  (they declare `Void` returns and drop the view argument), so `main.dart`
  looks both symbols up with `DynamicLibrary.open(...)` and calls them with
  the correct signatures.
- **Linux X11.** Filament's stock Vulkan platform on Linux interprets the
  swapchain handle as an X11 `Window` XID (see `filament/SwapChain.h`).
  SDL3 exposes it via `SDL_PROP_WINDOW_X11_WINDOW_NUMBER`. Wayland and
  Windows would need their own glue.
- **Build mode.** `pubspec.yaml` sets `hooks.user_defines.thermion_dart.mode:
  release` because Thermion only publishes prebuilt Linux Filament binaries
  in release mode (macOS has both). See the notes in
  `thermion_dart/hook/build.dart`.