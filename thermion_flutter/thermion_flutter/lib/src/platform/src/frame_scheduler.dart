import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show PlatformDispatcher;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kDebugMode, visibleForTesting;
import 'package:flutter/scheduler.dart';
import 'package:logging/logging.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/frame_profile.dart';
// ignore: implementation_imports
import 'package:thermion_dart/src/bindings/src/thermion_dart_ffi.g.dart'
    show
        FrameScheduler_finalize,
        FrameScheduler_startWithCallback,
        FrameScheduler_stop,
        FrameTickCallbackFunction,
        FrameScheduler_initDartApi,
        FrameScheduler_startWithPort,
        FrameScheduler_steadyClockUs;

/// Handler time available at the slower of the display rate and the FPS cap.
/// An unknown display rate falls back to 60 Hz. A nonpositive cap means uncapped.
int frameBudgetUs(double displayHz, int targetFps) {
  final hz = displayHz.isFinite && displayHz > 0 ? displayHz : 60.0;
  final effectiveFps = targetFps > 0 ? math.min(hz, targetFps) : hz;
  return (1000000 / effectiveFps).round();
}

/// Dispatches a frame handler from platform timing ticks via one of three
/// modes:
///
/// - **Direct tick** (release builds): native calls a Dart function
///   pointer via [ffi.NativeCallable.listener].
/// - **Port mode** (debug builds): native posts messages to a [ReceivePort].
///   Hot-restart safe — messages to dead ports are silently dropped.
/// - **Flutter-synced** (Linux): Flutter's persistent frame callback drives
///   the same Dart callback pipeline as the native display-link sources.
class FrameScheduler {
  FrameScheduler._({
    int Function()? sourceClockUs,
    int Function()? steadyClockUs,
  }) : _sourceClockUs = sourceClockUs ?? _timelineNowUs,
       _steadyClockUs = steadyClockUs ?? FrameScheduler_steadyClockUs;

  /// Supplies clocks that advance with the widget test binding's frame clock.
  @visibleForTesting
  FrameScheduler.forTesting({
    required int Function() sourceClockUs,
    required int Function() steadyClockUs,
  }) : this._(sourceClockUs: sourceClockUs, steadyClockUs: steadyClockUs);

  static int _timelineNowUs() => Timeline.now;
  final int Function() _sourceClockUs;
  final int Function() _steadyClockUs;

  static final FrameScheduler _instance = FrameScheduler._();

  /// Returns the process-wide singleton.
  static FrameScheduler get instance => _instance;

  /// Work dispatched once for each accepted timing tick, with a timestamp in
  /// nanoseconds on the native steady clock (not a date or wall-clock time).
  Future<void> Function(int frameTimeNanos)? _frameHandler;

  /// Bind the work dispatched for each accepted tick. Must be called before
  /// [start] or [startFlutterSynced].
  /// The handler receives nanoseconds on the native steady clock, suitable for
  /// passing directly to Thermion's render call.
  void setFrameHandler(Future<void> Function(int frameTimeNanos) handler) {
    _frameHandler = handler;
  }

  static final _logger = Logger("FrameScheduler");

  // Dart_InitializeApiDL is per-process; keep as static.
  static bool _dartApiInitialized = false;

  bool _active = false;
  bool _paused = false;
  bool _rendering = false;
  Completer<void>? _idle;
  int _handlerGeneration = 0;
  int _sourceGeneration = 0;

  /// True once [startFlutterSynced] has registered a persistent frame
  /// callback. In that mode the loop is driven by Flutter's frame clock
  /// and must be re-armed with [SchedulerBinding.scheduleFrame] on resume.
  bool _flutterSynced = false;
  bool _flutterTickCallbackRegistered = false;

  ffi.NativeCallable<FrameTickCallbackFunction>? _tickCallable;
  ReceivePort? _framePort;

  // Used as a Dart VM shutdown hook, NOT for garbage collection:
  // On macOS Cmd-Q (and sudden engine teardown), Flutter shuts down the Dart VM
  // without detaching plugins. If the native display link ticks our
  // NativeCallable.listener after VM shutdown, the process aborts in
  // DLRT_GetFfiCallbackMetadata.
  //
  // The Dart VM runs all attached NativeFinalizers during isolate-group
  // shutdown *before* tearing down FFI callbacks, so attaching this to a
  // static (never-GC'd) token guarantees FrameScheduler_stop() runs on quit
  // and can never fire mid-process on a background GC thread (e.g. if a
  // FrameScheduler.forTesting instance is collected). `ffi.nullptr` is passed
  // as the token because the C scheduler is a static singleton and needs no
  // instance pointer.
  static final _shutdownToken = _ShutdownToken();
  static final _shutdownStop = ffi.NativeFinalizer(
    ffi.Native.addressOf<ffi.NativeFinalizerFunction>(FrameScheduler_finalize),
  );
  static bool _shutdownStopAttached = false;

  int Function()? _targetFps;
  int _flutterAppliedFpsLimit = 0;
  int _nextFlutterFrameUs = 0;
  int _lastFlutterFrameUs = 0;

  int _diagFrameCount = 0;
  int _diagDropCount = 0;
  int _diagJankCount = 0;
  double _diagMaxFrameMs = 0;
  double _diagSumFrameMs = 0;
  final _diagStopwatch = Stopwatch();
  int _diagTransitSum = 0;
  int _diagTransitCount = 0;
  int _diagTransitMax = 0;

  bool get isActive => _active;
  bool get isPaused => _paused;
  bool get isRendering => _rendering;

  /// Waits for the current handler to finish or be invalidated by reset().
  /// Pause first if the caller also needs to prevent new frames.
  Future<void> whenIdle() {
    if (!_rendering) return Future<void>.value();
    return (_idle ??= Completer<void>()).future;
  }

  void _finishFrame() {
    _rendering = false;
    _idle?.complete();
    _idle = null;
  }

  // Monotonic count of handlers dispatched past both the framerate throttle
  // and in-flight guard. A dispatched handler is not necessarily a completed
  // render, so this counts started work rather than completions. Never resets,
  // unlike the rolling _diag* counters used for the periodic log line.
  int _dispatchedFrameCount = 0;

  /// Total number of frame handlers dispatched since the scheduler was
  /// created. Monotonic; sample deltas to measure dispatched frames per second.
  int get dispatchedFrameCount => _dispatchedFrameCount;

  /// Start the native scheduler. Picks port mode in debug builds on
  /// macOS/iOS/Android/Windows and a direct native callback otherwise.
  ///
  /// Idempotent: a no-op if already active. Guards against a rapid
  /// pause→resume (or an in-flight [start]) double-registering the
  /// callback/port and double-starting the native scheduler.
  ///
  /// [targetFps] supplies the current cap for slow-handler warnings. Native
  /// frame admission remains the responsibility of the frame source.
  Future<void> start({int Function()? targetFps}) async {
    if (_active) return;
    _active = true;
    _targetFps = targetFps;
    final generation = ++_sourceGeneration;
    if (!_shutdownStopAttached) {
      // Attach once to a static root so the finalizer only runs at isolate-
      // group shutdown, never during normal GC.
      _shutdownStop.attach(_shutdownToken, ffi.nullptr);
      _shutdownStopAttached = true;
    }

    final usePortMode =
        kDebugMode &&
        (Platform.isMacOS ||
            Platform.isIOS ||
            Platform.isAndroid ||
            Platform.isWindows);

    if (usePortMode) {
      await _initializePortMode();
    } else {
      _tickCallable = ffi.NativeCallable<FrameTickCallbackFunction>.listener((
        int timestamp,
      ) {
        if (generation == _sourceGeneration) _handleNativeFrameTick(timestamp);
      });
      FrameScheduler_startWithCallback(_tickCallable!.nativeFunction, 60);
    }
  }

  /// Drive the normal frame callback pipeline from Flutter's frame clock.
  ///
  /// Linux uses this because it has no reliable native display-link source
  /// synchronized with Flutter's compositor. Rendering itself is still owned
  /// by the handler installed with [setFrameHandler], just like every other
  /// mode.
  Future<void> startFlutterSynced({required int Function() targetFps}) async {
    if (_active) return;
    _active = true;
    _flutterSynced = true;
    _targetFps = targetFps;
    _lastFlutterFrameUs = 0;
    _flutterAppliedFpsLimit = 0;
    _nextFlutterFrameUs = 0;

    // Persistent callbacks cannot be unregistered. Register exactly once for
    // this isolate; stop/reset only deactivate it, and a later start reuses it.
    if (!_flutterTickCallbackRegistered) {
      SchedulerBinding.instance.addPersistentFrameCallback(
        _handleFlutterFrameTick,
      );
      _flutterTickCallbackRegistered = true;
    }
    SchedulerBinding.instance.scheduleFrame();

    _logger.info('Flutter-synced render loop started');
  }

  /// Stop the native scheduler and release the Dart-side callback/port.
  ///
  /// Safe to call when already stopped. Always calls the native stop —
  /// after hot restart the native scheduler may still be running with a
  /// dangling pointer from the previous isolate.
  void stop() {
    ++_sourceGeneration;
    _active = false;
    if (profileFrames) FrameProfiler.of(this).resetInterval();
    _flutterSynced = false;
    _targetFps = null;
    _flutterAppliedFpsLimit = 0;
    _nextFlutterFrameUs = 0;

    // Always stop native state even when Dart has just hot-restarted and no
    // longer remembers that the previous isolate started a scheduler.
    FrameScheduler_stop();

    _tickCallable?.close();
    _tickCallable = null;

    _framePort?.close();
    _framePort = null;
  }

  /// Stops all scheduler state and forgets pointers owned by the old engine.
  void reset() {
    stop();
    _paused = false;
    ++_handlerGeneration;
    _finishFrame();
    _frameHandler = null;
  }

  void pause() {
    _paused = true;
    if (profileFrames) FrameProfiler.of(this).resetInterval();
  }

  /// Clear the pause flag. In Flutter-synced mode this must also re-arm the
  /// frame callback: [pause] stops [_handleFlutterFrameTick] from scheduling
  /// the next frame, so without an explicit [SchedulerBinding.scheduleFrame]
  /// the loop would stay frozen after a background→foreground transition.
  void resume() {
    _paused = false;
    if (_active && _flutterSynced) {
      SchedulerBinding.instance.scheduleFrame();
    }
  }

  Future<void> _initializePortMode() async {
    if (!_dartApiInitialized) {
      FrameScheduler_initDartApi(ffi.NativeApi.initializeApiDLData);
      _dartApiInitialized = true;
    }

    _framePort = ReceivePort();
    _framePort!.listen((message) {
      if (message is List) {
        final frameTimeNanos = message[0] as int;
        final postTimeUs = message[1] as int;
        final recvTimeUs = FrameScheduler_steadyClockUs();
        final transitUs = recvTimeUs - postTimeUs;
        _diagTransitSum += transitUs;
        _diagTransitCount++;
        if (transitUs > _diagTransitMax) _diagTransitMax = transitUs;
        if (transitUs > 2000) {
          _logger.warning(
            '[PORT] transit=${(transitUs / 1000.0).toStringAsFixed(1)}ms',
          );
        }
        if (_diagTransitCount % 120 == 0) {
          final avgMs = _diagTransitSum / (_diagTransitCount * 1000.0);
          _logger.info(
            '[PORT] 120-frame transit avg=${(avgMs).toStringAsFixed(2)}ms '
            'max=${(_diagTransitMax / 1000.0).toStringAsFixed(1)}ms',
          );
          _diagTransitSum = 0;
          _diagTransitCount = 0;
          _diagTransitMax = 0;
        }
        _handleNativeFrameTick(frameTimeNanos);
      } else {
        _handleNativeFrameTick(message as int);
      }
    });

    final nativePort = _framePort!.sendPort.nativePort;
    FrameScheduler_startWithPort(nativePort, 60);

    _logger.info('Frame scheduler started in port mode (hot restart safe)');
  }

  void _handleNativeFrameTick(int frameTimeNanos) {
    // Framerate throttling for this path happens at the native source
    // (handleSourceTick skips rejected ticks before this is even called), so no
    // Dart-side gate here — only the handler in-flight guard below.
    _tryDispatchFrame(frameTimeNanos);
  }

  /// Applies the common active, pause, handler, and in-flight gates, then
  /// dispatches one frame handler. An optional source-specific gate can reject
  /// the tick before work starts (Linux uses it for target-FPS pacing).
  bool _tryDispatchFrame(int frameTimeNanos, {bool Function()? sourceGate}) {
    if (!_active || _paused) return false;
    if (_rendering) {
      // Keep only one handler/render in flight. Ticks arriving while Dart
      // or the render thread is still busy are dropped rather than queued.
      _diagDropCount++;
      return false;
    }
    final handler = _frameHandler;
    if (handler == null) {
      throw StateError(
        'FrameScheduler.setFrameHandler must be called before start',
      );
    }
    if (sourceGate != null && !sourceGate()) return false;

    unawaited(_runFrameHandler(handler, frameTimeNanos));
    return true;
  }

  /// Runs a dispatched frame handler and records diagnostics.
  Future<void> _runFrameHandler(
    Future<void> Function(int) handler,
    int frameTimeNanos,
  ) async {
    final generation = _handlerGeneration;
    _rendering = true;
    _dispatchedFrameCount++;
    try {
      if (profileFrames) {
        final profiler = FrameProfiler.of(this);
        profiler.recordFrameDispatch(frameTimeNanos ~/ 1000, _steadyClockUs());
      }
      _diagStopwatch
        ..reset()
        ..start();
      await handler(frameTimeNanos);
      if (generation != _handlerGeneration) return;
      final elapsedUs = _diagStopwatch.elapsedMicroseconds;
      if (profileFrames) {
        FrameProfiler.of(this).record('frame-handler', elapsedUs);
      }
      final frameMs = elapsedUs / 1000.0;
      _diagFrameCount++;
      _diagSumFrameMs += frameMs;
      if (frameMs > _diagMaxFrameMs) _diagMaxFrameMs = frameMs;
      final displayHz =
          PlatformDispatcher.instance.implicitView?.display.refreshRate ?? 60.0;
      final budgetUs = frameBudgetUs(displayHz, _targetFps?.call() ?? 0);
      if (frameMs > budgetUs / 1000) {
        _diagJankCount++;
        _logger.warning(
          '#$_diagFrameCount JANK renderFrame=${frameMs.toStringAsFixed(1)}ms '
          'budget=${(budgetUs / 1000).toStringAsFixed(1)}ms',
        );
      }
      if (_diagFrameCount % 120 == 0) {
        final avgMs = _diagSumFrameMs / 120.0;
        _logger.info(
          '120-frame avg=${avgMs.toStringAsFixed(1)}ms '
          'max=${_diagMaxFrameMs.toStringAsFixed(1)}ms '
          'jank=$_diagJankCount drop=$_diagDropCount',
        );
        _diagJankCount = 0;
        _diagDropCount = 0;
        _diagMaxFrameMs = 0;
        _diagSumFrameMs = 0;
      }
    } catch (error, stack) {
      _logger.warning('Frame render error: $error', error, stack);
    } finally {
      // reset() can install and dispatch a new handler before this one ends.
      if (generation == _handlerGeneration) {
        _diagStopwatch.stop();
        _finishFrame();
      }
    }
  }

  void _handleFlutterFrameTick(Duration _) {
    if (!_active || !_flutterSynced || _paused) return;
    // The callback argument is Flutter's animation clock: timeDilation and
    // resetEpoch change its rate/epoch. Rendering and FPS pacing need the raw
    // engine timestamp instead.
    final timeStamp = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final sourceFrameUs = timeStamp.inMicroseconds;

    // On the VM, Flutter's engine frame clock and Timeline.now both use
    // Dart_TimelineGetMicros. Sample that clock alongside native steady time
    // and subtract the frame's age, including time spent waiting for Dart.
    // Sampling each tick avoids retaining a delayed first callback's offset
    // and accounts for clock offsets that change across suspend/resume.
    final sourceNowUs = _sourceClockUs();
    final steadyNowUs = _steadyClockUs();
    var frameTimeUs = steadyNowUs;
    if (sourceFrameUs > 0 && sourceFrameUs <= sourceNowUs) {
      final ageUs = sourceNowUs - sourceFrameUs;
      if (ageUs <= steadyNowUs) frameTimeUs -= ageUs;
    }
    // A missing/future timestamp falls back to now, as in native FrameTimeMapper.
    // Clock sampling and recovery must never make animation time go backwards.
    frameTimeUs = math.max(_lastFlutterFrameUs, frameTimeUs);
    _lastFlutterFrameUs = frameTimeUs;
    _tryDispatchFrame(
      frameTimeUs * 1000,
      sourceGate: () => _admitFlutterTickAtTargetFps(timeStamp),
    );
    SchedulerBinding.instance.scheduleFrame();
  }

  /// Applies the same absolute-deadline pacing used by the native frame
  /// sources. The deadline advances only when a frame can actually run, so a
  /// slow render does not consume future frame slots while it is in flight.
  bool _admitFlutterTickAtTargetFps(Duration timeStamp) {
    final fps = _targetFps?.call() ?? 0;
    if (fps <= 0) {
      _flutterAppliedFpsLimit = 0;
      _nextFlutterFrameUs = 0;
      return true;
    }

    final frameTimeUs = timeStamp.inMicroseconds;
    final intervalUs = math.max(1, 1000000 ~/ fps);
    const toleranceUs = 1000;

    if (_flutterAppliedFpsLimit != fps || _nextFlutterFrameUs == 0) {
      _flutterAppliedFpsLimit = fps;
      _nextFlutterFrameUs = frameTimeUs;
    }

    if (_nextFlutterFrameUs > frameTimeUs &&
        _nextFlutterFrameUs - frameTimeUs > toleranceUs) {
      return false;
    }

    if (_nextFlutterFrameUs <= frameTimeUs) {
      final missedIntervals =
          (frameTimeUs - _nextFlutterFrameUs) ~/ intervalUs + 1;
      _nextFlutterFrameUs += missedIntervals * intervalUs;
    } else {
      _nextFlutterFrameUs += intervalUs;
    }
    return true;
  }
}

final class _ShutdownToken implements ffi.Finalizable {}
