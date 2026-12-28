import 'package:thermion_dart/src/filament/src/interface/native_handle.dart';
import 'package:thermion_dart/thermion_dart.dart';

/// Describes a [View] registered for rendering against a [SwapChain].
///
/// Attachments are ordered independently for each swapchain. They remain in
/// the attachment list when [renderable] is false, allowing rendering to be
/// suspended without losing the association or render order.
class ViewAttachment {
  /// The attached view.
  final View view;

  /// The view's position in the swapchain's render sequence.
  ///
  /// Lower values render first. The relative order of attachments with the
  /// same value is unspecified.
  final int order;

  /// Whether [view] is currently submitted when its swapchain is rendered.
  ///
  /// This does not describe scene visibility and does not affect the view's
  /// render target. A non-renderable view is still attached.
  final bool renderable;

  const ViewAttachment({required this.view, required this.order, required this.renderable});

  @override
  bool operator ==(Object other) =>
      other is ViewAttachment && other.view == view && other.order == order && other.renderable == renderable;

  @override
  int get hashCode => Object.hash(view, order, renderable);

  @override
  String toString() => 'ViewAttachment(view: $view, order: $order, renderable: $renderable)';
}

/// Coordinates frame submission for the views and swapchains owned by a
/// [FilamentApp].
///
/// A swapchain identifies a surface that can begin and end a frame. A view
/// describes what Filament should render. [attach] associates the two so that
/// [render] can submit the view between that swapchain's begin/end-frame
/// calls. Multiple views can be attached to the same swapchain and are
/// submitted in ascending [ViewAttachment.order]. A view may also be attached
/// to more than one swapchain.
///
/// Attachment controls *when* a view is submitted; it does not control *where*
/// the view draws. The latter is determined by [View.setRenderTarget] (or by
/// the swapchain when the view has no render target). Attaching or detaching a
/// view never changes its render target.
///
/// Renderability is separate from attachment. [setRenderable] temporarily
/// excludes a view from every swapchain to which it is attached, while
/// preserving those associations and their ordering. This is useful for
/// optional passes such as overlays, which should be cheap to suspend and
/// resume without rebuilding their resources.
///
/// For each rendered frame, the manager advances registered animations and
/// plugins once, then renders every swapchain that has at least one renderable
/// view. [FilamentApp.render] is the usual entry point because it runs Dart
/// request-frame hooks before delegating here.
///
/// The manager tracks associations but does not own the attached [View] or
/// [SwapChain] objects. Detach them before destroying those resources. Calls
/// that mutate attachment state are asynchronous because the updated view
/// lists must be synchronized with the render thread.
abstract class RenderManager<T> extends NativeHandle<T> {
  /// Number of frames submitted by this manager since it was created.
  ///
  /// Starts at zero. Each [render] pass or web worker tick that submits at
  /// least one swapchain adds one, regardless of the number of views or
  /// swapchains. Skipped passes, captures and standalone view renders are
  /// excluded. Submission does not guarantee GPU completion or presentation.
  ///
  /// Reading the count once teardown begins throws a [StateError].
  ///
  /// To measure submitted frames per second, sample the same live manager
  /// twice while the app is rendering.
  ///
  /// ```dart
  /// final manager = app.renderManager;
  /// final before = manager.submittedFrameCount;
  /// final elapsed = Stopwatch()..start();
  /// await Future<void>.delayed(const Duration(seconds: 1));
  /// final submitted = manager.submittedFrameCount - before;
  /// final fps = submitted * Duration.microsecondsPerSecond / elapsed.elapsedMicroseconds;
  /// ```
  int get submittedFrameCount;

  /// Associates [view] with [swapChain] for future calls to [render].
  ///
  /// Views with lower [renderOrder] values are submitted first. Attaching the
  /// same view to the same swapchain again updates its order rather than
  /// creating a duplicate attachment. Existing attachments to other
  /// swapchains are unaffected.
  ///
  /// A view is renderable by default unless a previous [setRenderable] call
  /// set its state before attachment. This method does not modify the view's
  /// render target or take ownership of either object.
  ///
  /// The current native manager supports at most 255 renderable views per
  /// swapchain; synchronizing more than 255 renderable views on a single
  /// swapchain throws a [RangeError].
  Future attach(View view, SwapChain swapChain, {int renderOrder = 0});

  /// Replaces every view attachment on [swapChain] in one atomic state update.
  ///
  /// Any views currently attached to [swapChain] that are omitted from
  /// [attachments] are detached from [swapChain] (while retaining their
  /// per-view renderability settings and attachments to other swapchains). All
  /// entries in [attachments] are ordered by ascending `order` (preserving
  /// list order for equal `order` values; if a view appears more than once, the
  /// last entry wins) and synchronized with the render thread in a single
  /// update without intermediate detached states.
  ///
  /// Synchronizing more than 255 renderable views on [swapChain] throws a
  /// [RangeError].
  Future setAttachments(SwapChain swapChain, List<({View view, int order})> attachments);

  /// Atomically applies a batch of attachment additions/reorders and
  /// detachments on [swapChain] in one state update.
  ///
  /// Unlike [setAttachments], existing attachments on [swapChain] that are not
  /// listed in [attach] or [detach] remain untouched. Entries in [detach] are
  /// removed from [swapChain] before [attach] entries are applied, retaining
  /// per-view renderability settings and any attachments on other swapchains.
  /// All changes become visible to synchronous readers such as
  /// [getViewAttachments] and are synchronized with the render thread together,
  /// avoiding intermediate states where views are temporarily missing or
  /// reordered.
  ///
  /// Synchronizing more than 255 renderable views on [swapChain] throws a
  /// [RangeError].
  Future updateAttachments(
    SwapChain swapChain, {
    Iterable<({View view, int order})> attach = const [],
    Iterable<View> detach = const [],
  });

  /// Includes or excludes [view] from frame submission.
  ///
  /// The setting applies to every swapchain to which [view] is attached. A
  /// value of `false` preserves the view's associations, render order, render
  /// target, and scene; it only prevents this manager from submitting it.
  ///
  /// The requested state is retained when the view has not been attached yet,
  /// so callers can configure a view before its platform surface exists.
  /// Await the returned future before assuming the render thread sees the new
  /// view list.
  Future setRenderable(View view, bool renderable);

  /// Applies several per-view renderability changes as one state update.
  ///
  /// All entries are applied to local attachment state before the updated
  /// lists are synchronized with the render thread. Synchronous readers such
  /// as [getViewAttachments] therefore do not observe partially-updated
  /// combinations when related views, such as a group of composite passes,
  /// are enabled or disabled together.
  ///
  /// As with [setRenderable], settings are retained for views that are not yet
  /// attached and each setting applies across all attachments of that view.
  Future setRenderables(Map<View, bool> renderability);

  /// Enables or disables automatic mipmap generation immediately after [view]
  /// renders within a frame submission.
  ///
  /// When enabled, after [view] renders in [render], the web worker loop, or
  /// [FilamentApp.capture] (with `render: true`), Filament generates mipmaps
  /// for [view]'s color render target attachment before any subsequent view in
  /// the same frame samples it. Non-renderable views and targets without an
  /// eligible mipmapped color texture (`levels <= 1`, 3D/external sampler, or
  /// non-mipmappable format) are skipped.
  ///
  /// Callers are responsible for creating the mipmapped color attachment with
  /// [TextureUsage.TEXTURE_USAGE_GEN_MIPMAPPABLE] (matching
  /// [Texture.generateMipmaps]); omitting it on a `levels > 1` target triggers
  /// Filament's backend precondition failure.
  ///
  /// The setting is retained across attachments until disabled or cleared by
  /// [detach] without a [SwapChain].
  Future<void> setAutoGenerateMipmaps(View view, bool enabled);

  /// Removes [view] from one or all swapchains.
  ///
  /// When [swapChain] is provided, only that association is removed and the
  /// view's renderability setting is retained for its other or future
  /// attachments. When it is omitted, every association is removed and the
  /// retained renderability setting is cleared, so a later attachment starts
  /// renderable by default.
  ///
  /// This method does not destroy the view or any swapchain. Await it before
  /// destroying [view], so the render thread cannot retain a dangling native
  /// view pointer.
  Future detach(View view, {SwapChain? swapChain});

  /// Removes every view attachment for [swapChain].
  ///
  /// Per-view renderability settings are retained, because the same views may
  /// remain attached to other swapchains or be attached again later. This
  /// method does not destroy the swapchain or its views. Await it before
  /// destroying [swapChain].
  Future detachAll(SwapChain swapChain);

  /// Returns an immutable, ordered copy of [swapChain]'s attachments.
  ///
  /// The list includes non-renderable views and is safe to retain across
  /// asynchronous work: later attachment or renderability changes do not
  /// alter it. Each entry records the state at the time of this call.
  ///
  /// This reads the manager's local state and does not wait for pending
  /// mutations. Await calls such as [attach], [detach], or [setRenderable]
  /// before reading when their completion matters.
  List<ViewAttachment> getViewAttachments(SwapChain swapChain);

  /// Returns all views currently attached to [swapChain] in render order.
  ///
  /// Non-renderable views are included. This is equivalent to mapping
  /// [ViewAttachment.view] over [getViewAttachments].
  Iterable<View> getAttachedViews(SwapChain swapChain);

  /// Returns every swapchain to which [view] is currently attached.
  ///
  /// The view is included regardless of its renderability. The order of the
  /// returned swapchains is unspecified.
  Iterable<SwapChain> getAttachedSwapChains(View view);

  /// Advances frame state and submits all currently renderable attachments.
  ///
  /// Animations and plugins are updated once for the frame. Each swapchain
  /// with renderable attachments then begins a frame, renders its views in
  /// ascending order, and ends the frame. Swapchains without renderable views
  /// are skipped. Most callers should use [FilamentApp.render] so Dart
  /// request-frame hooks run first.
  ///
  /// On native platforms, [frameTimeInNanos] is a frame timestamp in nanoseconds
  /// on the native steady clock, as supplied by Thermion's frame scheduler.
  /// It is not a date, wall-clock time, or Flutter's adjusted animation time.
  /// When omitted, uses the current native steady-clock time. The returned
  /// [Future] completes when the render pipeline step has finished.
  ///
  /// Native rendering returns `true` if any swapchain submitted a frame
  /// and `false` if the pass was empty or every swapchain was skipped.
  /// Web and older implementations can complete without a result.
  ///
  /// The default web engine renders independently on its worker's animation
  /// frames: this method completes without requesting or waiting for a frame,
  /// and ignores [frameTimeInNanos]. A web engine built with
  /// THERMION_WEB_MAIN_THREAD instead renders on the calling thread.
  Future render({int? frameTimeInNanos});

  /// Detaches this manager, clears its attachment state, and destroys it on
  /// its owning thread after earlier queued work. Await this before destroying
  /// its animation managers, renderer, or engine. Stop submitting work to this
  /// manager before calling destroy.
  ///
  /// Attached views and swapchains are not destroyed. Normal application
  /// teardown should detach and destroy them through [FilamentApp] before
  /// destroying the manager. No method or native handle may be used after
  /// this call completes.
  ///
  /// Completion means the manager has been deleted; it does not shut down the
  /// worker. Engine and worker teardown are owned by the Filament app.
  Future<void> destroy();
}
