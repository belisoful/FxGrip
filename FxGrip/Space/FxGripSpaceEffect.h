/*!
	@file       FxGripSpaceEffect.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-09
	@header     FxGripSpaceEffect
	@abstract   The engine-neutral base of a 3D Space effect: host camera and light capture, per-frame
	            decoding, and the full-frame render contract.
	@discussion Introduced in FxGrip 0.1.0. This file declares the base that every 3D Space effect
	            template subclasses. It captures the host camera, lights, and view-matrix samples into
	            plugin state where the host APIs are valid, decodes them for the render pass, and
	            defines the seams a render engine and a plugin fill in. It imports no render engine.
	            `FxGripSceneKitEffect` is the shipped SceneKit engine subclass. `FxGripRealityKitEffect`,
	            in the separate `FxGripRealityKit` framework, is the RealityKit engine subclass, which is
	            written in Swift because RealityKit publishes no Objective-C interface.
*/

#ifndef FxGripSpaceEffect_h
#define FxGripSpaceEffect_h

#import <Metal/Metal.h>
#import <simd/simd.h>
#import <FxGrip/FxGripTileableEffect.h>
#import <FxGrip/FxGripSpaceMotion.h>
#import <FxGrip/FxGripParticleInteraction.h>
#import <FxGrip/FxGripPhysicsSimulationStore.h>

@class FxImageTile;

NS_ASSUME_NONNULL_BEGIN

/*!
	@interface  FxGripSpaceLayerMesh
	@abstract   A clip the host has already placed in the frame, laid back onto its layer.
	@discussion Introduced in FxGrip 0.1.0. An effect that supports full pixel transforms gets its source
				in perspective, as the camera sees it. The mesh is a grid over the tile. Each vertex lies
				at the layer point whose pixel it samples, so the host's camera shows the clip's own
				pixels and any other view shows the clip in its place.
*/
@interface FxGripSpaceLayerMesh : NSObject

/*! The vertices in the layer's own units, as `simd_float3` values with z = 0. */
@property (nonatomic, readonly, copy) NSData *positions;

/*! One `simd_float2` for each vertex. The second value runs from 0 at the texture's first row to 1 past its last. */
@property (nonatomic, readonly, copy) NSData *textureCoordinates;

/*! Three `uint32_t` vertex indices for each triangle, counterclockwise from the layer's front. Empty when the layer is seen edge-on. */
@property (nonatomic, readonly, copy) NSData *indices;

/*! The rectangle around the mesh in the layer's own units. */
@property (nonatomic, readonly) CGRect bounds;

@end

/*!
	@class      FxGripSpaceEffect
	@abstract   The engine-neutral base of a 3D Space effect template.
	@discussion Introduced in FxGrip 0.1.0. The base owns the part of a 3D effect that does not
				depend on a render engine. In the capture pass, where the `Fx3DAPI_v5` and
				`FxLightingAPI_v3` APIs are valid, it encodes the host camera, the host lights,
				view-matrix samples one frame on each side for velocity, and the inter-particle force
				configuration into plugin state. In the render pass it decodes that state through the
				helpers declared here and hands the render to the engine subclass.

	The host renders frames concurrently on multiple threads, and re-renders and reorders
	them. The base holds no per-frame state: every value a render needs travels through
	plugin state, and every helper here is a pure function of the coder.

	Two kinds of subclass fill the seams.

	- An engine subclass, such as `FxGripSceneKitEffect` in Objective-C or
	  `FxGripRealityKitEffect` in Swift, overrides
	  `encodeEngineStateIntoCoder:atTime:error:` to add engine-specific state to the
	  capture and `renderSceneFromCoder:sourceTile:toTexture:atTime:error:` to draw the
	  frame. The default render copies the source unchanged.
	- A plugin subclasses an engine subclass and overrides
	  `encodeSceneParametersIntoCoder:atTime:error:` plus the engine's apply hook.

	The host reports matrices as `FxMatrix44` (double, row-major, with the translation in
	the last column). The decode helpers transpose them into the simd column-vector
	convention `FxGripSpaceMotion` documents, and
	`decodeCameraTransform:fromCoder:` already inverts the host view matrix into the
	camera-to-world transform an engine places its camera with.
*/
@interface FxGripSpaceEffect : FxGripTileableEffect <FxGripTileableEffectCoderState>

/*! Places the source tile on a plane of the layer's own size at the host layer transform. Defaults
	to YES. The engine subclass honors the flag when it builds the frame. */
@property (nonatomic, assign) BOOL rendersSourceLayerPlane;

/*!
	@property   particleInteraction
	@abstract   The scene-wide default inter-particle force for the rendered frame.
	@discussion Introduced in FxGrip 0.1.0. Setting this gives every particle system in the rendered
				frame a mutual gravity, electric, or magnetic force, except a system that carries its
				own interaction, which keeps it. Set it in the capture pass, where the base serializes
				it into plugin state; the engine subclass decodes it each render with
				`decodeParticleInteractionFromCoder:` and installs it. The value here is the durable
				record and the per-render installation is what makes it live.
*/
@property (nonatomic, copy, nullable) FxGripParticleInteraction *particleInteraction;

/*!
	@property   particleInteractionFields
	@abstract   Inter-particle forces installed as fields, keyed by the name of the node that carries
	            each one.
	@discussion Introduced in FxGrip 0.1.0. An entry names a node in the rendered frame and the force
	            that node's field applies. The base serializes the dictionary into plugin state; the
	            engine subclass decodes it each render with `decodeParticleInteractionFieldsFromCoder:`
	            and recreates each field on its named node. A system bound to a field is skipped by
	            the scene-wide default, so the two compose.
*/
@property (nonatomic, copy, nullable) NSDictionary<NSString *, FxGripParticleInteraction *> *particleInteractionFields;

#pragma mark Capture seams

/*!
	@method     encodeSceneParametersIntoCoder:atTime:error:
	@abstract   A plugin hook, run in the capture pass, that serializes the plugin's own per-frame
				parameters into plugin state.
	@discussion The default does nothing and returns YES. FxGrip encodes the host camera, lights,
				interactions, and engine state, then calls this last and returns its result. A
				plugin reads its parameters here, where the retrieval API is valid, and encodes the
				values the render pass needs, then reads them back in the engine's apply hook. This
				pairs capture with apply so a plugin never overrides `pluginCoder:atTime:quality:error:`
				and never risks dropping the host camera and light capture.

	The coder is created fresh for each render, so this hook carries no shared state and is
	safe under the host's concurrent per-frame rendering.
*/
- (BOOL)encodeSceneParametersIntoCoder:(NSCoder *)coder
								atTime:(CMTime)renderTime
								 error:(NSError * _Nullable *)error;

/*!
	@method     encodeEngineStateIntoCoder:atTime:error:
	@abstract   An engine hook, run in the capture pass after the host state and before the plugin
				seam, that serializes engine-specific state into plugin state.
	@discussion The default does nothing and returns YES. An engine subclass overrides it for state
				that belongs to the engine and not to the plugin, such as an archived authored scene
				template. Returning NO with an error fails the capture.
*/
- (BOOL)encodeEngineStateIntoCoder:(NSCoder *)coder
							atTime:(CMTime)renderTime
							 error:(NSError * _Nullable *)error;

#pragma mark Deterministic simulation

/*!
	@property   physicsBakeEnabled
	@abstract   Runs a deterministic physics simulation and lets the project keep its frames.
	@discussion Introduced in FxGrip 0.1.0. Defaults to NO. Set it in the initializer, after super's, or
				override the getter. The engine's default backend then simulates with a session cache, and
				the effect loads an `FxGripPhysicsBake` extension that backs the cache with the hidden
				bake parameter. The simulation fills as frames render. `savePhysicsBake` writes it to the
				project. A backend the plugin installed stays in place.
*/
@property (nonatomic, assign) BOOL physicsBakeEnabled;

/*!
	@property   simulationStartsAtInput
	@abstract   Starts the simulation at the first frame of the effect's input.
	@discussion Introduced in FxGrip 0.1.0. Defaults to NO, which takes the backend's
				`simulationStartTime`, an absolute time. A clip's times can begin hours after zero, and a
				simulation that starts at zero then has as many steps to take. The capture pass
				reads the start from the host and the frame carries it, as `decodeSimulationStartTime:fromCoder:`
				returns it. An effect without an input starts at the effect's own first frame.
*/
@property (nonatomic, assign) BOOL simulationStartsAtInput;

/*! The seconds simulated before the input's first frame, so that snow already falls in it. Defaults to 0.
	Applies with `simulationStartsAtInput`. */
@property (nonatomic, assign) NSTimeInterval simulationPreroll;

/*!
	@method     decodeSimulationStartTime:fromCoder:
	@abstract   The time the frame's simulation starts from, in seconds.
	@discussion Introduced in FxGrip 0.1.0. Returns NO and leaves `startTime` unchanged when
				`simulationStartsAtInput` was off at the capture or the host stated no start.
*/
- (BOOL)decodeSimulationStartTime:(NSTimeInterval *)startTime fromCoder:(NSCoder *)coder;

/*!
	@method     simulationSignatureFromCoder:layerSize:
	@abstract   A plugin hook that names the simulation a frame belongs to.
	@discussion Introduced in FxGrip 0.1.0. Return a string made of every value the simulation depends
				on, such as gravity, read from the captured state. `layerSize` is the size of the source
				picture that the layer hook of the engine gets, or zero for a frame that calls no layer hook; include
				it when the simulation is built from it. The session
				cache and the bake keep the steps of each string apart, so a step simulated with other
				settings is never shown, and two renders with different settings keep both. Leave out a
				value that only changes the look. Format numbers with `%a` for their exact value. The
				default returns nil: the steps are then shared by every frame, and the effect calls
				the backend's `resetSimulationCache` when a setting changes.
*/
- (nullable NSString *)simulationSignatureFromCoder:(NSCoder *)coder layerSize:(CGSize)layerSize;

/*!
	@method     installPhysicsSimulationStore:
	@abstract   An engine hook that backs the render engine's deterministic simulation with a store.
	@discussion Introduced in FxGrip 0.1.0. The base returns NO, because it owns no render engine. An
				engine subclass whose backend simulates physics overrides it, installs `store` on that
				backend, switches the backend to session-cache mode, and returns YES.

	`FxGripPhysicsBake` calls this when it loads, so the simulation fills lazily as frames
	render and persists with the document. Returning NO leaves the bake inert, which is
	what happens when the plugin installed a backend that does not simulate.
*/
- (BOOL)installPhysicsSimulationStore:(id<FxGripPhysicsSimulationStore>)store;

#pragma mark Render seam

/*!
	@method     renderSceneFromCoder:sourceTile:toTexture:atTime:error:
	@abstract   An engine hook that draws one frame from the decoded plugin state into the
				destination texture.
	@discussion The base implementation is the passthrough: it copies `sourceTile` into `texture`
				with `blitTile:toTexture:error:`, or succeeds with no source. An engine subclass
				overrides it to build and draw its scene, and calls the base when its renderer cannot
				run so the source shows unchanged. `renderTime` is the effect's clip time. The
				destination texture is already resolved and non-nil.

	The hook leaves the frame's bottom row first in `texture`, which is how the host stores
	an image. A Metal renderer writes the top row first, so an engine finishes its frame with
	`flipTextureVertically:error:`. The base turns the frame again for a destination tile
	whose `imageOrigin` is top-left.
*/
- (BOOL)renderSceneFromCoder:(NSCoder *)coder
				  sourceTile:(nullable FxImageTile *)sourceTile
				   toTexture:(id<MTLTexture>)texture
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)error;

#pragma mark Decoding the host state

/*!
	@method     decodeCameraTransform:fromCoder:
	@abstract   The host camera's camera-to-world transform, the inverse of the encoded view matrix.
	@discussion Returns NO and leaves `transform` unchanged when the coder holds no view matrix. The
				result is in the simd column-vector convention, ready for a camera node or entity
				transform.
*/
- (BOOL)decodeCameraTransform:(simd_float4x4 *)transform fromCoder:(NSCoder *)coder;

/*!
	@method     decodeLayerTransform:fromCoder:
	@abstract   The host layer's model-to-world transform.
	@discussion Returns NO and leaves `transform` unchanged when the coder holds no model matrix. The
				result is in the simd column-vector convention. The source layer plane sits at this
				transform. Motion's matrix for a layer of a 2D group has no depth axis. The result has
				one that stands on the layer's plane.
*/
- (BOOL)decodeLayerTransform:(simd_float4x4 *)transform fromCoder:(NSCoder *)coder;

/*!
	@method     decodeProjectionMatrix:fromCoder:
	@abstract   The host camera's projection matrix, in the Metal clip convention.
	@discussion Returns NO and leaves `matrix` unchanged when the coder holds no projection matrix.
				The capture pass stores what `Fx3DAPI_v5` reports through `metalProjectionMatrixAtTime:`,
				so the depth range is [0, 1] and the matrix suits a Metal vertex shader directly. A
				RealityKit camera expects the depth reversed, which `fxgHostCamera` takes care of.
				A SceneKit camera expects [-1, 1] and builds its projection from the frustum instead.
*/
- (BOOL)decodeProjectionMatrix:(simd_float4x4 *)matrix fromCoder:(NSCoder *)coder;

/*!
	@method     cameraMotionFromCoder:
	@abstract   The camera's linear and angular velocity at the frame, by central difference of the
				view-matrix samples one frame on each side.
	@discussion Returns zero motion when either sample is absent, which is the case when the frame
				duration was unknown at capture. An engine feeds the result to its motion blur.
*/
- (FxGripCameraMotion)cameraMotionFromCoder:(NSCoder *)coder;

/*! The scene-wide interaction captured from `particleInteraction`, or nil when none was set. */
- (nullable FxGripParticleInteraction *)decodeParticleInteractionFromCoder:(NSCoder *)coder;

/*! The field configurations captured from `particleInteractionFields`, or nil when none were set. */
- (nullable NSDictionary<NSString *, FxGripParticleInteraction *> *)decodeParticleInteractionFieldsFromCoder:(NSCoder *)coder;

#pragma mark Render utilities

/*!
	@method     blitTile:toTexture:error:
	@abstract   Copies the source tile's texture into the destination texture, clipped to the smaller
				of the two.
	@discussion Uses a pooled command queue from `FxGripMTLDeviceCache` and waits for completion.
				Succeeds without copying when the source tile has no Metal texture. Returns NO with an
				error when no command queue is available.
*/
- (BOOL)blitTile:(FxImageTile *)sourceTile toTexture:(id<MTLTexture>)texture error:(NSError * _Nullable *)error;

/*!
	@method     flipTextureVertically:error:
	@abstract   Reverses the order of a texture's rows in place, and waits for the GPU.
	@discussion Introduced in FxGrip 0.1.0. An engine calls this on its finished frame, because Metal
				renders the top row first and the host stores the bottom row first. Pixel values are
				read and written unchanged. The texture needs render-target usage. Returns NO with an
				error when the GPU resources are unavailable.
*/
- (BOOL)flipTextureVertically:(id<MTLTexture>)texture error:(NSError * _Nullable *)error;

/*!
	@method     layerMeshForSourceTile:fromCoder:
	@abstract   The source tile laid back onto its layer, or nil when the host has not placed it.
	@discussion Introduced in FxGrip 0.1.0. A tile the host only scaled or moved gives nil, and
				`layerRectForSourceTile:` is all an engine needs to show it. The captured camera in the
				coder tells which way the tile's pixel coordinates run: up in Motion, down in Final Cut
				Pro. Without a coder they are taken to run up.
*/
- (nullable FxGripSpaceLayerMesh *)layerMeshForSourceTile:(FxImageTile *)sourceTile fromCoder:(nullable NSCoder *)coder;

/*!
	@method     layerRectForSourceTile:
	@abstract   The rectangle the source tile covers in the host layer's own units.
	@discussion Introduced in FxGrip 0.1.0. The host's layer transform is in project pixels and holds no
				image size, so a plane that shows the tile takes its size and center from here. The
				rectangle is the same at every render resolution, up to the rounding of the tile's
				pixel bounds. A tile without an inverse pixel transform gives its pixel bounds. For a clip
				the host has already placed in perspective, the rectangle is the bounds of
				`layerMeshForSourceTile:fromCoder:` and can be larger than the clip.
*/
- (CGRect)layerRectForSourceTile:(FxImageTile *)sourceTile;

/*!
	@method     pictureRectForSourceTile:fromCoder:
	@abstract   The rectangle the picture covers in the host layer's own units.
	@discussion Introduced in FxGrip 0.1.0. Motion can hand over a tile that covers the whole canvas around a
				smaller layer. `layerRectForSourceTile:` is the rectangle of that tile, and this is the
				rectangle of the layer inside it. Content placed by the picture takes its size and center
				from here.
*/
- (CGRect)pictureRectForSourceTile:(FxImageTile *)sourceTile fromCoder:(nullable NSCoder *)coder;

/*! An `FxGripPlugErrorDomain` error with the `kFxGripError_SpaceRenderFailure` code and `reason`
	as its localized description. */
- (NSError *)spaceErrorWithReason:(NSString *)reason;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripSpaceEffect_h */
