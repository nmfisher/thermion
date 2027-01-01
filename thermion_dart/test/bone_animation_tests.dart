import 'dart:math';

import 'package:test/test.dart';
import 'package:thermion_dart/thermion_dart.dart';
import 'helpers.dart';

void main() async {
  final testHelper = TestHelper("bone_animation");
  await testHelper.setup();

  test('setSkinningMatrix', () async {
    await testHelper.withViewer(
      (viewer) async {
        final cube = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb");

        await viewer.addToScene(cube);

        final boneNames = await cube.getBoneNames();
        expect(boneNames.first, "MyBone");

        await cube.setSkinningMatrix(0, Matrix4.rotationY(pi / 2));

        await testHelper.capture(viewer.view, "set_bone_transform");
      },
      bg: kRed,
      cameraPosition: Vector3(0, 5, 15),
    );
  });

  test('addBoneAnimation on a gltf asset plays a keyframed rotation', () async {
    await ViewerBuilder(testHelper).addSun().setCameraLookAt(Vector3(3, 4, 5), focus: Vector3.zero()).execute((
      result,
    ) async {
      final viewer = result.viewer;
      final cube = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);

      // 60-frame animation rotating MyBone from 0 to pi/2 about Y in bone space.
      const numFrames = 60;
      final frameData = <SkeletonTransform>[];
      for (int i = 0; i < numFrames; i++) {
        final angle = (pi / 2) * (i / (numFrames - 1));
        frameData.add([(rotation: Quaternion.axisAngle(Vector3(0, 1, 0), angle), translation: Vector3.zero())]);
      }

      final animation = BoneAnimationData(["MyBone"], frameData, frameLengthInMs: 1000.0 / 60.0, space: Space.Bone);

      await cube.addBoneAnimation(animation);

      final am = FilamentApp.instance!.animationManager;

      // First update records the start time; renderable remains at rest.
      await am.update(1_000_000_000);
      await testHelper.capture(viewer.view, "bone_animation_start");

      // Advance ~0.5s — halfway through the 1s animation.
      await am.update(1_500_000_000);
      await testHelper.capture(viewer.view, "bone_animation_mid");

      // Advance to the end of the animation.
      await am.update(2_000_000_000);
      await testHelper.capture(viewer.view, "bone_animation_end");
    });
  });

  test('addBoneAnimation with loop wraps back to the start', () async {
    await ViewerBuilder(testHelper).addSun().setCameraLookAt(Vector3(3, 4, 5), focus: Vector3.zero()).execute((
      result,
    ) async {
      final viewer = result.viewer;
      final cube = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);

      final boneNames = await cube.getBoneNames();
      expect(boneNames.first, "MyBone");

      // 60-frame, 1s animation rotating MyBone from 0 → pi/2 about Y (Bone space).
      const numFrames = 60;
      const durationNanos = 1_000_000_000;
      final frameData = <SkeletonTransform>[];
      for (int i = 0; i < numFrames; i++) {
        final angle = (pi / 2) * (i / (numFrames - 1));
        frameData.add([(rotation: Quaternion.axisAngle(Vector3(0, 1, 0), angle), translation: Vector3.zero())]);
      }

      final animation = BoneAnimationData(["MyBone"], frameData, frameLengthInMs: 1000.0 / 60.0, space: Space.Bone);

      await cube.addBoneAnimation(animation, loop: true);

      final am = FilamentApp.instance!.animationManager;
      final halfDurationNanos = durationNanos ~/ 2;

      // First update just records startTime; the bone is still at rest.
      await am.update(1);
      await testHelper.capture(viewer.view, "bone_animation_loop_0");

      // Midway through the first cycle.
      await am.update(halfDurationNanos - 1000);
      await testHelper.capture(viewer.view, "bone_animation_loop_1");

      // await am.update(durationNanos - 1000);
      // await testHelper.capture(
      //     viewer.view, "bone_animation_loop_2");

      // await am.update(durationNanos + halfDurationNanos);
      // await testHelper.capture(
      //     viewer.view, "bone_animation_loop_3");
    });
  });

  int changedChannels(Uint8List a, Uint8List b) {
    var count = 0;
    for (var i = 0; i < a.length; ++i) {
      if ((a[i] - b[i]).abs() > 1) count++;
    }
    return count;
  }

  test('a skinning write lasts until the next update, a joint edit survives it', () async {
    await ViewerBuilder(testHelper).addSun().setCameraLookAt(Vector3(3, 4, 5), focus: Vector3.zero()).execute((
      result,
    ) async {
      final viewer = result.viewer;
      final asset = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);
      final joint = (await asset.getBones()).first;
      final transforms = viewer.app.transformManager;
      final original = transforms.getLocalTransform(joint);
      Future<Uint8List> capture() async =>
          (await testHelper.capture(viewer.view, null, pixelDataType: PixelDataType.UBYTE)).values.first;

      final rest = await capture();
      final matrix = Matrix4.translationValues(1, 0, 0);
      await asset.setSkinningMatrix(0, matrix);
      final skinned = await capture();
      expect(changedChannels(rest, skinned), greaterThan(100));
      expect(transforms.getLocalTransform(joint), original);
      await viewer.app.animationManager.updateBoneMatrices(asset);
      expect(changedChannels(rest, await capture()), lessThan(100));

      final mesh = (await asset.getChildEntities()).firstWhere(viewer.app.renderableManager.isRenderable);
      // ignore: deprecated_member_use_from_same_package
      await asset.setBoneTransform(0, matrix, entity: mesh);
      expect(changedChannels(skinned, await capture()), lessThan(100));
      expect(transforms.getLocalTransform(joint), original);

      final local = original.clone()..rotateY(pi / 4);
      final pending = asset.setJointTransform(0, local);
      local.setIdentity();
      await pending;
      final posed = await capture();
      expect(changedChannels(rest, posed), greaterThan(100));
      await viewer.app.animationManager.updateBoneMatrices(asset);
      expect(changedChannels(posed, await capture()), lessThan(100));
    });
  });

  test('joint edits on an owner target only the first instance', () async {
    await testHelper.withViewer((viewer) async {
      final bytes = await viewer.app.loadResource("file://${testHelper.assetsDir}/cube_with_morph_targets.glb");
      final owner = await viewer.loadGltfFromBuffer(bytes, initialInstances: 2);
      final instances = await owner.getInstances();
      final first = (await instances.first.getBones()).single;
      final second = (await instances.last.getBones()).single;
      expect(first, isNot(second));
      expect(await owner.getBones(), [first]);
      expect(await owner.getBoneNames(), await instances.first.getBoneNames());
      expect(await owner.getBoneCount(), 1);

      final transforms = viewer.app.transformManager;
      final original = transforms.getLocalTransform(second);
      final pose = Matrix4.translationValues(1, 2, 3);
      await owner.setJointTransform(0, pose);
      expect(transforms.getLocalTransform(first), pose);
      expect(transforms.getLocalTransform(second), original);
      await instances.last.setJointTransform(0, Matrix4.translationValues(4, 5, 6));
      expect(transforms.getLocalTransform(first), pose);
      expect(transforms.getLocalTransform(second).getTranslation(), Vector3(4, 5, 6));
      await expectLater(owner.setJointTransform(1, pose), throwsRangeError);
    });
  });

  test('direct joint edits after playback need an explicit bone matrix update', () async {
    await ViewerBuilder(testHelper).addSun().setCameraLookAt(Vector3(3, 4, 5), focus: Vector3.zero()).execute((
      result,
    ) async {
      final viewer = result.viewer;
      final asset = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);
      final animation = viewer.app.animationManager;
      final transforms = viewer.app.transformManager;
      final joint = (await asset.getBones()).first;
      await asset.playGltfAnimation(0);
      await animation.update(1);
      await asset.stopGltfAnimation(0);
      // UBYTE so the per-byte tolerance below is a per-channel difference.
      Future<Uint8List> capture() async =>
          (await testHelper.capture(viewer.view, null, pixelDataType: PixelDataType.UBYTE)).values.first;
      final before = await capture();
      final local = transforms.getLocalTransform(joint);
      transforms.setTransform(joint, local..rotateY(pi / 4));
      await animation.update(2);
      final idle = await capture();
      await asset.addAnimationComponent();
      await animation.update(3);
      final registered = await capture();
      await animation.updateBoneMatrices(asset);
      final refreshed = await capture();
      expect(changedChannels(before, idle), lessThan(100));
      expect(changedChannels(before, registered), lessThan(100));
      expect(changedChannels(registered, refreshed), greaterThan(100));
    });
  });

  test('the clip pose reaches the mesh when a bone animation starts and finishes', () async {
    await ViewerBuilder(testHelper).addSun().setCameraLookAt(Vector3(3, 4, 5), focus: Vector3.zero()).execute((
      result,
    ) async {
      final viewer = result.viewer;
      final asset = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);
      final animation = viewer.app.animationManager;
      Future<Uint8List> capture() async =>
          (await testHelper.capture(viewer.view, null, pixelDataType: PixelDataType.UBYTE)).values.first;

      // The clip starts with the joint at rest. Rotate it first so a missing
      // upload on the first frame would leave a visibly different pose.
      final joint = (await asset.getBones()).first;
      final transforms = viewer.app.transformManager;
      transforms.setTransform(joint, transforms.getLocalTransform(joint)..rotateY(pi / 4));
      await animation.updateBoneMatrices(asset);
      final rotated = await capture();

      final pose = [(rotation: Quaternion.axisAngle(Vector3(0, 1, 0), pi / 4), translation: Vector3.zero())];
      await asset.playGltfAnimation(0);
      await asset.addBoneAnimation(BoneAnimationData(['MyBone'], [pose, pose], frameLengthInMs: 100));
      await animation.update(1_000_000_000);
      final first = await capture();
      expect(changedChannels(rotated, first), greaterThan(100));
      await animation.updateBoneMatrices(asset);
      expect(changedChannels(first, await capture()), lessThan(100));

      // The override rotates the joint, then expires while the clip continues.
      await animation.update(1_100_000_000);
      final overridden = await capture();
      await animation.update(1_300_000_000);
      final last = await capture();
      expect(changedChannels(overridden, last), greaterThan(100));
      await animation.updateBoneMatrices(asset);
      expect(changedChannels(last, await capture()), lessThan(100));
    });
  });

  test('resetToRestPose restores original pose visually', () async {
    await testHelper.withViewer(
      (viewer) async {
        final cube = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb");
        await viewer.addToScene(cube);

        await viewer.addDirectLight(
          DirectLight.sun(direction: Vector3(0.7, -1, -0.8).normalized(), intensity: 100000.0),
        );

        final am = FilamentApp.instance!.animationManager;
        final tm = FilamentApp.instance!.transformManager;

        final bones = await cube.getBones();
        expect(bones.length, 1);

        // Capture initial rest pose.
        final initialCapture = await testHelper.capture(viewer.view, "resetToRestPose_0_initial");
        final initialPixels = initialCapture.values.first;

        // Rotate the single bone 45 degrees around Y via TransformManager,
        // then flush to the skinning buffer via updateBoneMatrices.
        final boneEntity = bones[0];
        final originalLocal = tm.getLocalTransform(boneEntity);
        final translation = originalLocal.getTranslation();
        final rotatedLocal = Matrix4.compose(
          translation,
          Quaternion.axisAngle(Vector3(0, 1, 0), pi / 4),
          Vector3.all(1.0),
        );
        tm.setTransform(boneEntity, rotatedLocal);
        await am.updateBoneMatrices(cube);

        final rotatedCapture = await testHelper.capture(viewer.view, "resetToRestPose_1_rotated");
        final rotatedPixels = rotatedCapture.values.first;

        // Restore rest pose.
        await am.resetToRestPose(cube);

        final resetCapture = await testHelper.capture(viewer.view, "resetToRestPose_2_reset");
        final resetPixels = resetCapture.values.first;

        int initialVsRotatedDiff = 0;
        int initialVsResetDiff = 0;
        for (int i = 0; i < initialPixels.length; i++) {
          if ((initialPixels[i] - rotatedPixels[i]).abs() > 1) {
            initialVsRotatedDiff++;
          }
          if ((initialPixels[i] - resetPixels[i]).abs() > 1) {
            initialVsResetDiff++;
          }
        }

        expect(
          initialVsRotatedDiff,
          greaterThan(1000),
          reason: 'Rotated pose should look different from initial rest pose',
        );
        expect(initialVsResetDiff, lessThan(100), reason: 'Reset pose should visually match initial rest pose');
      },
      bg: kRed,
      cameraPosition: Vector3(0, 5, 15),
    );
  });

  // Regression for the owner/instance entity mismatch use-after-free:
  // addBoneAnimationComponent on a glTF *owner* used to register the
  // component under the owner's root entity, while teardown removes it by
  // instance-0 entity. The stale component survived SceneAsset_destroy and
  // the next animation update dereferenced the freed target. Adding on the
  // owner must normalize to the same skin target (first instance) that
  // removal uses, so destruction leaves nothing behind.
  test('bone animation component added on owner is removed on destroy (no UAF)', () async {
    await testHelper.withViewer(
      (viewer) async {
        final am = FilamentApp.instance!.animationManager;
        final cube = await viewer.loadGltf("${testHelper.assetsDir}/cube_with_morph_targets.glb", addToScene: true);

        // Pass the owner asset directly (FFIAnimationManager does not unwrap).
        expect(await am.addBoneAnimationComponent(cube), isTrue);

        // Queue a looping bone animation on instance 0 so the update loop
        // actively dereferences the component target every frame.
        final instance = await cube.getInstance(0);
        const numFrames = 60;
        final frameData = <SkeletonTransform>[];
        for (int i = 0; i < numFrames; i++) {
          final angle = (pi / 2) * (i / (numFrames - 1));
          frameData.add([(rotation: Quaternion.axisAngle(Vector3(0, 1, 0), angle), translation: Vector3.zero())]);
        }
        final animation = BoneAnimationData(["MyBone"], frameData, frameLengthInMs: 1000.0 / 60.0, space: Space.Bone);
        await instance.addBoneAnimation(animation, loop: true);

        await am.update(1_000_000_000);
        await am.update(1_500_000_000);

        // Destroy the owner. Teardown removes the component by instance-0
        // entity; pre-fix the owner-keyed component was never removed.
        await viewer.destroyAsset(cube);

        // Pre-fix this update dereferenced the freed target (UAF crash).
        await am.update(2_000_000_000);
        await am.update(2_500_000_000);
        await testHelper.capture(viewer.view, "bone_component_owner_destroy_no_uaf");
      },
      bg: kRed,
      cameraPosition: Vector3(0, 5, 15),
    );
  });
}
