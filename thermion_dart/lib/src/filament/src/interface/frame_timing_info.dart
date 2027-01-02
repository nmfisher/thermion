/// Timing for one frame the renderer has processed, as reported by
/// Filament's `Renderer::getFrameInfoHistory`.
///
/// Times are nanoseconds on the native steady clock, the same time base as
/// the frame scheduler's frame timestamps. A field is null when the backend
/// does not report it or has not reported it yet.
class FrameTimingInfo {
  /// Filament's sentinel for a value the backend does not support.
  static const _unsupported = -1;

  /// Filament's sentinel for a value the backend has not reported yet.
  static const _pending = -2;

  /// Monotonically increasing frame identifier.
  final int frameId;

  /// Time the GPU spent on this frame.
  final int? gpuFrameDurationInNanos;

  /// [gpuFrameDurationInNanos] after Filament's noise filtering.
  final int? denoisedGpuFrameDurationInNanos;

  /// When `Renderer::beginFrame` ran for this frame.
  final int? beginFrameInNanos;

  /// When `Renderer::endFrame` ran for this frame.
  final int? endFrameInNanos;

  /// When the backend thread started processing this frame.
  final int? backendBeginFrameInNanos;

  /// When the backend thread finished processing this frame.
  final int? backendEndFrameInNanos;

  /// When the GPU finished this frame.
  final int? gpuFrameCompleteInNanos;

  /// VSYNC time of this frame.
  final int? vsyncInNanos;

  /// Actual presentation time of this frame.
  final int? displayPresentInNanos;

  /// Deadline for queuing a frame.
  final int? presentDeadlineInNanos;

  /// Display refresh interval.
  final int? displayPresentIntervalInNanos;

  /// Time between start of composition and expected present time.
  final int? compositionToPresentLatencyInNanos;

  /// Time between vsync and the system's expected presentation time.
  final int? expectedPresentLatencyInNanos;

  /// Frame scheduling callback entry time.
  final int? frameScheduleTimeInNanos;

  const FrameTimingInfo({
    required this.frameId,
    this.gpuFrameDurationInNanos,
    this.denoisedGpuFrameDurationInNanos,
    this.beginFrameInNanos,
    this.endFrameInNanos,
    this.backendBeginFrameInNanos,
    this.backendEndFrameInNanos,
    this.gpuFrameCompleteInNanos,
    this.vsyncInNanos,
    this.displayPresentInNanos,
    this.presentDeadlineInNanos,
    this.displayPresentIntervalInNanos,
    this.compositionToPresentLatencyInNanos,
    this.expectedPresentLatencyInNanos,
    this.frameScheduleTimeInNanos,
  });

  /// Maps the raw values of one Filament `FrameInfo` record, replacing its
  /// unsupported and pending sentinels with null. Filament reports a zero
  /// [gpuFrameComplete] when the backend does not record it.
  factory FrameTimingInfo.fromNative({
    required int frameId,
    required int gpuFrameDuration,
    required int denoisedGpuFrameDuration,
    required int beginFrame,
    required int endFrame,
    required int backendBeginFrame,
    required int backendEndFrame,
    required int gpuFrameComplete,
    int vsync = _unsupported,
    int displayPresent = _unsupported,
    int presentDeadline = _unsupported,
    int displayPresentInterval = _unsupported,
    int compositionToPresentLatency = _unsupported,
    int expectedPresentLatency = _unsupported,
    int frameScheduleTime = _unsupported,
  }) {
    return FrameTimingInfo(
      frameId: frameId,
      gpuFrameDurationInNanos: _reported(gpuFrameDuration),
      denoisedGpuFrameDurationInNanos: _reported(denoisedGpuFrameDuration),
      beginFrameInNanos: _reported(beginFrame),
      endFrameInNanos: _reported(endFrame),
      backendBeginFrameInNanos: _reported(backendBeginFrame),
      backendEndFrameInNanos: _reported(backendEndFrame),
      gpuFrameCompleteInNanos: gpuFrameComplete == 0 ? null : _reported(gpuFrameComplete),
      vsyncInNanos: _reported(vsync),
      displayPresentInNanos: _reported(displayPresent),
      presentDeadlineInNanos: _reported(presentDeadline),
      displayPresentIntervalInNanos: _reported(displayPresentInterval),
      compositionToPresentLatencyInNanos: _reported(compositionToPresentLatency),
      expectedPresentLatencyInNanos: _reported(expectedPresentLatency),
      frameScheduleTimeInNanos: _reported(frameScheduleTime),
    );
  }

  static int? _reported(int value) => value == _unsupported || value == _pending ? null : value;

  @override
  String toString() =>
      'FrameTimingInfo(frameId: $frameId, gpuFrameDurationInNanos: $gpuFrameDurationInNanos, '
      'denoisedGpuFrameDurationInNanos: $denoisedGpuFrameDurationInNanos, '
      'beginFrameInNanos: $beginFrameInNanos, endFrameInNanos: $endFrameInNanos, '
      'backendBeginFrameInNanos: $backendBeginFrameInNanos, backendEndFrameInNanos: $backendEndFrameInNanos, '
      'gpuFrameCompleteInNanos: $gpuFrameCompleteInNanos, vsyncInNanos: $vsyncInNanos, '
      'displayPresentInNanos: $displayPresentInNanos, presentDeadlineInNanos: $presentDeadlineInNanos, '
      'displayPresentIntervalInNanos: $displayPresentIntervalInNanos, '
      'compositionToPresentLatencyInNanos: $compositionToPresentLatencyInNanos, '
      'expectedPresentLatencyInNanos: $expectedPresentLatencyInNanos, '
      'frameScheduleTimeInNanos: $frameScheduleTimeInNanos)';
}
