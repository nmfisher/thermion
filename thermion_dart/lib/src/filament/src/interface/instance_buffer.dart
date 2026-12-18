import 'package:thermion_dart/thermion_dart.dart';

/// Engine-held local transforms for the draw instances of a renderable built
/// with `RenderableBuilder.instances(count, buffer: ...)`.
///
/// Filament applies each instance's transform itself when it draws, so one
/// renderable (one vertex buffer and one material) draws every copy and the
/// copies move when the transforms change. Each local transform is relative
/// to the transform of the renderable using the buffer: this forms a
/// parent-child relationship between the renderable and its instances, so
/// adjusting the renderable's transform affects all instances.
///
/// Limits, as stated by Filament for this route:
///
/// - A buffer holds 1 to [FilamentApp.getMaxAutomaticInstances] instances (64
///   on most platforms; the value may depend on the device and platform but
///   remains constant during the lifetime of the engine). Filament's builder
///   aborts the process above that limit, so `createInstanceBuffer` throws an
///   [ArgumentError] there instead. A renderable's instance count is likewise
///   limited to that maximum rather than 32767: `instances(count, buffer: ...)`
///   throws an [ArgumentError] above it (Filament would otherwise silently
///   clamp the count), below 1, or above the buffer's [instanceCount] (Filament
///   aborts the process when `build()` finds the buffer short).
/// - All instances are culled using the same bounding box, so every instance
///   must render inside the renderable's bounding box.
/// - Only the `VERTEX_DOMAIN_OBJECT` vertex domain is supported.
/// - The buffer must not be destroyed before the renderable that uses it;
///   destroy the renderable (remove its entity) before calling [destroy].
/// - The material needs no `instanced` flag for the transforms to apply. Set
///   it to `true` only to call `getInstanceIndex()` in the vertex or fragment
///   shader.
abstract class InstanceBuffer {
  /// The instance count the buffer was created with.
  int get instanceCount;

  /// Replaces the local transform of [transforms.length] instances starting at
  /// instance [offset]; the next frame draws them there. An empty [transforms]
  /// list does nothing.
  ///
  /// Throws an [ArgumentError] if [offset] is negative or if
  /// `offset + transforms.length` exceeds [instanceCount].
  ///
  /// [transforms] 4x4 matrices in column-major order, as [Matrix4] stores them.
  Future<void> setLocalTransforms(List<Matrix4> transforms, {int offset = 0});

  /// Destroys the buffer through the engine. Every renderable built with it
  /// must have been destroyed first.
  Future<void> destroy();
}
