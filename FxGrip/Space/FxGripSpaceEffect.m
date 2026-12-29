/*!
	@file       FxGripSpaceEffect.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-09
	@header     FxGripSpaceEffect
	@abstract   Implements the engine-neutral base of a 3D Space effect.
	@discussion Introduced in FxGrip 0.1.0. The capture pass encodes the host camera, lights, view-matrix
	            samples one frame on each side of the render time, and the inter-particle force
	            configuration into the per-frame coder, then runs the engine and plugin hooks. The
	            render pass resolves the destination texture and hands the frame to the engine hook,
	            whose default copies the source unchanged. Host FxMatrix44 values are converted into
	            the simd column-vector convention here.
*/

#import "FxGripSpaceEffect.h"
#import "FxGripPhysicsBake.h"
#import "FxGripTileableEffect+Extensions.h"
#import "NSCoder+FxPlug.h"
#import "FxGripMTLDeviceCache.h"
#import "FxTileImage+FxGrip.h"
#import "FxGripRect.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"
#import <FxPlug/Fx3DAPI.h>
#import <FxPlug/FxLightingAPI.h>

// Distinct coder key prefixes for the view-matrix samples one frame on each side of the render time.
static NSString * const FxGripSpaceCoderPrevKey = @"_fxspace_prev";
static NSString * const FxGripSpaceCoderNextKey = @"_fxspace_next";

static NSString * const FxGripSpaceCoderInteractionKey = @"_fxspace_interaction";
static NSString * const FxGripSpaceCoderInteractionFieldsKey = @"_fxspace_interaction_fields";
// The simulation's first time, in seconds, with the preroll taken off.
static NSString * const FxGripSpaceCoderSimulationStartKey = @"_fxspace_simulation_start";

/*! Converts a host double, row-major Matrix44Data into a simd column-vector matrix. The narrowing copy keeps the
	element order, which leaves the host's rows in the simd columns, so the result is transposed. */
static simd_float4x4 FxGripMatrixFromCoderData(Matrix44Data *data)
{
	matrix_float4x4 rows;
	[NSCoder floatMatrix:&rows fromDoubleMatrix:data];
	return simd_transpose(rows);
}

/*! The transform with a depth axis. The model matrix Motion gives a layer of a 2D group flattens the depth onto
	the layer's plane. Content in front of the layer then has no depth, and physics cannot run. The axis
	added here stands on the plane and has the plane's scale. Points of the plane keep their place. */
static simd_float4x4 FxGripTransformWithDepth(simd_float4x4 transform)
{
	const simd_float3 normal = simd_cross(transform.columns[0].xyz, transform.columns[1].xyz);
	const float area = simd_length(normal);
	if (!(area > 0.0f) || simd_length(transform.columns[2].xyz) > 1.0e-6f * sqrtf(area)) {
		return transform;
	}
	transform.columns[2] = simd_make_float4(normal / sqrtf(area), 0.0f);
	return transform;
}

/*! The x, y and w rows of a host matrix, over the x, y and w columns: its action on the points of the plane z = 0. */
static simd_double3x3 FxGripPlaneMatrix(const Matrix44Data data)
{
	return simd_matrix_from_rows(simd_make_double3(data[0][0], data[0][1], data[0][3]),
								 simd_make_double3(data[1][0], data[1][1], data[1][3]),
								 simd_make_double3(data[3][0], data[3][1], data[3][3]));
}

/*! Whether a pixel transform turns, shears or projects the layer, which is more than scaling and moving it. */
static BOOL FxGripPlaneMatrixPlacesLayer(simd_double3x3 matrix)
{
	const double tolerance = 1.0e-9;
	return fabs(matrix.columns[1].x) > tolerance || fabs(matrix.columns[0].y) > tolerance
		|| fabs(matrix.columns[0].z) > tolerance || fabs(matrix.columns[1].z) > tolerance;
}

/*! How many rows an area starts above a frame's first stored row, given which end of the pixel range that row is. */
static NSInteger FxGripFirstRowOffset(FxRect area, FxRect frame, BOOL firstRowIsHighest)
{
	return firstRowIsHighest ? (NSInteger)frame.top - area.top : (NSInteger)area.bottom - frame.bottom;
}

#pragma mark - The placed layer

@implementation FxGripSpaceLayerMesh

- (instancetype)initWithPositions:(NSData *)positions
			   textureCoordinates:(NSData *)textureCoordinates
						  indices:(NSData *)indices
						   bounds:(CGRect)bounds
{
	self = [super init];
	if (self != nil) {
		_positions = [positions copy];
		_textureCoordinates = [textureCoordinates copy];
		_indices = [indices copy];
		_bounds = bounds;
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_positions);
	NARC_RELEASE(_textureCoordinates);
	NARC_RELEASE(_indices);
	SUPER_DEALLOC();
}

@end

@implementation FxGripSpaceEffect

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		_rendersSourceLayerPlane = YES;
		self.needsFullBuffer = YES; // a 3D render projects the whole frame, not a sub-tile
		// With less than this, Motion applies the layer's 3D transform again to a filter's finished frame.
		self.pixelTransformSupport = kFxPixelTransform_Full;
	}
	return self;
}

#pragma mark Capture (state pass)

/*!
	@method		pluginCoder:atTime:quality:error:
	@abstract	Encodes the host camera, lights, velocity samples, interactions, and engine state into plugin state.
	@discussion	Introduced in FxGrip 0.1.0. Runs in the capture pass, where the Fx3DAPI_v5 and
				FxLightingAPI_v3 APIs are valid. The prev and next view-matrix samples are encoded only
				when the frame duration is valid and positive. The engine hook runs next, and the plugin
				hook encodeSceneParametersIntoCoder:atTime:error: runs last and its result is returned. */
- (BOOL)pluginCoder:(NSCoder *)coder
			 atTime:(CMTime)renderTime
			quality:(FxQuality)qualityLevel
			  error:(NSError * _Nullable *)outError
{
	id<Fx3DAPI_v5> space = self.apiManager.spaceAPIv5;
	if (space != nil) {
		[coder encodeFx3DAPI:space];

		CMTime frameDuration = self.frameDuration;
		if (CMTIME_IS_VALID(frameDuration) && CMTimeGetSeconds(frameDuration) > 0.0) {
			[coder encodeFx3DAPI:space atTime:CMTimeSubtract(renderTime, frameDuration) forKey:FxGripSpaceCoderPrevKey];
			[coder encodeFx3DAPI:space atTime:CMTimeAdd(renderTime, frameDuration) forKey:FxGripSpaceCoderNextKey];
		}
	}

	id<FxLightingAPI_v3> lighting = self.apiManager.lightingAPIv3;
	if (lighting != nil) {
		[coder encodeFxLightingAPI:lighting];
	}

	FxGripParticleInteraction *interaction = self.particleInteraction;
	if (interaction != nil) {
		[coder encodeObject:interaction forKey:FxGripSpaceCoderInteractionKey];
	}
	NSDictionary<NSString *, FxGripParticleInteraction *> *interactionFields = self.particleInteractionFields;
	if (interactionFields.count > 0) {
		[coder encodeObject:interactionFields forKey:FxGripSpaceCoderInteractionFieldsKey];
	}

	if (self.simulationStartsAtInput) {
		CMTime start = self.inputStartTime;
		if (!CMTIME_IS_NUMERIC(start)) {
			start = self.effectStartTime;
		}
		if (CMTIME_IS_NUMERIC(start)) {
			[coder encodeDouble:CMTimeGetSeconds(start) - self.simulationPreroll forKey:FxGripSpaceCoderSimulationStartKey];
		}
	}

	if (![self encodeEngineStateIntoCoder:coder atTime:renderTime error:outError]) {
		return NO;
	}
	return [self encodeSceneParametersIntoCoder:coder atTime:renderTime error:outError];
}

/*! @abstract The default per-frame parameter capture hook, a no-op returning YES; a plugin overrides it. */
- (BOOL)encodeSceneParametersIntoCoder:(NSCoder *)coder
								atTime:(CMTime)renderTime
								 error:(NSError * _Nullable *)error
{
	return YES;
}

/*! @abstract The default engine capture hook, a no-op returning YES; an engine subclass overrides it. */
- (BOOL)encodeEngineStateIntoCoder:(NSCoder *)coder
							atTime:(CMTime)renderTime
							 error:(NSError * _Nullable *)error
{
	return YES;
}

#pragma mark Geometry callbacks

/*! @abstract Reports the whole destination image bounds, because a 3D render projects the full frame. */
- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(FxImageTile *)destinationImage
				 pluginCoder:(NSCoder *)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)outError
{
	*destinationImageRect = destinationImage.imagePixelBounds;
	return YES;
}

/*! @abstract Requests the full source image bounds so the whole layer is available to the projection. */
- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder *)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)outError
{
	if (sourceImageIndex < sourceImages.count) {
		*sourceTileRect = sourceImages[sourceImageIndex].imagePixelBounds;
	} else {
		*sourceTileRect = destinationTileRect;
	}
	return YES;
}

#pragma mark Render

/*!
	@method		renderDestinationImage:sourceImages:pluginCoder:atTime:error:
	@abstract	Resolves the destination texture and hands the frame to the engine render hook.
	@discussion	Introduced in FxGrip 0.1.0. An engine draws the camera's whole frame. When the tile covers
				another area, the frame is drawn into a texture of its own and copied to its place. */
- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(NSArray<FxImageTile *> *)sourceImages
				   pluginCoder:(NSCoder *)pluginCoder
						atTime:(CMTime)renderTime
						 error:(NSError * _Nullable *)outError
{
	id<MTLTexture> destinationTexture = [destinationImage metalTextureForDevice:destinationImage.device];
	if (destinationTexture == nil) {
		if (outError != NULL) {
			*outError = [self spaceErrorWithReason:@"the destination tile has no Metal texture"];
		}
		return NO;
	}

	const FxRect tileBounds = destinationImage.tilePixelBounds;
	const FxRect frameBounds = [self framePixelBoundsForDestinationTile:destinationImage fromCoder:pluginCoder];
	const NSInteger column = (NSInteger)frameBounds.left - tileBounds.left;
	const NSInteger row = FxGripFirstRowOffset(frameBounds, tileBounds, [self pixelsOfTile:destinationImage runDownFromCoder:pluginCoder]);
	id<MTLTexture> frameTexture = destinationTexture;
	if (!FxGripRectEqualToRect(frameBounds, tileBounds)) {
		MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:destinationTexture.pixelFormat
																							  width:frameBounds.right - frameBounds.left
																							 height:frameBounds.top - frameBounds.bottom
																						  mipmapped:NO];
		descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
		descriptor.storageMode = MTLStorageModePrivate;
		frameTexture = NARC_AUTORELEASE([destinationTexture.device newTextureWithDescriptor:descriptor]);
		if (frameTexture == nil) {
			if (outError != NULL) {
				*outError = [self spaceErrorWithReason:@"the frame's texture could not be created"];
			}
			return NO;
		}
		// An engine may draw over what the tile already holds.
		if (![self copyTexture:destinationTexture toTexture:frameTexture column:-column row:-row error:outError]) {
			return NO;
		}
	}

	if (![self renderSceneFromCoder:pluginCoder
						 sourceTile:sourceImages.firstObject
						  toTexture:frameTexture
							 atTime:renderTime
							  error:outError]) {
		return NO;
	}
	if (frameTexture != destinationTexture
		&& ![self copyTexture:frameTexture toTexture:destinationTexture column:column row:row error:outError]) {
		return NO;
	}
	// The render hook leaves the bottom row first.
	if (destinationImage.imageOrigin == kFxImageOrigin_TOP_LEFT) {
		return [self flipTextureVertically:destinationTexture error:outError];
	}
	return YES;
}

#pragma mark Deterministic simulation

/*! @abstract Turns the bake on or off, and loads its extension when the initializer has already loaded the others. */
- (void)setPhysicsBakeEnabled:(BOOL)physicsBakeEnabled
{
	_physicsBakeEnabled = physicsBakeEnabled;
	if (physicsBakeEnabled && !self.hasPhysicsBake) {
		[self installExtension:(id<FxGripExtension>)[self newPhysicsBakeExtension]];
	}
}

/*! @abstract Adds the physics-bake extension to the loaded set when physicsBakeEnabled. */
- (NSMutableArray<id<FxGripExtension>> *)loadExtensions
{
	NSMutableArray<id<FxGripExtension>> *extensions = [super loadExtensions];
	if (self.physicsBakeEnabled) {
		[extensions addObject:(id<FxGripExtension>)[self newPhysicsBakeExtension]];
	}
	return extensions;
}

- (BOOL)decodeSimulationStartTime:(NSTimeInterval *)startTime fromCoder:(NSCoder *)coder
{
	if (![coder containsValueForKey:FxGripSpaceCoderSimulationStartKey]) {
		return NO;
	}
	*startTime = [coder decodeDoubleForKey:FxGripSpaceCoderSimulationStartKey];
	return YES;
}

/*! @abstract The default simulation hook, nil; a plugin names its simulation. */
- (nullable NSString *)simulationSignatureFromCoder:(NSCoder *)coder layerSize:(CGSize)layerSize
{
	return nil;
}

/*! @abstract The base owns no render engine, so no store is installed. */
- (BOOL)installPhysicsSimulationStore:(id<FxGripPhysicsSimulationStore>)store
{
	return NO;
}

/*! @abstract The passthrough render: the source copied unchanged, or success with no source. */
- (BOOL)renderSceneFromCoder:(NSCoder *)coder
				  sourceTile:(nullable FxImageTile *)sourceTile
				   toTexture:(id<MTLTexture>)texture
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)error
{
	if (sourceTile == nil) {
		return YES;
	}
	const BOOL topRowFirst = sourceTile.imageOrigin == kFxImageOrigin_TOP_LEFT;
	CGRect frame = CGRectZero;
	if (self.pixelTransformSupport == kFxPixelTransform_Full && [self getFrame:&frame ofTile:sourceTile fromCoder:coder]) {
		// The host has put the clip where it belongs in the frame, so it goes to the same pixels.
		id<MTLTexture> sourceTexture = [sourceTile metalTextureForDevice:sourceTile.device];
		const FxRect framePixels = FxGripRectMake((SInt32)lround(CGRectGetMinX(frame)), (SInt32)lround(CGRectGetMinY(frame)),
												  (SInt32)lround(CGRectGetMaxX(frame)), (SInt32)lround(CGRectGetMaxY(frame)));
		const BOOL runDown = [self pixelsOfTile:sourceTile runDownFromCoder:coder];
		if (sourceTexture != nil
			&& ![self copyTexture:sourceTexture
						toTexture:texture
						   column:(NSInteger)sourceTile.tilePixelBounds.left - framePixels.left
							  row:FxGripFirstRowOffset(sourceTile.tilePixelBounds, framePixels, runDown != topRowFirst)
							error:error]) {
			return NO;
		}
	} else if (![self blitTile:sourceTile toTexture:texture error:error]) {
		return NO;
	}
	if (topRowFirst) {
		return [self flipTextureVertically:texture error:error];
	}
	return YES;
}

#pragma mark The frame in a tile

/*!
	@method		getViewport:ofTile:fromCoder:
	@abstract	Finds the step from the camera's clip plane to a tile's pixels.
	@discussion	Introduced in FxGrip 0.1.0. The tile's transform takes a layer point to its pixel, and the
				captured camera takes the same point to clip space. Returns NO without a camera or a
				transform. A layer seen edge-on gives values that are not finite. */
- (BOOL)getViewport:(simd_double3x3 *)viewport ofTile:(FxImageTile *)tile fromCoder:(nullable NSCoder *)coder
{
	Matrix44Data *model = [coder decodeFx3DModelMatrixData];
	Matrix44Data *view = [coder decodeFx3DViewMatrixData];
	Matrix44Data *projection = [coder decodeFx3DProjectionMatrixData];
	FxMatrix44 *pixelTransform = tile.pixelTransform;
	if (model == NULL || view == NULL || projection == NULL || pixelTransform == nil) {
		return NO;
	}

	Matrix44Data clip;
	for (NSUInteger row = 0; row < 4; row++) {
		for (NSUInteger column = 0; column < 4; column++) {
			clip[row][column] = 0.0;
			for (NSUInteger i = 0; i < 4; i++) {
				for (NSUInteger j = 0; j < 4; j++) {
					clip[row][column] += (*projection)[row][i] * (*view)[i][j] * (*model)[j][column];
				}
			}
		}
	}

	const simd_double3x3 step = simd_mul(FxGripPlaneMatrix(*[pixelTransform matrix]), simd_inverse(FxGripPlaneMatrix(clip)));
	*viewport = simd_mul(1.0 / step.columns[2].z, step);
	return YES;
}

/*!
	@method		pixelsOfTile:runDownFromCoder:
	@abstract	Whether a tile's pixel coordinates run from the top of the picture to the bottom.
	@discussion	Introduced in FxGrip 0.1.0. Motion counts pixels up from the bottom and Final Cut Pro counts
				them down from the top. The order of the rows in memory is the tile's `imageOrigin` and
				does not follow from this. */
- (BOOL)pixelsOfTile:(FxImageTile *)tile runDownFromCoder:(nullable NSCoder *)coder
{
	simd_double3x3 viewport;
	return [self getViewport:&viewport ofTile:tile fromCoder:coder] && simd_determinant(viewport) < 0.0;
}

/*!
	@method		getFrame:ofTile:fromCoder:
	@abstract	Finds the camera's frame in the pixels of a tile whose pixel transform holds the 3D placement.
	@discussion	Introduced in FxGrip 0.1.0. The viewport is a scale and a translation. Returns NO when it is
				anything else, which means the tile's transform does not hold the camera, and when the
				layer is seen edge-on. */
- (BOOL)getFrame:(CGRect *)frame ofTile:(FxImageTile *)tile fromCoder:(NSCoder *)coder
{
	simd_double3x3 viewport;
	if (![self getViewport:&viewport ofTile:tile fromCoder:coder]) {
		return NO;
	}
	const double halfWidth = viewport.columns[0].x, halfHeight = fabs(viewport.columns[1].y);
	const double tolerance = 1.0e-3;
	// Written so that a value that is not a number fails.
	if (!(halfWidth > 0.0 && halfHeight > 0.0
		  && fabs(viewport.columns[1].x) < tolerance * halfWidth && fabs(viewport.columns[0].y) < tolerance * halfHeight
		  && fabs(viewport.columns[0].z) < tolerance && fabs(viewport.columns[1].z) < tolerance
		  && isfinite(viewport.columns[2].x) && isfinite(viewport.columns[2].y))) {
		return NO;
	}
	*frame = CGRectMake(viewport.columns[2].x - halfWidth, viewport.columns[2].y - halfHeight, halfWidth * 2.0, halfHeight * 2.0);
	return YES;
}

/*!
	@method		framePixelBoundsForDestinationTile:fromCoder:
	@abstract	The pixels the camera's frame covers around a destination tile.
	@discussion	Introduced in FxGrip 0.1.0. The tile itself is the frame when its transform does not hold the
				camera. It is also when the image has the frame's size: a host can report such a tile with
				a transform whose origin is elsewhere. */
- (FxRect)framePixelBoundsForDestinationTile:(FxImageTile *)tile fromCoder:(NSCoder *)coder
{
	const FxRect tileBounds = tile.tilePixelBounds, imageBounds = tile.imagePixelBounds;
	CGRect frame = CGRectZero;
	if (self.pixelTransformSupport != kFxPixelTransform_Full || ![self getFrame:&frame ofTile:tile fromCoder:coder]) {
		return tileBounds;
	}
	const long width = lround(frame.size.width), height = lround(frame.size.height);
	const long largestSide = kFxGripMaxTextureSide;
	if (width < 1 || height < 1 || width > largestSide || height > largestSide
		|| fabs(frame.origin.x) > INT32_MAX / 2 || fabs(frame.origin.y) > INT32_MAX / 2) {
		return tileBounds;
	}
	if (labs(width - (imageBounds.right - imageBounds.left)) <= 1 && labs(height - (imageBounds.top - imageBounds.bottom)) <= 1) {
		return imageBounds;
	}
	const long left = lround(frame.origin.x), bottom = lround(frame.origin.y);
	return FxGripRectMake((SInt32)left, (SInt32)bottom, (SInt32)(left + width), (SInt32)(bottom + height));
}

#pragma mark Decoding the host state

- (BOOL)decodeCameraTransform:(simd_float4x4 *)transform fromCoder:(NSCoder *)coder
{
	Matrix44Data *viewData = [coder decodeFx3DViewMatrixData];
	if (viewData == NULL) {
		return NO;
	}
	// The host view matrix maps world to camera; the camera transform is its inverse.
	*transform = simd_inverse(FxGripMatrixFromCoderData(viewData));
	return YES;
}

- (BOOL)decodeLayerTransform:(simd_float4x4 *)transform fromCoder:(NSCoder *)coder
{
	Matrix44Data *modelData = [coder decodeFx3DModelMatrixData];
	if (modelData == NULL) {
		return NO;
	}
	*transform = FxGripTransformWithDepth(FxGripMatrixFromCoderData(modelData));
	return YES;
}

- (BOOL)decodeProjectionMatrix:(simd_float4x4 *)matrix fromCoder:(NSCoder *)coder
{
	Matrix44Data *projectionData = [coder decodeFx3DProjectionMatrixData];
	if (projectionData == NULL) {
		return NO;
	}
	*matrix = FxGripMatrixFromCoderData(projectionData);
	return YES;
}

- (FxGripCameraMotion)cameraMotionFromCoder:(NSCoder *)coder
{
	Matrix44Data *prevData = [coder decodeFx3DViewMatrixData:FxGripSpaceCoderPrevKey];
	Matrix44Data *nextData = [coder decodeFx3DViewMatrixData:FxGripSpaceCoderNextKey];
	if (prevData == NULL || nextData == NULL) {
		return FxGripCameraMotionZero();
	}

	simd_float4x4 previous = simd_inverse(FxGripMatrixFromCoderData(prevData));
	simd_float4x4 next = simd_inverse(FxGripMatrixFromCoderData(nextData));
	CMTime frameDuration = self.frameDuration;
	float dt = CMTIME_IS_VALID(frameDuration) ? (float)CMTimeGetSeconds(frameDuration) : 0.0f;

	return FxGripCameraMotionCentral(previous, next, dt);
}

- (nullable FxGripParticleInteraction *)decodeParticleInteractionFromCoder:(NSCoder *)coder
{
	@try {
		return [coder decodeObjectOfClass:FxGripParticleInteraction.class forKey:FxGripSpaceCoderInteractionKey];
	} @catch (NSException *exception) {
		return nil;
	}
}

- (nullable NSDictionary<NSString *, FxGripParticleInteraction *> *)decodeParticleInteractionFieldsFromCoder:(NSCoder *)coder
{
	NSDictionary<NSString *, FxGripParticleInteraction *> *configurations = nil;
	@try {
		configurations = [coder decodeObjectOfClasses:
						  [NSSet setWithObjects:NSDictionary.class, NSString.class, FxGripParticleInteraction.class, nil]
											   forKey:FxGripSpaceCoderInteractionFieldsKey];
	} @catch (NSException *exception) {
		configurations = nil;
	}
	return configurations.count > 0 ? configurations : nil;
}

#pragma mark Render utilities

- (BOOL)blitTile:(FxImageTile *)sourceTile toTexture:(id<MTLTexture>)destinationTexture error:(NSError * _Nullable *)outError
{
	id<MTLTexture> sourceTexture = [sourceTile metalTextureForDevice:sourceTile.device];
	if (sourceTexture == nil) {
		return YES;
	}

	return [self copyTexture:sourceTexture toTexture:destinationTexture column:0 row:0 clearing:NO error:outError];
}

/*! @abstract Clears the destination and copies the source to a column and row of it, which may be negative. */
- (BOOL)copyTexture:(id<MTLTexture>)sourceTexture
		  toTexture:(id<MTLTexture>)destinationTexture
			 column:(NSInteger)column
				row:(NSInteger)row
			  error:(NSError * _Nullable *)outError
{
	return [self copyTexture:sourceTexture toTexture:destinationTexture column:column row:row clearing:YES error:outError];
}

- (BOOL)copyTexture:(id<MTLTexture>)sourceTexture
		  toTexture:(id<MTLTexture>)destinationTexture
			 column:(NSInteger)column
				row:(NSInteger)row
		   clearing:(BOOL)clearing
			  error:(NSError * _Nullable *)outError
{
	FxGripMTLDeviceCache *deviceCache = FxGripMTLDeviceCache.deviceCache;
	FxGripMTLDeviceCacheItem *item = [deviceCache deviceWithRegistryID:destinationTexture.device.registryID];
	id<MTLCommandQueue> commandQueue = item != nil ? [item getNextFreeCommandQueue] : [destinationTexture.device newCommandQueue];
	if (commandQueue == nil) {
		if (outError != NULL) {
			*outError = [self spaceErrorWithReason:@"no command queue for the copy"];
		}
		return NO;
	}

	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	if (clearing) {
		MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
		pass.colorAttachments[0].texture = destinationTexture;
		pass.colorAttachments[0].loadAction = MTLLoadActionClear;
		pass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
		pass.colorAttachments[0].storeAction = MTLStoreActionStore;
		[[commandBuffer renderCommandEncoderWithDescriptor:pass] endEncoding];
	}
	const NSInteger sourceColumn = MAX(0, -column), sourceRow = MAX(0, -row);
	const NSInteger targetColumn = MAX(0, column), targetRow = MAX(0, row);
	const NSInteger width = MIN((NSInteger)sourceTexture.width - sourceColumn, (NSInteger)destinationTexture.width - targetColumn);
	const NSInteger height = MIN((NSInteger)sourceTexture.height - sourceRow, (NSInteger)destinationTexture.height - targetRow);
	if (width > 0 && height > 0) {
		id<MTLBlitCommandEncoder> blit = [commandBuffer blitCommandEncoder];
		[blit copyFromTexture:sourceTexture
				  sourceSlice:0
				  sourceLevel:0
				 sourceOrigin:MTLOriginMake(sourceColumn, sourceRow, 0)
				   sourceSize:MTLSizeMake(width, height, 1)
					toTexture:destinationTexture
			 destinationSlice:0
			 destinationLevel:0
			destinationOrigin:MTLOriginMake(targetColumn, targetRow, 0)];
		[blit endEncoding];
	}
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];

	if (item != nil) {
		[deviceCache returnCommandQueueToCache:commandQueue];
	}
	return YES;
}

/*! @abstract The pipeline that draws a texture upside down, built once for each device and pixel format. */
- (nullable id<MTLRenderPipelineState>)flipPipelineForTexture:(id<MTLTexture>)texture
{
	static NSMutableDictionary<NSString *, id<MTLRenderPipelineState>> *pipelines = nil;
	static dispatch_once_t onceToken;
	dispatch_once(&onceToken, ^{
		pipelines = NARC_RETAIN(NSMutableDictionary.new);
	});

	NSString *key = [NSString stringWithFormat:@"%llu:%lu", texture.device.registryID, (unsigned long)texture.pixelFormat];
	@synchronized (pipelines) {
		id<MTLRenderPipelineState> pipeline = pipelines[key];
		if (pipeline != nil) {
			return NARC_RETAIN_AUTORELEASE(pipeline);
		}

		NSError *error = nil;
		id<MTLLibrary> library = NARC_AUTORELEASE([texture.device newDefaultLibraryWithBundle:[NSBundle bundleForClass:FxGripSpaceEffect.class]
																						error:&error]);
		if (library != nil) {
			MTLRenderPipelineDescriptor *descriptor = NARC_AUTORELEASE([[MTLRenderPipelineDescriptor alloc] init]);
			descriptor.label = @"FxGrip space flip";
			descriptor.vertexFunction = NARC_AUTORELEASE([library newFunctionWithName:@"fxGripSpaceFlipVertexShader"]);
			descriptor.fragmentFunction = NARC_AUTORELEASE([library newFunctionWithName:@"fxGripSpaceFlipFragmentShader"]);
			descriptor.colorAttachments[0].pixelFormat = texture.pixelFormat;
			pipeline = NARC_AUTORELEASE([texture.device newRenderPipelineStateWithDescriptor:descriptor error:&error]);
		}
		if (pipeline == nil) {
			NSLog(@"%s Error: %@", __func__, error);
			return nil;
		}
		pipelines[key] = pipeline;
		return pipeline;
	}
}

- (BOOL)flipTextureVertically:(id<MTLTexture>)texture error:(NSError * _Nullable *)outError
{
	id<MTLDevice> device = texture.device;
	id<MTLRenderPipelineState> pipeline = [self flipPipelineForTexture:texture];

	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:texture.pixelFormat
																						  width:texture.width
																						 height:texture.height
																					  mipmapped:NO];
	descriptor.usage = MTLTextureUsageShaderRead;
	descriptor.storageMode = MTLStorageModePrivate;
	id<MTLTexture> copy = NARC_AUTORELEASE([device newTextureWithDescriptor:descriptor]);

	FxGripMTLDeviceCache *deviceCache = FxGripMTLDeviceCache.deviceCache;
	FxGripMTLDeviceCacheItem *item = [deviceCache deviceWithRegistryID:device.registryID];
	id<MTLCommandQueue> commandQueue = item != nil ? [item getNextFreeCommandQueue] : NARC_AUTORELEASE([device newCommandQueue]);
	if (pipeline == nil || copy == nil || commandQueue == nil) {
		if (item != nil) {
			[deviceCache returnCommandQueueToCache:commandQueue];
		}
		if (outError != NULL) {
			*outError = [self spaceErrorWithReason:@"the rendered frame could not be turned the right way up"];
		}
		return NO;
	}

	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	id<MTLBlitCommandEncoder> blit = [commandBuffer blitCommandEncoder];
	[blit copyFromTexture:texture
			  sourceSlice:0
			  sourceLevel:0
			 sourceOrigin:MTLOriginMake(0, 0, 0)
			   sourceSize:MTLSizeMake(texture.width, texture.height, 1)
				toTexture:copy
		 destinationSlice:0
		 destinationLevel:0
		destinationOrigin:MTLOriginMake(0, 0, 0)];
	[blit endEncoding];

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = texture;
	pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
	[encoder setRenderPipelineState:pipeline];
	[encoder setFragmentTexture:copy atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
	[encoder endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];

	if (item != nil) {
		[deviceCache returnCommandQueueToCache:commandQueue];
	}
	if (commandBuffer.status == MTLCommandBufferStatusError) {
		if (outError != NULL) {
			*outError = [self spaceErrorWithReason:commandBuffer.error.localizedDescription ?: @"the GPU failed to turn the rendered frame"];
		}
		return NO;
	}
	return YES;
}

- (nullable FxGripSpaceLayerMesh *)layerMeshForSourceTile:(FxImageTile *)sourceTile fromCoder:(nullable NSCoder *)coder
{
	FxMatrix44 *pixelTransform = sourceTile.pixelTransform;
	if (pixelTransform == nil) {
		return nil;
	}
	const simd_double3x3 layerToPixel = FxGripPlaneMatrix(*[pixelTransform matrix]);
	if (!FxGripPlaneMatrixPlacesLayer(layerToPixel)) {
		return nil;
	}

	enum { cells = 64, side = cells + 1 };
	const double step = 1.0 / (double)cells;
	const FxRect tile = sourceTile.tilePixelBounds;
	const FxRect shown = FxGripRectIntersection(tile, sourceTile.imagePixelBounds);
	const simd_double3x3 pixelToLayer = simd_inverse(layerToPixel);
	const BOOL firstRowIsHighest = [self pixelsOfTile:sourceTile runDownFromCoder:coder] != (sourceTile.imageOrigin == kFxImageOrigin_TOP_LEFT);
	const BOOL mirrored = simd_determinant(layerToPixel) < 0.0; // a counterclockwise cell of pixels is clockwise on the layer
	NSMutableData *positions = [NSMutableData dataWithLength:side * side * sizeof(simd_float3)];
	NSMutableData *coordinates = [NSMutableData dataWithLength:side * side * sizeof(simd_float2)];
	NSMutableData *indices = [NSMutableData dataWithCapacity:cells * cells * 6 * sizeof(uint32_t)];
	simd_float3 *position = positions.mutableBytes;
	simd_float2 *coordinate = coordinates.mutableBytes;

	// The last component is the reciprocal of the distance from the camera, and is negative behind it.
	double nearness[side * side], nearest = 0.0;
	for (NSUInteger index = 0; index < side * side; index++) {
		const double x = shown.left + (double)(shown.right - shown.left) * (index % side) * step;
		const double y = shown.bottom + (double)(shown.top - shown.bottom) * (index / side) * step;
		const simd_double3 point = simd_mul(pixelToLayer, simd_make_double3(x, y, 1.0));
		nearness[index] = point.z;
		nearest = MAX(nearest, point.z);
		position[index] = simd_make_float3((float)(point.x / point.z), (float)(point.y / point.z), 0.0f);
		const double row = (y - tile.bottom) / (tile.top - tile.bottom);
		coordinate[index] = simd_make_float2((float)((x - tile.left) / (tile.right - tile.left)),
											 (float)(firstRowIsHighest ? 1.0 - row : row));
	}

	// A cell at or behind the layer's horizon shows no part of the layer.
	const double horizon = nearest * 1.0e-4;
	simd_float2 low = simd_make_float2(INFINITY, INFINITY), high = -low;
	for (uint32_t row = 0; row < cells; row++) {
		for (uint32_t column = 0; column < cells; column++) {
			const uint32_t first = row * side + column;
			const uint32_t right = first + 1, above = first + side;
			const uint32_t corners[4] = { first, mirrored ? above : right, first + side + 1, mirrored ? right : above };
			BOOL visible = YES;
			for (NSUInteger corner = 0; corner < 4; corner++) {
				visible = visible && nearness[corners[corner]] > horizon;
			}
			if (!visible) {
				continue;
			}
			for (NSUInteger corner = 0; corner < 4; corner++) {
				low = simd_min(low, position[corners[corner]].xy);
				high = simd_max(high, position[corners[corner]].xy);
			}
			const uint32_t triangles[6] = { corners[0], corners[1], corners[2], corners[0], corners[2], corners[3] };
			[indices appendBytes:triangles length:sizeof(triangles)];
		}
	}
	const CGRect bounds = indices.length == 0 ? CGRectZero : CGRectMake(low.x, low.y, high.x - low.x, high.y - low.y);
	// A vertex no triangle uses can lie at infinity, which would spoil an engine's bounding box.
	for (NSUInteger index = 0; index < side * side; index++) {
		if (!(nearness[index] > horizon)) {
			position[index] = simd_make_float3((float)CGRectGetMidX(bounds), (float)CGRectGetMidY(bounds), 0.0f);
		}
	}
	return NARC_AUTORELEASE([[FxGripSpaceLayerMesh alloc] initWithPositions:positions
														 textureCoordinates:coordinates
																	indices:indices
																	 bounds:bounds]);
}

- (CGRect)layerRectForSourceTile:(FxImageTile *)sourceTile
{
	FxGripSpaceLayerMesh *mesh = [self layerMeshForSourceTile:sourceTile fromCoder:nil];
	if (mesh != nil) {
		return mesh.bounds;
	}
	CGRect rect = [sourceTile imageRectForPixelBounds:sourceTile.tilePixelBounds];
	return CGRectIsEmpty(rect) ? FxGripRectToCGRect(sourceTile.tilePixelBounds) : rect;
}

- (CGRect)pictureRectForSourceTile:(FxImageTile *)sourceTile fromCoder:(nullable NSCoder *)coder
{
	FxGripSpaceLayerMesh *mesh = [self layerMeshForSourceTile:sourceTile fromCoder:coder];
	if (mesh != nil) {
		return mesh.bounds;
	}
	const CGRect rect = [sourceTile imageRectForPixelBounds:sourceTile.imagePixelBounds];
	return CGRectIsEmpty(rect) ? [self layerRectForSourceTile:sourceTile] : rect;
}

- (NSError *)spaceErrorWithReason:(NSString *)reason
{
	return [NSError errorWithDomain:FxGripPlugErrorDomain
							   code:kFxGripError_SpaceRenderFailure
						   userInfo:@{ NSLocalizedDescriptionKey: reason }];
}

@end
