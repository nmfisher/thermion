import 'dart:async';

import 'package:thermion_dart/thermion_dart.dart';

/// Called by [ThermionViewer.setViewport] for a camera that uses
/// [CameraResizePolicy.custom]. [width] and [height] are the new viewport
/// dimensions in pixels.
typedef CameraResizeCallback = FutureOr<void> Function(Camera camera, int width, int height);

/// How [ThermionViewer.setViewport] updates a camera's projection when the
/// viewport changes size.
///
/// Set a policy per camera with [ThermionViewer.setCameraResizePolicy].
sealed class CameraResizePolicy {
  const CameraResizePolicy._();

  /// The default. Keeps the vertical extent and recomputes the horizontal
  /// extent from the new aspect ratio.
  ///
  /// A symmetric perspective camera keeps its vertical field of view. An
  /// orthographic camera keeps its bottom and top bounds and recomputes left
  /// and right around the same centre. Any other projection, such as an
  /// off-centre perspective frustum, is left unchanged.
  static const CameraResizePolicy preserveVertical = _PreserveExtent(horizontal: false);

  /// Keeps the horizontal extent and recomputes the vertical extent from the
  /// new aspect ratio.
  ///
  /// A symmetric perspective camera keeps its horizontal field of view. An
  /// orthographic camera keeps its left and right bounds and recomputes bottom
  /// and top around the same centre. Any other projection is left unchanged.
  static const CameraResizePolicy preserveHorizontal = _PreserveExtent(horizontal: true);

  /// Leaves the projection unchanged. Use this for an exact frustum or a
  /// custom projection matrix that must not follow the viewport aspect ratio.
  static const CameraResizePolicy fixed = _Fixed();

  /// Calls [onResize] with the camera and the new viewport size, so the app
  /// can set its own projection.
  const factory CameraResizePolicy.custom(CameraResizeCallback onResize) = _Custom;
}

final class _PreserveExtent extends CameraResizePolicy {
  const _PreserveExtent({required this.horizontal}) : super._();
  final bool horizontal;

  @override
  String toString() => horizontal ? 'CameraResizePolicy.preserveHorizontal' : 'CameraResizePolicy.preserveVertical';
}

final class _Fixed extends CameraResizePolicy {
  const _Fixed() : super._();

  @override
  String toString() => 'CameraResizePolicy.fixed';
}

final class _Custom extends CameraResizePolicy {
  const _Custom(this.onResize) : super._();
  final CameraResizeCallback onResize;

  @override
  String toString() => 'CameraResizePolicy.custom';
}

const _epsilon = 1e-6;

/// Applies [policy] to [camera] for a viewport of [width] x [height] pixels.
///
/// Not exported: viewers call this from [ThermionViewer.setViewport].
Future<void> applyCameraResizePolicy(CameraResizePolicy policy, Camera camera, int width, int height) async {
  switch (policy) {
    case _Fixed():
      return;
    case _Custom(:final onResize):
      await onResize(camera, width, height);
    case _PreserveExtent(:final horizontal):
      await _preserveExtent(camera, width / height, horizontal: horizontal);
  }
}

Future<void> _preserveExtent(Camera camera, double aspect, {required bool horizontal}) async {
  // The culling matrix keeps the finite far plane that was set; the rendering
  // matrix may use an infinite far plane.
  final m = (await camera.getCullingProjectionMatrix()).storage;
  final isOrthographic = m[11].abs() < _epsilon && (m[15] - 1).abs() < _epsilon;
  final isPerspective = (m[11] + 1).abs() < _epsilon && m[15].abs() < _epsilon;
  final hasShearOrRotation =
      m[1].abs() >= _epsilon ||
      m[2].abs() >= _epsilon ||
      m[3].abs() >= _epsilon ||
      m[4].abs() >= _epsilon ||
      m[6].abs() >= _epsilon ||
      m[7].abs() >= _epsilon;

  if (hasShearOrRotation || m[0].abs() < _epsilon || m[5].abs() < _epsilon) {
    return;
  }

  if (isOrthographic) {
    if (m[8].abs() >= _epsilon || m[9].abs() >= _epsilon) return;
    // Column-major: m[0] = 2 / (r - l), m[12] = -(r + l) / (r - l),
    // and likewise m[5] and m[13] for bottom and top.
    var halfWidth = 1 / m[0];
    var halfHeight = 1 / m[5];
    final centreX = -m[12] * halfWidth;
    final centreY = -m[13] * halfHeight;
    if (horizontal) {
      halfHeight = halfHeight.sign * halfWidth.abs() / aspect;
    } else {
      halfWidth = halfWidth.sign * halfHeight.abs() * aspect;
    }
    final near = await camera.getNear();
    final far = await camera.getCullingFar();
    if (!near.isFinite || !far.isFinite || (far - near).abs() < _epsilon) {
      return;
    }
    await camera.setProjection(
      Projection.Orthographic,
      centreX - halfWidth,
      centreX + halfWidth,
      centreY - halfHeight,
      centreY + halfHeight,
      near,
      far,
    );
    return;
  }

  // m[8] and m[9] are the horizontal and vertical frustum offsets.
  final isSymmetric = m[8].abs() < _epsilon && m[9].abs() < _epsilon;
  if (!isPerspective || !isSymmetric) return;

  final near = await camera.getNear();
  final far = await camera.getCullingFar();
  if (!near.isFinite || !far.isFinite || near <= 0 || far <= near) {
    return;
  }
  if (horizontal) {
    final fov = await camera.getHorizontalFieldOfView();
    if (!fov.isFinite || fov <= 0 || fov >= 180) return;
    await camera.setProjectionFromHorizontalFieldOfView(fov, near, far, aspect);
  } else {
    final fov = await camera.getVerticalFieldOfView();
    if (!fov.isFinite || fov <= 0 || fov >= 180) return;
    await camera.setProjectionFromVerticalFieldOfView(fov, near, far, aspect);
  }
}
