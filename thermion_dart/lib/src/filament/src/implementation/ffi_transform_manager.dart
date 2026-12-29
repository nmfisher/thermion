import 'dart:async';
import '../../../bindings/matrix_buffers.dart' as matrixBuffers;
import '../../../bindings/stack_scope.dart';

import 'package:thermion_dart/src/filament/src/implementation/ffi_filament_app.dart';
import '../../../bindings/bindings.dart' as bindings;
import 'package:thermion_dart/thermion_dart.dart';
import 'native_matrix4.dart';

/// FFI implementation of TransformManager for native platforms.
///
/// This class wraps the native Filament TransformManager and provides
/// a type-safe Dart API for managing transform components.
class FFITransformManager extends TransformManager<bindings.Pointer<bindings.TTransformManager>> {
  final bindings.Pointer<bindings.TTransformManager> transformManager;
  final FFIFilamentApp app;

  FFITransformManager(this.transformManager, this.app);

  @override
  bindings.Pointer<bindings.TTransformManager> getNativeHandle() => transformManager;

  // ============================================================================
  // Component queries
  // ============================================================================

  @override
  bool hasComponent(ThermionEntity entity) {
    return bindings.TransformManager_hasComponent(transformManager, entity);
  }

  @override
  bool empty() {
    return bindings.TransformManager_empty(transformManager);
  }

  @override
  int getComponentCount() {
    return bindings.TransformManager_getComponentCount(transformManager);
  }

  // ============================================================================
  // Component lifecycle
  // ============================================================================

  @override
  Future createComponent(ThermionEntity entity) async {
    await withVoidCallback(
      (requestId, cb) => bindings.TransformManager_createComponentJobThread(
        app.jobThreadHandle,
        transformManager,
        entity,
        requestId,
        cb,
      ),
    );
  }

  @override
  Future removeComponent(ThermionEntity entity) async {
    await withVoidCallback(
      (requestId, cb) => bindings.TransformManager_removeComponentJobThread(
        app.jobThreadHandle,
        transformManager,
        entity,
        requestId,
        cb,
      ),
    );
  }

  // ============================================================================
  // Transform operations
  // ============================================================================

  @override
  Matrix4 getLocalTransform(ThermionEntity entity) {
    final result = Matrix4.zero();
    getLocalTransformInto(entity, result);
    return result;
  }

  @override
  Matrix4 getWorldTransform(ThermionEntity entity) {
    final result = Matrix4.zero();
    getWorldTransformInto(entity, result);
    return result;
  }

  void getLocalTransformInto(ThermionEntity entity, Matrix4 out) {
    matrixBuffers.TransformManager_getLocalTransformIntoTypedData(transformManager, entity, out.storage);
  }

  void getWorldTransformInto(ThermionEntity entity, Matrix4 out) {
    matrixBuffers.TransformManager_getWorldTransformIntoTypedData(transformManager, entity, out.storage);
  }

  @override
  void setTransform(ThermionEntity entity, Matrix4 transform) {
    matrixBuffers.TransformManager_setTransformFromBufferTypedData(transformManager, entity, transform.storage);
  }

  @override
  Future<void> setTransformsAsync(Int32List entities, Float64List matrices) {
    if (matrices.length != entities.length * 16) {
      throw ArgumentError.value(matrices.length, 'matrices.length', 'Expected 16 doubles per entity');
    }
    if (entities.isEmpty) return Future.value();
    return matrixBuffers.submitTransforms(app.jobThreadHandle, transformManager, entities, matrices);
  }

  @override
  Future setTransformAsync(ThermionEntity entity, Matrix4 transform) async {
    await withVoidCallback((requestId, cb) {
      matrixBuffers.TransformManager_setTransformFromBufferJobThreadTypedData(
        app.jobThreadHandle,
        transformManager,
        entity,
        transform.storage,
        requestId,
        cb,
      );
    });
  }

  void setTransformNative(ThermionEntity entity, NativeMatrix4 transform) {
    bindings.TransformManager_setTransformNative(transformManager, entity, transform.getNativeHandle());
  }

  /// Retains [transform] until completion. Do not access any escaped views meanwhile.
  Future<void> setTransformNativeAsync(ThermionEntity entity, NativeMatrix4 transform) {
    return transform.withQueuedUse(
      (handle) => withVoidCallback((id, cb) {
        bindings.TransformManager_setTransformNativeJobThread(
          app.jobThreadHandle,
          transformManager,
          entity,
          handle,
          id,
          cb,
        );
      }),
    );
  }

  @override
  bool transformToUnitCube(ThermionEntity entity, Aabb3 boundingBox) {
    final center = Vector3.zero();
    final halfExtents = Vector3.zero();
    boundingBox.copyCenterAndHalfExtents(center, halfExtents);

    return withStackScope(() {
      final cAabb = bindings.StructAllocator.create<bindings.Aabb3>();
      cAabb.centerX = center.x;
      cAabb.centerY = center.y;
      cAabb.centerZ = center.z;
      cAabb.halfExtentX = halfExtents.x;
      cAabb.halfExtentY = halfExtents.y;
      cAabb.halfExtentZ = halfExtents.z;

      return bindings.TransformManager_transformToUnitCube(transformManager, entity, cAabb);
    });
  }

  // ============================================================================
  // Hierarchy management
  // ============================================================================

  @override
  Future setParent(ThermionEntity child, ThermionEntity? parent, {bool preserveScaling = false}) async {
    final parentId = parent ?? 0; // 0 = null parent in Filament
    await withVoidCallback(
      (requestId, cb) => bindings.TransformManager_setParentJobThread(
        app.jobThreadHandle,
        transformManager,
        child,
        parentId,
        preserveScaling,
        requestId,
        cb,
      ),
    );
  }

  @override
  ThermionEntity? getParent(ThermionEntity child) {
    final parentId = bindings.TransformManager_getParent(transformManager, child);
    // Return null if parent is 0 (no parent)
    return parentId == 0 ? null : parentId;
  }

  @override
  ThermionEntity? getAncestor(ThermionEntity entity) {
    final ancestorId = bindings.TransformManager_getAncestor(transformManager, entity);
    // Return null if ancestor is 0 (no ancestor)
    return ancestorId == 0 ? null : ancestorId;
  }

  // ============================================================================
  // Transform transactions
  // ============================================================================

  @Deprecated('No-op in Filament; local transform transactions are obsolete.')
  @override
  void openLocalTransformTransaction() {
    bindings.TransformManager_openLocalTransformTransaction(transformManager);
  }

  @Deprecated('No-op in Filament; local transform transactions are obsolete.')
  @override
  void commitLocalTransformTransaction() {
    bindings.TransformManager_commitLocalTransformTransaction(transformManager);
  }

  // ============================================================================
  // Children management
  // ============================================================================

  @override
  int getChildCount(ThermionEntity parent) {
    return bindings.TransformManager_getChildCount(transformManager, parent);
  }

  @override
  List<ThermionEntity> getChildren(ThermionEntity parent) {
    final count = getChildCount(parent);
    if (count <= 0) {
      return [];
    }

    return withStackScope(() {
      final children = makeInt32List(count);
      bindings.TransformManager_getChildren(transformManager, parent, children.address, count);
      return Int32List.fromList(children).cast<ThermionEntity>();
    });
  }
}
