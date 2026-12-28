# Profiling frame time

Use these CPU timings to investigate long gaps between frames. Each stage
reports its own p50, p95 and p99 in microseconds after 120 observations, then
starts a new batch. Both switches default to off and work independently.

## Dart and Flutter

Run `flutter run --profile --dart-define=THERMION_PROFILE_FRAMES=true` or
`dart run -DTHERMION_PROFILE_FRAMES=true bin/main.dart`. If your app already
collects INFO logs, look for the `FrameProfiler` logger. Otherwise, install
this listener once at startup using `package:logging/logging.dart`.

```dart
Logger.root.level = Level.INFO;
Logger.root.onRecord.where((event) => event.loggerName == 'FrameProfiler').listen((event) => print(event.message));
```

The Flutter scheduler samples accepted ticks. A tick can start a handler even
when Filament subsequently declines every swapchain. On timer-based frame
sources, the tick timestamp substitutes for vsync.

| Stage | Start and end |
| --- | --- |
| `frame-interval` | Between the source timestamps of consecutive dispatched Flutter handlers. Includes dropped ticks and pacing gaps. Pausing or stopping resets the previous timestamp. |
| `vsync-to-Dart` | Source timestamp to entry into the dispatched Flutter handler, including delivery and scheduling delays. |
| `frame-handler` | Invocation to successful return of the scheduled handler, including any work it awaits after rendering. |
| `vsync-to-render-completion` | Source timestamp to resolution of the Dart render future for a confirmed submission, before Flutter texture publication. |
| `hook.<id> …` | Invocation to completion of one request-frame hook, including awaits and failures. Each hook has its own window per app. |
| `input-to-render-request` | Most recent delegate input before the app starts a render pass through the end of that pass's hooks, just before requesting the render. Input arriving during a hook is retained for the next request. |

Input timing measures the age of an event. It cannot establish whether that
event changed the submitted image. Dart hook and input samples can include
manual calls to `render()`. The Flutter scheduler metrics exclude those calls.

## Native render thread

In the consuming application's `pubspec.yaml`, add the flag under the existing
hook settings and rebuild the app. Look for `[frames]` in the native logs.
This switch applies to the native library built by the hook. It does not
rebuild the precompiled web engine.

```yaml
hooks:
  user_defines:
    thermion_dart:
      profile_frames: true
```

| Stage | Start and end |
| --- | --- |
| `render-queue-wait` | Enqueuing the render job to the start of its execution on the job thread. |
| `animation` | Updating all animation managers in one pass, before plugin updates. |
| `plugin.<name>` | One registered plugin's update. Each thread tracks up to 64 plugin names individually and groups further names under `other-plugins`. |
| `beginFrame` | Admission call for one eligible swapchain, including refusals. `rejected` counts refusals in this batch. |
| `draw+endFrame` | Drawing the views of one admitted swapchain through the return of `endFrame()`. |

## Reading the output

For example, a 60 Hz display gives a frame about 16,667 microseconds.

```text
frame-interval (us) p50=16667 p95=33333 p99=50000
vsync-to-Dart (us) p50=240 p95=450 p99=730
[frames] render-queue-wait (us) p50=110 p95=18200 p99=22100
[frames] beginFrame (us) p50=90 p95=260 p99=410 rejected=3/120
```

Here, delivery to Dart is quick, but queue wait alone sometimes exceeds a
display period. Inspect work already queued on the job thread. The rejection
count describes swapchain admission attempts. Multiple swapchains can produce
several observations per handler, and rejected ones produce no draw sample.

Compare the distributions separately. Adding percentiles double-counts
overlapping work and combines different observations. For example,
`vsync-to-render-completion` includes delivery, hooks and native execution.
These timings cannot show GPU completion or when the display presented an
image. Profiling and logging also add overhead. Disable both flags for a
baseline run.
