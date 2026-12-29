/*!
	@file       FxGripSpaceMotion.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-02
	@header     FxGripSpaceMotion
	@abstract   Camera motion and focus quantities the FxPlug host does not supply, derived from
	            sampled scene transforms.
	@discussion Introduced in FxGrip 0.1.0. The `Fx3DAPI_v5` host API reports the camera view and
	            layer matrices at a given time but no velocity, and no focus distance. The 3D Space
	            subsystem samples those matrices at t-dt, t, and t+dt (the existing keyed
	            `NSCoder(FxPlug)` scene encoders store the extra samples) and turns them into the
	            values a 3D-aware effect needs: linear and angular camera velocity for motion blur,
	            and the camera-to-layer distance for autofocus. SceneKit consumes these directly
	            through `SCNCamera.motionBlurIntensity` and `SCNCamera.focusDistance`.

	Every function takes transforms in the standard simd column-vector convention: a
	point p maps as `M * (p, 1)`, the translation is `columns[3].xyz`, and the
	upper-left 3x3 is rotation times scale. This matches `SCNNode.simdTransform` and a
	camera-to-world (inverse view) matrix. Converting the host `FxMatrix44`
	(double, row-major) into this convention is the caller's concern, handled by the
	host-to-SceneKit configuration layer, not here.

	The same functions compute object motion when fed model-to-world transforms.
*/

#ifndef FxGripSpaceMotion_h
#define FxGripSpaceMotion_h

#import <Foundation/Foundation.h>
#import <simd/simd.h>

/*! Linear and angular velocity of a sampled transform. */
typedef struct FxGripCameraMotion {
	/*! World units per second. */
	simd_float3 linearVelocity;
	/*! Radians per second, as the rotation axis scaled by angular speed. */
	simd_float3 angularVelocity;
} FxGripCameraMotion;

/*! Zero motion. */
FOUNDATION_EXPORT FxGripCameraMotion FxGripCameraMotionZero(void);

/*! World-space position of a transform: its translation column. */
FOUNDATION_EXPORT simd_float3 FxGripTransformPosition(simd_float4x4 transform);

/*! Orientation of a transform's upper-left 3x3 as a unit quaternion. Columns are normalized to drop
	scale; a degenerate basis returns the identity quaternion. */
FOUNDATION_EXPORT simd_quatf FxGripTransformOrientation(simd_float4x4 transform);

/*! The angular velocity carrying `from` to `to` over `seconds`: the shortest-arc rotation axis
	scaled by radians per second. Zero when `seconds` is not positive or the rotation is negligible. */
FOUNDATION_EXPORT simd_float3 FxGripAngularVelocity(simd_quatf from, simd_quatf to, float seconds);

/*! The shortest-arc rotation carrying `from` onto `to`. Both are normalized first. A zero-length
	input or a (near-)parallel pair returns the identity; an antiparallel pair turns a half circle
	about an arbitrary perpendicular axis. A render engine uses it to aim a light or an object along
	a direction the host reports. */
FOUNDATION_EXPORT simd_quatf FxGripRotationFromTo(simd_float3 from, simd_float3 to);

/*! Central-difference motion from two samples `dt` seconds on each side of the center: `previous` at
	t-dt and `next` at t+dt, so the pair spans 2·dt. Zero motion when `dt` is not positive. */
FOUNDATION_EXPORT FxGripCameraMotion FxGripCameraMotionCentral(simd_float4x4 previous, simd_float4x4 next, float dt);

/*! Forward-difference motion from `current` at t to `next` at t+dt. Zero motion when `dt` is not
	positive. Use at the first sampled frame, where no earlier sample exists. */
FOUNDATION_EXPORT FxGripCameraMotion FxGripCameraMotionForward(simd_float4x4 current, simd_float4x4 next, float dt);

/*! Backward-difference motion from `previous` at t-dt to `current` at t. Zero motion when `dt` is not
	positive. Use at the last sampled frame, where no later sample exists. */
FOUNDATION_EXPORT FxGripCameraMotion FxGripCameraMotionBackward(simd_float4x4 previous, simd_float4x4 current, float dt);

/*! The autofocus distance: the straight-line distance from the camera position to a target point,
	the layer or object origin in world space. */
FOUNDATION_EXPORT float FxGripFocusDistance(simd_float3 cameraPosition, simd_float3 targetPosition);

#endif /* FxGripSpaceMotion_h */
