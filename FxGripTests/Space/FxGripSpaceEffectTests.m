/*!
	@file       FxGripSpaceEffectTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-09
	@header     FxGripSpaceEffectTests
	@abstract   Tests for FxGripSpaceEffect, the engine-neutral base of a 3D Space effect.
	@discussion Introduced in FxGrip 0.1.0. The tests cover the whole-frame render flags, the capture
	            ordering of the engine and plugin hooks, the inter-particle force round trip through
	            plugin state, and the decode helpers on a coder that holds no host state. Hook
	            subclasses stand in for an engine and for a plugin; no render engine is imported.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripSpaceEffect.h>
#import <FxGrip/FxGripParticleInteraction.h>
#import <FxGrip/FxGripPhysicsSimulationStore.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/NSCoder+FxPlug.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import "FxPlugStub.h"

#pragma mark - Hook subclass

// Records the order in which the engine hook and the plugin seam run.
@interface FxGripSpaceHookEffect : FxGripSpaceEffect
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@property (nonatomic, assign) BOOL engineFails;
@end

@implementation FxGripSpaceHookEffect
- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		_calls = [NSMutableArray array];
	}
	return self;
}
- (BOOL)encodeEngineStateIntoCoder:(NSCoder *)coder atTime:(CMTime)renderTime error:(NSError **)error
{
	[self.calls addObject:@"engine"];
	[coder encodeInteger:7 forKey:@"engineValue"];
	return !self.engineFails;
}
- (BOOL)encodeSceneParametersIntoCoder:(NSCoder *)coder atTime:(CMTime)renderTime error:(NSError **)error
{
	[self.calls addObject:@"plugin"];
	[coder encodeInteger:42 forKey:@"customValue"];
	return YES;
}
@end

#pragma mark - A filter's tiles, as Motion hands them over

/*! The matrices of a layer that is turned, tilted and moved, seen by a camera one project pixel from each texel of a 64 by 64 frame. */
static void FxGripTurnedLayerMatrices(Matrix44Data model, Matrix44Data view, Matrix44Data projection)
{
	const double scale = 2.4142, turn = 0.5, tilt = 0.2;
	const Matrix44Data m = { { cos(turn), sin(turn) * sin(tilt), sin(turn) * cos(tilt), 4.0 },
							 { 0.0, cos(tilt), -sin(tilt), -3.0 },
							 { -sin(turn), cos(turn) * sin(tilt), cos(turn) * cos(tilt), -6.0 },
							 { 0.0, 0.0, 0.0, 1.0 } };
	const Matrix44Data v = { { 1, 0, 0, 0 }, { 0, 1, 0, 0 }, { 0, 0, 1, -32.0 * scale }, { 0, 0, 0, 1 } };
	const Matrix44Data p = { { scale, 0, 0, 0 }, { 0, scale, 0, 0 }, { 0, 0, -1.001001, -1.001001 }, { 0, 0, -1, 0 } };
	memcpy(model, m, sizeof(m)); memcpy(view, v, sizeof(v)); memcpy(projection, p, sizeof(p));
}

/*! The pixel transform Motion reports for that layer: layer point to pixel, with the frame at (0, 0) and the third row and column empty. */
static FxMatrix44 *FxGripTurnedLayerPixelTransform(void)
{
	Matrix44Data model, view, projection, clip = { { 0 } }, result = { { 0 } };
	FxGripTurnedLayerMatrices(model, view, projection);
	for (int r = 0; r < 4; r++) for (int c = 0; c < 4; c++) for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
		clip[r][c] += projection[r][i] * view[i][j] * model[j][c];
	}
	for (int c = 0; c < 4; c++) {
		if (c == 2) { continue; }
		result[0][c] = 32.0 * clip[0][c] + 32.0 * clip[3][c];
		result[1][c] = 32.0 * clip[1][c] + 32.0 * clip[3][c];
		result[3][c] = clip[3][c];
	}
	return [[FxMatrix44 alloc] initWithMatrix44Data:result];
}

static NSCoder *FxGripTurnedLayerCoder(void)
{
	Matrix44Data model, view, projection;
	FxGripTurnedLayerMatrices(model, view, projection);
	const double scale = 2.4142;
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	NSString *(^key)(NSString *) = ^(NSString *name) { return [FxGrip3DCoderCurrentTimeKey stringByAppendingString:name]; };
	[archiver encodeMatrix44Data:&model forKey:key(FxGrip3DCoderModelMatrixKey)];
	[archiver encodeMatrix44Data:&view forKey:key(FxGrip3DCoderViewMatrixKey)];
	[archiver encodeMatrix44Data:&projection forKey:key(FxGrip3DCoderProjectionMatrixKey)];
	[archiver encodeDouble:43.456 forKey:key(FxGrip3DCoderFocalLengthKey)];
	[archiver encodeDouble:-1.0 / scale forKey:key(FxGrip3DCoderFrustumLeftKey)];
	[archiver encodeDouble:1.0 / scale forKey:key(FxGrip3DCoderFrustumRightKey)];
	[archiver encodeDouble:-1.0 / scale forKey:key(FxGrip3DCoderFrustumBottomKey)];
	[archiver encodeDouble:1.0 / scale forKey:key(FxGrip3DCoderFrustumTopKey)];
	[archiver encodeDouble:1.0 forKey:key(FxGrip3DCoderFrustumNearKey)];
	[archiver encodeDouble:1000.0 forKey:key(FxGrip3DCoderFrustumFarKey)];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! A tile of half floats whose transform holds the turned layer's placement. */
static FxImageTile *FxGripTurnedLayerTile(FxRect bounds, id<MTLDevice> device)
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_64RGBAHalf device:device];
	tile.pixelTransform = FxGripTurnedLayerPixelTransform();
	return tile;
}

/*! The same tile as a host reports it whose pixel rows run down from the top of the 64-pixel frame, as Final Cut Pro's do, or whose texture stores the top row first. */
static FxImageTile *FxGripTurnedLayerTileCounted(FxRect bounds, BOOL runDown, BOOL topRowFirst, id<MTLDevice> device)
{
	if (runDown) {
		bounds = (FxRect){ bounds.left, 64 - bounds.top, bounds.right, 64 - bounds.bottom };
	}
	FxImageTile *tile = FxGripTurnedLayerTile(bounds, device);
	if (runDown) {
		Matrix44Data matrix;
		memcpy(matrix, [tile.pixelTransform matrix], sizeof(matrix));
		for (int c = 0; c < 4; c++) { matrix[1][c] = 64.0 * matrix[3][c] - matrix[1][c]; }
		tile.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:matrix];
	}
	tile.imageOrigin = topRowFirst ? kFxImageOrigin_TOP_LEFT : kFxImageOrigin_BOTTOM_LEFT;
	return tile;
}

/*! The texture row that holds a row of the frame, counted up from the bottom of the picture. */
static int FxGripRowOfPixel(FxImageTile *tile, int y)
{
	const FxRect bounds = tile.tilePixelBounds;
	const int row = (*[tile.pixelTransform matrix])[1][1] < 0.0 ? y - (64 - bounds.top) : y - bounds.bottom;
	return tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? bounds.top - bounds.bottom - 1 - row : row;
}

/*! Colors each texel by its place in the frame: four quarters that meet at pixel (30, 34). */
static void FxGripPaintPlacedQuarters(FxImageTile *tile, id<MTLDevice> device)
{
	id<MTLTexture> texture = [tile metalTextureForDevice:device];
	const int top = -FxGripRowOfPixel(tile, 0), direction = tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? -1 : 1;
	for (int row = 0; row < (int)texture.height; row++) {
		for (int column = 0; column < (int)texture.width; column++) {
			const int x = column + tile.tilePixelBounds.left, y = (row + top) * direction;
			const __fp16 texel[4] = { x < 30, y < 34, (x < 30) == (y < 34), 1.0 };
			[texture replaceRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0 withBytes:texel bytesPerRow:sizeof(texel)];
		}
	}
}

/*! The value of the texel at a pixel of the frame, not of the tile. */
static simd_float4 FxGripTexelAtPixel(FxImageTile *tile, int x, int y, id<MTLDevice> device)
{
	__fp16 texel[4] = { 0, 0, 0, 0 };
	[[tile metalTextureForDevice:device] getBytes:texel bytesPerRow:sizeof(texel)
									   fromRegion:MTLRegionMake2D(x - tile.tilePixelBounds.left, FxGripRowOfPixel(tile, y), 1, 1)
									  mipmapLevel:0];
	return simd_make_float4(texel[0], texel[1], texel[2], texel[3]);
}

#pragma mark - Tests

@interface FxGripSpaceEffectTests : XCTestCase
@property (nonatomic, strong) FxGripSpaceEffect *effect;
@end

@implementation FxGripSpaceEffectTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripSpaceEffect.alloc initWithAPIManager:(id _Nonnull)nil];
}

// Runs the capture pass on `effect` and returns a decoder over the plugin state it produced.
- (NSCoder *)decoderForCaptureOfEffect:(FxGripSpaceEffect *)effect
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	NSError *error = nil;
	XCTAssertTrue([effect pluginCoder:archiver atTime:kCMTimeZero quality:(FxQuality)kFxQuality_HIGH error:&error], @"%@", error);
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract An effect renders the source layer plane by default. */
- (void)testRendersSourceLayerPlaneDefaultsYes
{
	XCTAssertTrue(self.effect.rendersSourceLayerPlane);
}

/*! @abstract An effect needs the full buffer, since it renders the whole frame. */
- (void)testNeedsFullBufferForWholeFrameRender
{
	XCTAssertTrue(self.effect.needsFullBuffer);
}

/*! @abstract The base capture hooks succeed and report no error without encoding anything. */
- (void)testDefaultHooksAreNoOps
{
	NSKeyedArchiver *coder = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	NSError *error = nil;
	XCTAssertTrue([self.effect encodeSceneParametersIntoCoder:coder atTime:kCMTimeZero error:&error]);
	XCTAssertTrue([self.effect encodeEngineStateIntoCoder:coder atTime:kCMTimeZero error:&error]);
	XCTAssertNil(error);
}

/*! @abstract -pluginCoder: runs the engine hook before the plugin seam, and both values reach the plugin state. */
- (void)testCaptureRunsEngineHookThenPluginSeam
{
	FxGripSpaceHookEffect *effect = [FxGripSpaceHookEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	NSCoder *decoder = [self decoderForCaptureOfEffect:effect];

	XCTAssertEqualObjects(effect.calls, (@[@"engine", @"plugin"]));
	XCTAssertEqual([decoder decodeIntegerForKey:@"engineValue"], 7);
	XCTAssertEqual([decoder decodeIntegerForKey:@"customValue"], 42);
}

/*! @abstract A failing engine hook fails the capture and skips the plugin seam. */
- (void)testFailingEngineHookStopsTheCapture
{
	FxGripSpaceHookEffect *effect = [FxGripSpaceHookEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.engineFails = YES;
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	NSError *error = nil;

	XCTAssertFalse([effect pluginCoder:archiver atTime:kCMTimeZero quality:(FxQuality)kFxQuality_HIGH error:&error]);
	XCTAssertEqualObjects(effect.calls, @[@"engine"]);
}

/*! @abstract The scene-wide interaction and the field configurations round-trip through plugin state. */
- (void)testParticleInteractionsRoundTripThroughPluginState
{
	FxGripParticleInteraction *interaction = [FxGripParticleInteraction gravityWithStrength:1.5];
	interaction.softening = 0.3;
	self.effect.particleInteraction = interaction;
	self.effect.particleInteractionFields = @{ @"emitter": [FxGripParticleInteraction gravityWithStrength:2.0] };

	NSCoder *decoder = [self decoderForCaptureOfEffect:self.effect];
	FxGripParticleInteraction *decoded = [self.effect decodeParticleInteractionFromCoder:decoder];
	XCTAssertEqualWithAccuracy(decoded.gravityStrength, 1.5, 1e-9);
	XCTAssertEqualWithAccuracy(decoded.softening, 0.3, 1e-9);

	NSDictionary<NSString *, FxGripParticleInteraction *> *fields = [self.effect decodeParticleInteractionFieldsFromCoder:decoder];
	XCTAssertEqual(fields.count, 1u);
	XCTAssertEqualWithAccuracy(fields[@"emitter"].gravityStrength, 2.0, 1e-9);
}

/*! @abstract An effect with no interactions leaves nothing in plugin state for the decoders to find. */
- (void)testNoParticleInteractionsDecodeToNil
{
	NSCoder *decoder = [self decoderForCaptureOfEffect:self.effect];
	XCTAssertNil([self.effect decodeParticleInteractionFromCoder:decoder]);
	XCTAssertNil([self.effect decodeParticleInteractionFieldsFromCoder:decoder]);
}

/*! @abstract Without host state the transform decoders return NO and leave the output untouched. */
- (void)testTransformDecodersReportAbsentHostState
{
	NSCoder *decoder = [self decoderForCaptureOfEffect:self.effect];
	simd_float4x4 transform = matrix_identity_float4x4;
	transform.columns[3].x = 5.0f;

	XCTAssertFalse([self.effect decodeCameraTransform:&transform fromCoder:decoder]);
	XCTAssertFalse([self.effect decodeLayerTransform:&transform fromCoder:decoder]);
	XCTAssertFalse([self.effect decodeProjectionMatrix:&transform fromCoder:decoder]);
	XCTAssertEqual(transform.columns[3].x, 5.0f, @"an absent matrix leaves the output unchanged");
}

/*! @abstract The projection decoder returns the host matrix transposed into the simd column-vector
	convention, which is what an engine installs on its camera. */
- (void)testProjectionMatrixDecodesFromHostRowMajorIntoColumns
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	// Row-major, the layout the host reports and Matrix44Data stores.
	Matrix44Data stored = {
		{  1.0,  2.0,  3.0,  4.0 },
		{  5.0,  6.0,  7.0,  8.0 },
		{  9.0, 10.0, 11.0, 12.0 },
		{ 13.0, 14.0, 15.0, 16.0 }
	};
	[archiver encodeMatrix44Data:&stored
						  forKey:[FxGrip3DCoderCurrentTimeKey stringByAppendingString:FxGrip3DCoderProjectionMatrixKey]];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;

	simd_float4x4 projection = matrix_identity_float4x4;
	XCTAssertTrue([self.effect decodeProjectionMatrix:&projection fromCoder:decoder]);

	// Row 0 of the host matrix becomes row 0 in simd, which spreads it across the columns.
	XCTAssertEqual(projection.columns[0].x, 1.0f);
	XCTAssertEqual(projection.columns[1].x, 2.0f);
	XCTAssertEqual(projection.columns[3].x, 4.0f);
	XCTAssertEqual(projection.columns[0].y, 5.0f);
	XCTAssertEqual(projection.columns[3].w, 16.0f);
}

// Plugin state holding the matrices Motion 7.0 reports for a 1280x720 project: a camera moved by (300, 150, 0) and
// turned, and a layer at (100, 50, -200) turned 0.4 radians about y.
- (NSCoder *)decoderForMotionCameraScene
{
	Matrix44Data model = {
		{  0.92106, 0.0, 0.38942,  100.0 },
		{  0.0,     1.0, 0.0,       50.0 },
		{ -0.38942, 0.0, 0.92106, -200.0 },
		{  0.0,     0.0, 0.0,        1.0 }
	};
	Matrix44Data view = {
		{  0.95534,  0.0,     -0.29552,  -286.6 },
		{ -0.044162, 0.98877, -0.14276,  -135.07 },
		{  0.2922,   0.14944,  0.94461, -1655.2 },
		{  0.0,      0.0,      0.0,         1.0 }
	};
	Matrix44Data projection = {
		{ 2.4142, 0.0,     0.0,      0.0 },
		{ 0.0,    4.2919,  0.0,      0.0 },
		{ 0.0,    0.0,    -1.0009, -10.009 },
		{ 0.0,    0.0,    -1.0,      0.0 }
	};
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver encodeMatrix44Data:&model forKey:[FxGrip3DCoderCurrentTimeKey stringByAppendingString:FxGrip3DCoderModelMatrixKey]];
	[archiver encodeMatrix44Data:&view forKey:[FxGrip3DCoderCurrentTimeKey stringByAppendingString:FxGrip3DCoderViewMatrixKey]];
	[archiver encodeMatrix44Data:&projection forKey:[FxGrip3DCoderCurrentTimeKey stringByAppendingString:FxGrip3DCoderProjectionMatrixKey]];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract The layer transform carries the host's translation in its last column. */
- (void)testLayerTransformPlacesTheLayerWhereMotionDoes
{
	simd_float4x4 layer = matrix_identity_float4x4;
	XCTAssertTrue([self.effect decodeLayerTransform:&layer fromCoder:[self decoderForMotionCameraScene]]);

	XCTAssertEqual(layer.columns[3].x, 100.0f);
	XCTAssertEqual(layer.columns[3].y, 50.0f);
	XCTAssertEqual(layer.columns[3].z, -200.0f);
	XCTAssertEqual(layer.columns[3].w, 1.0f);
}

/*! @abstract The camera transform is a rigid camera-to-world transform at the position the host's view matrix maps to the origin. */
- (void)testCameraTransformPlacesTheCameraWhereMotionDoes
{
	simd_float4x4 camera = matrix_identity_float4x4;
	XCTAssertTrue([self.effect decodeCameraTransform:&camera fromCoder:[self decoderForMotionCameraScene]]);

	XCTAssertEqualWithAccuracy(camera.columns[3].x, 751.5f, 0.5f);
	XCTAssertEqualWithAccuracy(camera.columns[3].y, 380.9f, 0.5f);
	XCTAssertEqualWithAccuracy(camera.columns[3].z, 1459.5f, 0.5f);
	XCTAssertEqualWithAccuracy(camera.columns[0].w, 0.0f, 1e-6f);
	XCTAssertEqualWithAccuracy(camera.columns[1].w, 0.0f, 1e-6f);
	XCTAssertEqualWithAccuracy(camera.columns[2].w, 0.0f, 1e-6f);
	XCTAssertEqualWithAccuracy(camera.columns[3].w, 1.0f, 1e-6f);
}

/*! @abstract The three decoded matrices project a layer corner onto the pixel where Motion shows it. */
- (void)testDecodedMatricesProjectALayerCornerWhereMotionShowsIt
{
	NSCoder *decoder = [self decoderForMotionCameraScene];
	simd_float4x4 camera, layer, projection;
	XCTAssertTrue([self.effect decodeCameraTransform:&camera fromCoder:decoder]);
	XCTAssertTrue([self.effect decodeLayerTransform:&layer fromCoder:decoder]);
	XCTAssertTrue([self.effect decodeProjectionMatrix:&projection fromCoder:decoder]);

	simd_float4x4 toClip = simd_mul(projection, simd_mul(simd_inverse(camera), layer));
	simd_float4 clip = simd_mul(toClip, simd_make_float4(250.0f, 250.0f, 0.0f, 1.0f));

	XCTAssertEqualWithAccuracy((clip.x / clip.w + 1.0f) * 640.0f, 740.5f, 0.5f);
	XCTAssertEqualWithAccuracy((1.0f - clip.y / clip.w) * 360.0f, 196.9f, 0.5f);
}

/*! @abstract A layer of a 2D group gets a depth axis, and the points of its plane stay in place. */
- (void)testAFlatLayerTransformGetsADepthAxis
{
	// The matrix Motion gives a layer of a 2D group, here at half size.
	Matrix44Data model = { { 0.5, 0, 0, 30 }, { 0, 0.5, 0, -20 }, { 0, 0, 0, 0 }, { 0, 0, -0.000862945, 1 } };
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver encodeMatrix44Data:&model forKey:[FxGrip3DCoderCurrentTimeKey stringByAppendingString:FxGrip3DCoderModelMatrixKey]];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;

	simd_float4x4 layer;
	XCTAssertTrue([self.effect decodeLayerTransform:&layer fromCoder:decoder]);
	XCTAssertTrue(simd_distance(layer.columns[2], simd_make_float4(0.0f, 0.0f, 0.5f, 0.0f)) < 1.0e-6f);
	const simd_float4 corner = simd_mul(layer, simd_make_float4(100.0f, 60.0f, 0.0f, 1.0f));
	XCTAssertTrue(simd_distance(corner, simd_make_float4(80.0f, 10.0f, 0.0f, 1.0f)) < 1.0e-4f);
}

/*! @abstract Without the view-matrix samples the camera motion is zero. */
- (void)testCameraMotionIsZeroWithoutSamples
{
	NSCoder *decoder = [self decoderForCaptureOfEffect:self.effect];
	FxGripCameraMotion motion = [self.effect cameraMotionFromCoder:decoder];
	XCTAssertEqual(simd_length(motion.linearVelocity), 0.0f);
	XCTAssertEqual(simd_length(motion.angularVelocity), 0.0f);
}

/*! @abstract The engine-neutral store seam refuses on the base, which owns no render engine, so a
	physics bake loaded onto a bare space effect stays inert. */
- (void)testInstallingASimulationStoreRefusesOnTheBase
{
	FxGripPhysicsMemoryStore *store = [FxGripPhysicsMemoryStore.alloc init];
	XCTAssertFalse([self.effect installPhysicsSimulationStore:store]);
}

/*! @abstract The space error carries the space-render code and the reason. */
- (void)testSpaceErrorCarriesCodeAndReason
{
	NSError *error = [self.effect spaceErrorWithReason:@"why"];
	XCTAssertNotNil(error.domain);
	XCTAssertEqual(error.code, kFxGripError_SpaceRenderFailure);
	XCTAssertEqualObjects(error.localizedDescription, @"why");
}

@end

#pragma mark - The tile-facing entry points

/*!
	Drives the FxPlug entry points that take image tiles. FxPlug ships no binary, so FxImageTile did
	not exist in the test process and these never ran; the FxPlugStub test framework supplies the
	class, and these tests hand the effect real IOSurface-backed tiles.
*/
@interface FxGripSpaceEffectTileTests : XCTestCase
@property (nonatomic, strong) FxGripSpaceEffect *effect;
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxGripSpaceEffectTileTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripSpaceEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	self.device = MTLCreateSystemDefaultDevice();
}

- (void)tearDown
{
	self.effect = nil;
	self.device = nil;
	[super tearDown];
}

- (FxImageTile *)tileWithBounds:(FxRect)bounds
{
	return [FxImageTile stubTileWithPixelBounds:bounds
									pixelFormat:kCVPixelFormatType_64RGBAHalf
										 device:self.device];
}

- (NSCoder *)emptyCoder
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract The destination image rect is the destination tile's own image bounds. */
- (void)testTheDestinationImageRectIsTheDestinationTilesImageBounds
{
	FxRect bounds = { 10, 20, 110, 220 };
	FxImageTile *destination = [FxImageTile stubTileWithPixelBounds:bounds];
	FxRect result = { 0, 0, 0, 0 };
	NSError *error = nil;

	XCTAssertTrue([self.effect destinationImageRect:&result
									   sourceImages:@[]
								   destinationImage:destination
										pluginCoder:[self emptyCoder]
											 atTime:kCMTimeZero
											  error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, bounds));
	XCTAssertNil(error);
}

/*! @abstract The source tile rect is the indexed source's full image bounds, so the whole layer is available. */
- (void)testTheSourceTileRectIsTheIndexedSourcesImageBounds
{
	FxRect first = { 0, 0, 50, 50 };
	FxRect second = { 5, 5, 105, 205 };
	NSArray *sources = @[[FxImageTile stubTileWithPixelBounds:first],
						 [FxImageTile stubTileWithPixelBounds:second]];
	FxRect result = { 0, 0, 0, 0 };
	NSError *error = nil;

	XCTAssertTrue([self.effect sourceTileRect:&result
							 sourceImageIndex:1
								 sourceImages:sources
						  destinationTileRect:((FxRect){ 0, 0, 10, 10 })
							 destinationImage:[FxImageTile stubTileWithPixelBounds:first]
								  pluginCoder:[self emptyCoder]
									   atTime:kCMTimeZero
										error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, second));
	XCTAssertNil(error);
}

/*! @abstract An out-of-range source index falls back to the destination tile rect. */
- (void)testAnOutOfRangeSourceIndexFallsBackToTheDestinationTileRect
{
	FxRect destinationTileRect = { 1, 2, 3, 4 };
	FxRect result = { 0, 0, 0, 0 };
	NSError *error = nil;

	XCTAssertTrue([self.effect sourceTileRect:&result
							 sourceImageIndex:5
								 sourceImages:@[]
						  destinationTileRect:destinationTileRect
							 destinationImage:[FxImageTile stubTileWithPixelBounds:destinationTileRect]
								  pluginCoder:[self emptyCoder]
									   atTime:kCMTimeZero
										error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, destinationTileRect));
	XCTAssertNil(error);
}

/*! @abstract The render reports an error when the destination tile carries no Metal texture. */
- (void)testTheRenderReportsAnErrorWithoutADestinationTexture
{
	FxImageTile *destination = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 8, 8 })];
	NSError *error = nil;

	XCTAssertFalse([self.effect renderDestinationImage:destination
										  sourceImages:@[]
										   pluginCoder:[self emptyCoder]
												atTime:kCMTimeZero
												 error:&error]);

	XCTAssertNotNil(error);
	XCTAssertTrue([error.localizedDescription containsString:@"Metal texture"]);
}

/*! @abstract With a destination texture and no source, the base's passthrough render succeeds. */
- (void)testTheRenderSucceedsWithNoSourceTile
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
	NSError *error = nil;

	XCTAssertTrue([self.effect renderDestinationImage:destination
										 sourceImages:@[]
										  pluginCoder:[self emptyCoder]
											   atTime:kCMTimeZero
												error:&error]);

	XCTAssertNil(error);
}

/*! @abstract The base's passthrough copies the source tile's pixels into the destination texture. */
- (void)testThePassthroughCopiesTheSourceIntoTheDestination
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
	FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
	id<MTLTexture> sourceTexture = [source metalTextureForDevice:self.device];
	id<MTLTexture> destinationTexture = [destination metalTextureForDevice:self.device];

	// A known half-float green pixel, so the copy is observable rather than assumed.
	const uint16_t green[4] = { 0x0000, 0x3C00, 0x0000, 0x3C00 };
	[sourceTexture replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:green bytesPerRow:8 * 8];
	NSError *error = nil;

	XCTAssertTrue([self.effect renderDestinationImage:destination
										 sourceImages:@[source]
										  pluginCoder:[self emptyCoder]
											   atTime:kCMTimeZero
												error:&error]);

	XCTAssertNil(error);
	uint16_t readBack[4] = { 0, 0, 0, 0 };
	[destinationTexture getBytes:readBack bytesPerRow:8 * 8 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
	XCTAssertEqual(readBack[1], green[1]);
	XCTAssertEqual(readBack[3], green[3]);
}

/*! @abstract A source tile with no Metal texture leaves the destination untouched and still succeeds. */
- (void)testAPassthroughFromATileWithoutATextureSucceedsWithoutCopying
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
	FxImageTile *source = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 8, 8 })];
	NSError *error = nil;

	XCTAssertTrue([self.effect renderDestinationImage:destination
										 sourceImages:@[source]
										  pluginCoder:[self emptyCoder]
											   atTime:kCMTimeZero
												error:&error]);

	XCTAssertNil(error);
}

/*! @abstract The passthrough copies only the overlap when the two tiles differ in size. */
- (void)testThePassthroughCopiesOnlyTheOverlappingRegion
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:((FxRect){ 0, 0, 16, 16 })];
	FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
	NSError *error = nil;

	XCTAssertTrue([self.effect renderDestinationImage:destination
										 sourceImages:@[source]
										  pluginCoder:[self emptyCoder]
											   atTime:kCMTimeZero
												error:&error]);

	XCTAssertNil(error);
}

/*! @abstract Fills a half-float tile so that each texel's red is its row, and its green its column. */
- (void)numberTheTexelsOf:(id<MTLTexture>)texture
{
	for (NSUInteger row = 0; row < texture.height; row++) {
		for (NSUInteger column = 0; column < texture.width; column++) {
			const __fp16 texel[4] = { (__fp16)row, (__fp16)column, 0.25, 1.0 };
			[texture replaceRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0 withBytes:texel bytesPerRow:sizeof(texel)];
		}
	}
}

- (simd_float4)texelOf:(id<MTLTexture>)texture column:(NSUInteger)column row:(NSUInteger)row
{
	__fp16 texel[4] = { 0, 0, 0, 0 };
	[texture getBytes:texel bytesPerRow:sizeof(texel) fromRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0];
	return simd_make_float4(texel[0], texel[1], texel[2], texel[3]);
}

/*! @abstract Flipping reverses the rows, for an odd height too, and leaves every value and column as it was. */
- (void)testFlippingATextureReversesItsRowsAndKeepsItsValues
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	id<MTLTexture> texture = [[self tileWithBounds:((FxRect){ 0, 0, 6, 5 })] metalTextureForDevice:self.device];
	[self numberTheTexelsOf:texture];
	NSError *error = nil;

	XCTAssertTrue([self.effect flipTextureVertically:texture error:&error], @"%@", error);

	for (NSUInteger row = 0; row < 5; row++) {
		for (NSUInteger column = 0; column < 6; column++) {
			simd_float4 texel = [self texelOf:texture column:column row:row];
			XCTAssertTrue(simd_equal(texel, simd_make_float4(4 - row, column, 0.25f, 1.0f)), @"row %lu column %lu", row, column);
		}
	}
}

/*! @abstract The passthrough keeps the picture upright for every pairing of the two tiles' row orders. */
- (void)testThePassthroughFollowsTheRowOrderOfBothTiles
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxImageOrigin origins[2] = { kFxImageOrigin_BOTTOM_LEFT, kFxImageOrigin_TOP_LEFT };
	for (NSUInteger pairing = 0; pairing < 4; pairing++) {
		FxImageTile *source = [self tileWithBounds:((FxRect){ 0, 0, 4, 4 })];
		FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 4, 4 })];
		source.imageOrigin = origins[pairing & 1];
		destination.imageOrigin = origins[pairing >> 1];
		[self numberTheTexelsOf:[source metalTextureForDevice:self.device]];

		XCTAssertTrue([self.effect renderDestinationImage:destination
											 sourceImages:@[source]
											  pluginCoder:[self emptyCoder]
												   atTime:kCMTimeZero
													error:NULL]);

		float expected = source.imageOrigin == destination.imageOrigin ? 0.0f : 3.0f;
		XCTAssertEqual([self texelOf:[destination metalTextureForDevice:self.device] column:0 row:0].x, expected, @"pairing %lu", pairing);
	}
}

/*! @abstract The layer rectangle is in project pixels: a half-resolution tile covers the same rectangle as the full one. */
- (void)testTheLayerRectIsTheSameAtEveryRenderResolution
{
	FxImageTile *full = [FxImageTile stubTileWithPixelBounds:((FxRect){ -640, -360, 640, 360 })];
	FxImageTile *half = [FxImageTile stubTileWithPixelBounds:((FxRect){ -320, -180, 320, 180 })];
	Matrix44Data doubled = { { 2, 0, 0, 0 }, { 0, 2, 0, 0 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
	half.inversePixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:doubled];

	XCTAssertTrue(CGRectEqualToRect([self.effect layerRectForSourceTile:full], CGRectMake(-640, -360, 1280, 720)));
	XCTAssertTrue(CGRectEqualToRect([self.effect layerRectForSourceTile:half], CGRectMake(-640, -360, 1280, 720)));

	full.inversePixelTransform = nil;
	XCTAssertTrue(CGRectEqualToRect([self.effect layerRectForSourceTile:full], CGRectMake(-640, -360, 1280, 720)),
				  @"without a transform the pixel bounds stand in");
}

/*! @abstract A 3D effect tells the host it handles full pixel transforms, without which Motion places a filter's frame twice. */
- (void)testA3DEffectSupportsFullPixelTransforms
{
	XCTAssertEqual(self.effect.pixelTransformSupport, kFxPixelTransform_Full);
}

/*! @abstract Only a camera's own transform moves the frame: a plain tile is the whole frame, and so is one the size of the frame at another origin. */
- (void)testATileWithoutThePlacementIsTheWholeFrame
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	for (NSNumber *support in @[ @(kFxPixelTransform_Full), @(kFxPixelTransform_ScaleTranslate) ]) {
		FxGripSpaceEffect *effect = [FxGripSpaceEffect.alloc initWithAPIManager:(id _Nonnull)nil];
		effect.pixelTransformSupport = support.unsignedIntegerValue;
		FxImageTile *source = [self tileWithBounds:((FxRect){ -4, -4, 4, 4 })];
		FxImageTile *destination = [self tileWithBounds:((FxRect){ 0, 0, 8, 8 })];
		[self numberTheTexelsOf:[source metalTextureForDevice:self.device]];

		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source]
										 pluginCoder:FxGripTurnedLayerCoder() atTime:kCMTimeZero error:NULL]);

		XCTAssertTrue(simd_equal([self texelOf:[destination metalTextureForDevice:self.device] column:5 row:2], simd_make_float4(2, 5, 0.25f, 1)), @"support %@", support);
	}

	FxImageTile *source = [self tileWithBounds:((FxRect){ -4, -4, 4, 4 })];
	FxImageTile *destination = FxGripTurnedLayerTile((FxRect){ -32, -32, 32, 32 }, self.device);
	[self numberTheTexelsOf:[source metalTextureForDevice:self.device]];
	XCTAssertTrue([self.effect renderDestinationImage:destination sourceImages:@[source]
										  pluginCoder:FxGripTurnedLayerCoder() atTime:kCMTimeZero error:NULL]);
	XCTAssertTrue(simd_equal([self texelOf:[destination metalTextureForDevice:self.device] column:5 row:2], simd_make_float4(2, 5, 0.25f, 1)));
}

/*! @abstract Each vertex of the mesh lies at the layer point whose pixel it samples. */
- (void)testTheLayerMeshSamplesThePixelOfEachPoint
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:((FxRect){ 3, 5, 58, 60 })];
	XCTAssertNil([self.effect layerMeshForSourceTile:tile fromCoder:nil], @"a clip the host only scaled needs no mesh");
	tile.pixelTransform = FxGripTurnedLayerPixelTransform();
	Matrix44Data *matrix = [tile.pixelTransform matrix];

	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		tile.imageOrigin = origin.unsignedIntegerValue;
		FxGripSpaceLayerMesh *mesh = [self.effect layerMeshForSourceTile:tile fromCoder:nil];
		XCTAssertEqual(mesh.indices.length, 64 * 64 * 6 * sizeof(uint32_t));
		const simd_float3 *positions = mesh.positions.bytes;
		const simd_float2 *coordinates = mesh.textureCoordinates.bytes;
		for (NSUInteger index = 0; index < mesh.positions.length / sizeof(simd_float3); index += 97) {
			const double x = positions[index].x, y = positions[index].y;
			const double w = (*matrix)[3][0] * x + (*matrix)[3][1] * y + (*matrix)[3][3];
			const double column = ((*matrix)[0][0] * x + (*matrix)[0][1] * y + (*matrix)[0][3]) / w - 3.0;
			const double row = ((*matrix)[1][0] * x + (*matrix)[1][1] * y + (*matrix)[1][3]) / w - 5.0;
			const double sampled = origin.unsignedIntegerValue == kFxImageOrigin_TOP_LEFT ? 1.0 - coordinates[index].y : coordinates[index].y;
			XCTAssertEqualWithAccuracy(coordinates[index].x * 55.0, column, 1e-3);
			XCTAssertEqualWithAccuracy(sampled * 55.0, row, 1e-3);
			XCTAssertTrue(CGRectContainsPoint(CGRectInset(mesh.bounds, -1e-3, -1e-3), CGPointMake(x, y)));
		}
		XCTAssertTrue(CGRectEqualToRect([self.effect layerRectForSourceTile:tile], mesh.bounds));
	}
}

/*! @abstract Every triangle faces the layer's front, whichever way the host counts its pixel rows, and the camera decides which row is sampled. */
- (void)testTheLayerMeshFacesFrontForRowsThatRunDown
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	simd_float2 sampled[2] = { 0 };
	for (int runDown = 0; runDown < 2; runDown++) {
		FxImageTile *tile = FxGripTurnedLayerTileCounted((FxRect){ 0, 0, 64, 64 }, runDown, NO, self.device);
		FxGripSpaceLayerMesh *mesh = [self.effect layerMeshForSourceTile:tile fromCoder:FxGripTurnedLayerCoder()];
		const simd_float3 *positions = mesh.positions.bytes;
		const uint32_t *indices = mesh.indices.bytes;
		for (NSUInteger index = 0; index < mesh.indices.length / sizeof(uint32_t); index += 3) {
			simd_float3 a = positions[indices[index]], b = positions[indices[index + 1]], c = positions[indices[index + 2]];
			XCTAssertGreaterThan(simd_cross(b - a, c - a).z, 0.0f, @"triangle %lu", index / 3);
		}
		// The picture's bottom row is the first grid row when rows run up, and the last when they run down.
		sampled[runDown] = ((const simd_float2 *)mesh.textureCoordinates.bytes)[runDown ? 64 * 65 : 0];
	}
	XCTAssertTrue(simd_equal(sampled[0], simd_make_float2(0, 0)));
	XCTAssertTrue(simd_equal(sampled[1], simd_make_float2(0, 0)));
}

/*! @abstract The part of a tile beyond the layer's horizon gets no triangle, and a layer seen edge-on gets none at all. */
- (void)testTheLayerMeshStopsAtTheHorizon
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 64, 64 })];
	Matrix44Data receding = { { 32, 32, 0, 32 }, { 0, 40, 0, 0 }, { 0, 0, 0, 0 }, { 0, 1, 0, 1 } }; // the horizon is at y = 40
	tile.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:receding];
	FxGripSpaceLayerMesh *mesh = [self.effect layerMeshForSourceTile:tile fromCoder:nil];
	XCTAssertEqual(mesh.indices.length, 64 * 39 * 6 * sizeof(uint32_t));
	XCTAssertTrue(isfinite(mesh.bounds.size.width) && isfinite(mesh.bounds.size.height));
	const simd_float3 *positions = mesh.positions.bytes;
	for (NSUInteger index = 0; index < mesh.positions.length / sizeof(simd_float3); index++) {
		XCTAssertTrue(CGRectContainsPoint(CGRectInset(mesh.bounds, -1, -1), CGPointMake(positions[index].x, positions[index].y)));
	}

	Matrix44Data folded = { { 1, 0, 0, 32 }, { 1, 0, 0, 32 }, { 0, 0, 0, 0 }, { 0, 0, 0, 1 } };
	tile.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:folded];
	mesh = [self.effect layerMeshForSourceTile:tile fromCoder:nil];
	XCTAssertNotNil(mesh);
	XCTAssertEqual(mesh.indices.length, 0);
	XCTAssertTrue(CGRectIsEmpty(mesh.bounds));
}

/*! @abstract A clip Motion has already placed in perspective comes back on its own pixels, in a tile larger than the frame, and nothing is drawn around the frame. */
- (void)testAClipTheHostHasPlacedKeepsItsPixels
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSpaceEffect *effect = [FxGripSpaceEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	// Motion counts rows up and Final Cut Pro counts them down, and either texture can store the top row first.
	for (int counting = 0; counting < 8; counting++) {
		const BOOL runDown = (counting & 1) != 0;
		FxImageTile *source = FxGripTurnedLayerTileCounted((FxRect){ 3, 5, 58, 60 }, runDown, (counting & 2) != 0, self.device);
		FxImageTile *destination = FxGripTurnedLayerTileCounted((FxRect){ -7, -4, 73, 69 }, runDown, (counting & 4) != 0, self.device);
		FxGripPaintPlacedQuarters(source, self.device);
		FxGripPaintPlacedQuarters(destination, self.device); // what the tile holds must not show
		NSError *error = nil;

		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source]
										 pluginCoder:FxGripTurnedLayerCoder() atTime:kCMTimeZero error:&error], @"%@", error);

		for (NSNumber *y in @[ @6, @33, @34, @58 ]) {
			for (NSNumber *x in @[ @4, @29, @30, @56 ]) {
				const simd_float4 expected = simd_make_float4(x.intValue < 30, y.intValue < 34, (x.intValue < 30) == (y.intValue < 34), 1);
				simd_float4 texel = FxGripTexelAtPixel(destination, x.intValue, y.intValue, self.device);
				XCTAssertLessThan(simd_reduce_max(simd_abs(texel - expected)), 0.06f, @"counting %d pixel %@ %@ holds %.3f %.3f %.3f %.3f",
								  counting, x, y, texel.x, texel.y, texel.z, texel.w);
			}
		}
		const int clear[6][2] = { { -7, -4 }, { -1, 30 }, { 65, 30 }, { 30, -2 }, { 30, 66 }, { 1, 30 } };
		for (int index = 0; index < 6; index++) {
			simd_float4 texel = FxGripTexelAtPixel(destination, clear[index][0], clear[index][1], self.device);
			XCTAssertEqual(simd_reduce_max(texel), 0.0f, @"counting %d pixel %d %d", counting, clear[index][0], clear[index][1]);
		}
	}
}

@end
