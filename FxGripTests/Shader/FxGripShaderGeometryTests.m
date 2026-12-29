/*!
	@file       FxGripShaderGeometryTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-25
	@header     FxGripShaderGeometryTests
	@abstract   Verifies the placements, draw areas, and pixel-unit points a shader's metadata declares.
	@discussion Introduced in FxGrip 0.1.0. The tests drive the effect's geometry callbacks and its render
	            with a plugin state that holds staged values, on tiles at full and at proxy resolution.
*/

#import <XCTest/XCTest.h>
#import "FxPlugStub.h"
#import <FxGrip/FxGripShaderEffect.h>
#import <FxGrip/FxGripShaderGenerator.h>
#import <FxGrip/FxGripKernelPipeline.h>
#import <FxGrip/FxGripRect.h>
#import "FxGripShaderTestSupport.h"
#import "FxGripKernelTestSupport.h"
#import "FxGripParameterClassTestSupport.h"

@interface FxGripShaderGeometryTestEffect : FxGripShaderEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, copy, nullable) NSString *stagedSource;
@end

@implementation FxGripShaderGeometryTestEffect

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = (NSNotificationCenter *)FxGripParamClassTestMakePriorityCenter();
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (NSString *)shaderSource
{
	return self.stagedSource;
}

@end

@interface FxGripShaderGeometryTestGenerator : FxGripShaderGenerator
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, copy, nullable) NSString *stagedSource;
@end

@implementation FxGripShaderGeometryTestGenerator

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = (NSNotificationCenter *)FxGripParamClassTestMakePriorityCenter();
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (NSString *)shaderSource
{
	return self.stagedSource;
}

@end

@interface FxGripShaderGeometryTests : XCTestCase
@end

@implementation FxGripShaderGeometryTests

static const simd_float4 kClear = { 0.0f, 0.0f, 0.0f, 0.0f };
static const simd_float4 kGray = { 0.25f, 0.25f, 0.25f, 1.0f };

/*! A tile that covers its whole image at a number of pixels per image-space unit. */
- (FxImageTile *)tileWithBounds:(FxRect)bounds scale:(double)scale fill:(simd_float4)fill parameter:(UInt32)parameterID
{
	FxImageTile *tile = FxGripShaderTestFloatTile(bounds, fill);
	tile.imagePixelBounds = bounds;
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:scale scaleY:scale translationX:0.0 translationY:0.0];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 / scale scaleY:1.0 / scale translationX:0.0 translationY:0.0];
	tile.parameterID = parameterID;
	return tile;
}

/*! A tile whose pixel y increases downward from the top of the image, as Motion and Final Cut Pro deliver the
	image of an image well. */
- (FxImageTile *)leftHandedTileWithBounds:(FxRect)bounds imageHeight:(SInt32)height fill:(simd_float4)fill parameter:(UInt32)parameterID
{
	FxImageTile *tile = [self tileWithBounds:bounds scale:1.0 fill:fill parameter:parameterID];
	tile.imagePixelBounds = (FxRect){ 0, 0, 16, height };
	tile.imageOrigin = kFxImageOrigin_TOP_LEFT;
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 scaleY:-1.0 translationX:0.0 translationY:height];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 scaleY:-1.0 translationX:0.0 translationY:height];
	return tile;
}

- (FxImageTile *)emptyTileWithParameter:(UInt32)parameterID
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:kFxRect_Empty];
	tile.imagePixelBounds = kFxRect_Empty;
	tile.parameterID = parameterID;
	return tile;
}

- (NSString *)placementSource
{
	return FxGripShaderTestSource(
		@"{ parameters: [ { id: 1, type: \"imageref\", name: \"Image\", key: \"overlay\" },"
		@"                { id: 2, type: \"point\", name: \"Location\", key: \"location\" },"
		@"                { id: 3, type: \"percent\", name: \"Scale\", key: \"scale\" } ],"
		@"  placements: [ { image: \"overlay\", position: \"location\", scale: \"scale\" } ] }",
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],\n"
		@"                                     texture2d<float> source [[texture(0)]],\n"
		@"                                     texture2d<float> overlay [[texture(1)]],\n"
		@"                                     constant FxGripShaderTile &tile [[buffer(1)]])\n"
		@"{\n"
		@"    constexpr sampler nearest(filter::nearest, address::clamp_to_zero);\n"
		@"    float4 over = overlay.sample(nearest, fxGripShaderTexCoord(tile, 1, in.imagePixel));\n"
		@"    return over + source.sample(nearest, in.texCoord) * (1.0 - over.a);\n"
		@"}\n");
}

- (NSString *)drawAreaSource
{
	return FxGripShaderTestSource(
		@"{ parameters: [ { id: 1, type: \"point\", name: \"A\", key: \"a\", pixelUnits: true },"
		@"                { id: 2, type: \"point\", name: \"B\", key: \"b\", pixelUnits: true },"
		@"                { id: 3, type: \"point\", name: \"C\", key: \"c\" },"
		@"                { id: 4, type: \"float\", name: \"R\", key: \"r\" } ],"
		@"  drawAreas: [ { corners: [ \"a\", \"b\" ] }, { center: \"c\", radius: \"r\" } ] }",
		@"struct Uniforms { float2 a; float2 b; };\n"
		@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return float4(u.a, u.b); }\n");
}

- (FxGripShaderGeometryTestEffect *)effectWithSource:(NSString *)source
{
	FxGripShaderGeometryTestEffect *effect = [[FxGripShaderGeometryTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = source;
	XCTAssertNotNil(effect.shaderMetadata, @"%@", effect.shaderMetadataError);
	return effect;
}

- (NSData *)stateWithValues:(NSDictionary<NSString *, NSArray<NSNumber *> *> *)components
{
	FxGripShaderValues *values = [FxGripShaderValues new];
	for (NSString *key in components) {
		[values setComponents:components[key] forKey:key];
	}
	return [self stateWithShaderValues:values];
}

- (NSData *)stateWithShaderValues:(FxGripShaderValues *)values
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	[archiver encodeObject:values forKey:kFxGripShaderValuesCoderKey];
	[archiver finishEncoding];
	return archiver.encodedData;
}

- (FxRect)destinationRectOfEffect:(FxGripTileableEffect *)effect values:(NSDictionary *)values
						  sources:(NSArray<FxImageTile *> *)sources destination:(FxImageTile *)destination
{
	FxRect rect = { 9, 9, 9, 9 };
	NSError *error = nil;
	XCTAssertTrue([effect destinationImageRect:&rect sourceImages:sources destinationImage:destination
								   pluginState:[self stateWithValues:values] atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
	return rect;
}

- (FxRect)sourceRectOfEffect:(FxGripTileableEffect *)effect index:(NSUInteger)index values:(NSDictionary *)values
					 sources:(NSArray<FxImageTile *> *)sources destination:(FxImageTile *)destination tile:(FxRect)tile
{
	FxRect rect = { 9, 9, 9, 9 };
	NSError *error = nil;
	XCTAssertTrue([effect sourceTileRect:&rect sourceImageIndex:index sourceImages:sources destinationTileRect:tile destinationImage:destination
							 pluginState:[self stateWithValues:values] atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
	return rect;
}

- (void)renderEffect:(FxGripTileableEffect *)effect values:(NSDictionary *)values
			 sources:(NSArray<FxImageTile *> *)sources destination:(FxImageTile *)destination
{
	NSError *error = nil;
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:sources pluginState:[self stateWithValues:values]
										  atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
}

- (void)assertRect:(FxRect)rect equals:(FxRect)expected
{
	XCTAssertTrue(FxGripRectEqualToRect(rect, expected), @"got {%d,%d,%d,%d}, expected {%d,%d,%d,%d}",
				  rect.left, rect.bottom, rect.right, rect.top, expected.left, expected.bottom, expected.right, expected.top);
}

/*! The pixel whose lower-left corner is at (x, y) of a bottom-left tile. */
- (simd_float4)pixelOfTile:(FxImageTile *)tile x:(SInt32)x y:(SInt32)y
{
	return FxGripShaderTestPixel(tile, (NSUInteger)(x - tile.tilePixelBounds.left), (NSUInteger)(y - tile.tilePixelBounds.bottom));
}

#pragma mark Placements

/*! @abstract The output covers the source and the placed image, at full and at half resolution. */
- (void)testTheOutputCoversAPlacedImage
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self placementSource]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *overlay = [self tileWithBounds:(FxRect){ 0, 0, 32, 16 } scale:2.0 fill:kGray parameter:1];
	NSArray *sources = @[ source, overlay ];
	NSDictionary *values = @{ @"location": @[ @1.0, @0.5 ], @"scale": @[ @0.5 ] };

	// The overlay is 16 by 8 in image space, so at half scale it covers (12, 6) through (20, 10).
	FxImageTile *full = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];
	[self assertRect:[self destinationRectOfEffect:effect values:values sources:sources destination:full] equals:(FxRect){ 0, 0, 20, 16 }];
	FxImageTile *half = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:0.5 fill:kClear parameter:0];
	[self assertRect:[self destinationRectOfEffect:effect values:values sources:sources destination:half] equals:(FxRect){ 0, 0, 10, 8 }];
}

/*! @abstract A placed image with no scale, no value, or no image leaves the output at the source. */
- (void)testAnImageThatIsNotShownAddsNothing
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self placementSource]];
	FxRect bounds = { 0, 0, 16, 16 };
	FxImageTile *source = [self tileWithBounds:bounds scale:1.0 fill:kGray parameter:0];
	FxImageTile *overlay = [self tileWithBounds:(FxRect){ 0, 0, 64, 64 } scale:1.0 fill:simd_make_float4(1.0f, 0.0f, 0.0f, 1.0f) parameter:1];
	NSArray *shown = @[ source, overlay ], *unset = @[ source, [self emptyTileWithParameter:1] ];
	NSDictionary *hidden = @{ @"location": @[ @0.5, @0.5 ], @"scale": @[ @0.0 ] };
	NSDictionary *visible = @{ @"location": @[ @0.5, @0.5 ], @"scale": @[ @1.0 ] };

	for (NSArray *arguments in @[ @[ shown, hidden ], @[ shown, @{} ], @[ unset, visible ] ]) {
		FxImageTile *destination = [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];
		[self assertRect:[self destinationRectOfEffect:effect values:arguments[1] sources:arguments[0] destination:destination] equals:bounds];
		[self assertRect:[self sourceRectOfEffect:effect index:1 values:arguments[1] sources:arguments[0] destination:destination tile:bounds] equals:kFxRect_Empty];
		[self renderEffect:effect values:arguments[1] sources:arguments[0] destination:destination];
		XCTAssertTrue(simd_all([self pixelOfTile:destination x:8 y:8] == kGray));
	}
}

/*! @abstract A destination tile needs the part of the placed image it shows, with the reach of the cubic filter around it. */
- (void)testAPlacedImageLoadsTheRegionATileShows
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self placementSource]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *overlay = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:1];
	NSArray *sources = @[ source, overlay ];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];
	// At half scale the overlay covers (4, 4) through (12, 12).
	NSDictionary *values = @{ @"location": @[ @0.5, @0.5 ], @"scale": @[ @0.5 ] };

	[self assertRect:[self sourceRectOfEffect:effect index:1 values:values sources:sources destination:destination tile:(FxRect){ 0, 0, 16, 16 }]
			  equals:(FxRect){ 0, 0, 16, 16 }];
	[self assertRect:[self sourceRectOfEffect:effect index:1 values:values sources:sources destination:destination tile:(FxRect){ 6, 0, 8, 16 }]
			  equals:(FxRect){ 2, 0, 10, 16 }];
	// The filter reaches the edge of the image from beside it, and no farther.
	[self assertRect:[self sourceRectOfEffect:effect index:1 values:values sources:sources destination:destination tile:(FxRect){ 0, 0, 4, 16 }]
			  equals:(FxRect){ 0, 0, 2, 16 }];
	[self assertRect:[self sourceRectOfEffect:effect index:1 values:values sources:sources destination:destination tile:(FxRect){ 0, 0, 3, 16 }]
			  equals:kFxRect_Empty];
	[self assertRect:[self sourceRectOfEffect:effect index:0 values:values sources:sources destination:destination tile:(FxRect){ 6, 0, 8, 16 }]
			  equals:(FxRect){ 6, 0, 8, 16 }];
}

/*! @abstract The texture coordinate of a placed image leads to the image where the output shows it. */
- (void)testAPlacedImageRendersAtItsPosition
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self placementSource]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *overlay = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:1];
	FxGripShaderTestFillTile(overlay, ^simd_float4(NSUInteger column, NSUInteger row) {
		return simd_make_float4((float)column / 16.0f, (float)row / 16.0f, 0.0f, 1.0f);
	});
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];

	// Centered at (4, 8) at half scale, the overlay covers (0, 4) through (8, 12).
	[self renderEffect:effect values:@{ @"location": @[ @0.25, @0.5 ], @"scale": @[ @0.5 ] } sources:@[ source, overlay ] destination:destination];

	XCTAssertTrue(simd_all([self pixelOfTile:destination x:8 y:8] == kGray));
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:2 y:3] == kGray));
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:2 y:12] == kGray));
	simd_float4 pixel = [self pixelOfTile:destination x:2 y:4];
	XCTAssertEqualWithAccuracy(pixel.x, 5.0f / 16.0f, 1.0f / 16.0f + 1e-6f);
	XCTAssertEqualWithAccuracy(pixel.y, 1.0f / 16.0f, 1.0f / 16.0f + 1e-6f);
	XCTAssertEqual(pixel.w, 1.0f);
}

/*! @abstract A kernel reads a placed image through gripTexCoord and a pixel-unit point through its values. */
- (void)testAKernelReadsPlacementsAndPoints
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSError *error = nil;
	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithSource:FxGripShaderTestSource(
		@"{ parameters: [ { id: 13, type: \"imageref\", name: \"Mask\", key: \"mask\" } ],"
		@"  values: [ { key: \"MODE\", type: \"integer\", constant: true }, { key: \"at\", type: \"point\" },"
		@"            { key: \"center\", type: \"point\", pixelUnits: true } ],"
		@"  placements: [ { image: \"mask\", position: \"at\" } ] }", @"") error:&error];
	XCTAssertNotNil(metadata, @"%@", error);
	FxGripKernelPipeline *pipeline = FxGripKernelTestPipeline(@"GripInspect", nil, nil, metadata);
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *mask = [self tileWithBounds:(FxRect){ 0, 0, 4, 4 } scale:1.0 fill:simd_make_float4(1.0f, 0.5f, 0.0f, 1.0f) parameter:13];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];
	FxGripShaderValues *values = [FxGripShaderValues new];
	[values setComponents:@[ @0.5, @0.25 ] forKey:@"at"];
	[values setComponents:@[ @0.5, @0.25 ] forKey:@"center"];

	NSArray *sources = @[ source, mask ];
	for (NSNumber *mode in @[ @6, @4 ]) {
		[values setComponents:@[ mode ] forKey:@"MODE"];
		XCTAssertTrue([pipeline renderDestinationImage:destination sourceImages:sources values:values hostPrimaries:kFxColorPrimaries_Rec709
											 colorInfo:kFxImageColorInfo_RGB_LINEAR error:&error], @"%@", error);
		simd_float4 inside = [self pixelOfTile:destination x:8 y:4];
		if (mode.integerValue == 6) {
			XCTAssertEqualWithAccuracy(inside.x, 1.0f, 1e-6f);
			XCTAssertEqualWithAccuracy(inside.y, 0.5f, 1e-6f);
		} else {
			XCTAssertEqualWithAccuracy(inside.x, 8.0f, 1e-6f);
			XCTAssertEqualWithAccuracy(inside.y, 4.0f, 1e-6f);
		}
	}
}

/*! @abstract A left-handed image shows upright in a destination of either handedness, whole and cut by a tile. */
- (void)testALeftHandedImageIsPlacedUpright
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self placementSource]];
	NSDictionary *values = @{ @"location": @[ @0.5, @0.5 ], @"scale": @[ @0.5 ] };
	for (NSNumber *leftHanded in @[ @NO, @YES ]) {
		BOOL mirrored = leftHanded.boolValue;
		FxRect full = { 0, 0, 16, 16 };
		// The part of the output from y 8 to 12, in each kind of pixel coordinates.
		FxRect part = mirrored ? (FxRect){ 0, 4, 16, 8 } : (FxRect){ 0, 8, 16, 12 };
		for (NSValue *box in @[ [NSValue valueWithBytes:&full objCType:@encode(FxRect)], [NSValue valueWithBytes:&part objCType:@encode(FxRect)] ]) {
			FxRect bounds;
			[box getValue:&bounds size:sizeof(bounds)];
			FxImageTile *source = mirrored ? [self leftHandedTileWithBounds:full imageHeight:16 fill:kGray parameter:0]
				: [self tileWithBounds:full scale:1.0 fill:kGray parameter:0];
			FxImageTile *destination = mirrored ? [self leftHandedTileWithBounds:bounds imageHeight:16 fill:kClear parameter:0]
				: [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];
			destination.imagePixelBounds = full;
			FxImageTile *whole = [self leftHandedTileWithBounds:full imageHeight:16 fill:kClear parameter:1];
			FxRect needed = [self sourceRectOfEffect:effect index:1 values:values sources:@[ source, whole ] destination:destination tile:bounds];
			FxImageTile *overlay = [self leftHandedTileWithBounds:needed imageHeight:16 fill:kClear parameter:1];
			// Green holds the image-space y of each row; the first row is the top one.
			FxGripShaderTestFillTile(overlay, ^simd_float4(NSUInteger column, NSUInteger row) {
				return simd_make_float4(0.0f, (float)(16 - needed.bottom - (SInt32)row) - 0.5f, 0.0f, 1.0f);
			});

			[self renderEffect:effect values:values sources:@[ source, overlay ] destination:destination];

			// The overlay covers (4, 4) through (12, 12) at half size.
			for (SInt32 y = 8; y < 12; y++) {
				simd_float4 pixel = [self pixelOfTile:destination x:6 y:(mirrored ? 15 - y : y)];
				XCTAssertEqualWithAccuracy(pixel.y, (float)(2 * (y - 4)) + 1.0f, 0.51f, @"y %d, mirrored %d", y, mirrored);
				XCTAssertTrue(simd_all([self pixelOfTile:destination x:2 y:(mirrored ? 15 - y : y)] == kGray));
			}
		}
	}
}

#pragma mark Draw areas

- (NSDictionary *)drawAreaValues
{
	// On a 16 by 16 image: a rectangle from (2, 4) to (6, 10), and a circle that covers (10, 6) through (14, 10).
	return @{ @"a": @[ @0.375, @0.25 ], @"b": @[ @0.125, @0.625 ], @"c": @[ @0.75, @0.5 ], @"r": @[ @2.0 ] };
}

/*! @abstract The shader draws inside the bounds of the draw areas, and the source shows around them. */
- (void)testTheShaderDrawsInsideTheDrawAreas
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self drawAreaSource]];
	FxRect bounds = { 0, 0, 16, 16 };
	FxImageTile *source = [self tileWithBounds:bounds scale:1.0 fill:kGray parameter:0];

	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		FxImageTile *destination = [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];
		destination.imageOrigin = origin.unsignedIntegerValue;
		[self renderEffect:effect values:[self drawAreaValues] sources:@[ source ] destination:destination];

		simd_float4 drawn = simd_make_float4(6.0f, 4.0f, 2.0f, 10.0f);
		BOOL topLeft = origin.unsignedIntegerValue == kFxImageOrigin_TOP_LEFT;
		for (SInt32 y = 0; y < 16; y++) {
			for (SInt32 x = 0; x < 16; x++) {
				BOOL inside = x >= 2 && x < 14 && y >= 4 && y < 10;
				simd_float4 pixel = [self pixelOfTile:destination x:x y:(topLeft ? 15 - y : y)];
				XCTAssertTrue(simd_all(pixel == (inside ? drawn : kGray)), @"(%d, %d) with origin %@", x, y, origin);
			}
		}
	}
}

/*! @abstract Points and draw areas stay upright in a left-handed image, whole and in a tile. */
- (void)testDrawAreasStayUprightInALeftHandedImage
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self drawAreaSource]];
	FxImageTile *source = [self leftHandedTileWithBounds:(FxRect){ 0, 0, 16, 16 } imageHeight:16 fill:kGray parameter:0];
	simd_float4 drawn = simd_make_float4(6.0f, 4.0f, 2.0f, 10.0f);
	FxImageTile *whole = [self leftHandedTileWithBounds:(FxRect){ 0, 0, 16, 16 } imageHeight:16 fill:kClear parameter:0];
	FxImageTile *part = [self leftHandedTileWithBounds:(FxRect){ 0, 4, 16, 9 } imageHeight:16 fill:kClear parameter:0];
	for (FxImageTile *destination in @[ whole, part ]) {
		[self renderEffect:effect values:[self drawAreaValues] sources:@[ source ] destination:destination];

		for (SInt32 row = destination.tilePixelBounds.bottom; row < destination.tilePixelBounds.top; row++) {
			SInt32 y = 15 - row;
			for (SInt32 x = 0; x < 16; x++) {
				BOOL inside = x >= 2 && x < 14 && y >= 4 && y < 10;
				XCTAssertTrue(simd_all([self pixelOfTile:destination x:x y:row] == (inside ? drawn : kGray)), @"(%d, %d)", x, y);
			}
		}
	}
}

/*! @abstract A tile that starts inside the draw bounds, or beside them, draws its own part. */
- (void)testATileDrawsItsPartOfTheDrawAreas
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self drawAreaSource]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *crossing = [self tileWithBounds:(FxRect){ 8, 8, 16, 16 } scale:1.0 fill:kClear parameter:0];
	FxImageTile *beside = [self tileWithBounds:(FxRect){ 0, 12, 16, 16 } scale:1.0 fill:kClear parameter:0];

	[self renderEffect:effect values:[self drawAreaValues] sources:@[ source ] destination:crossing];
	[self renderEffect:effect values:[self drawAreaValues] sources:@[ source ] destination:beside];

	XCTAssertEqual([self pixelOfTile:crossing x:13 y:9].x, 6.0f);
	XCTAssertTrue(simd_all([self pixelOfTile:crossing x:14 y:9] == kGray));
	XCTAssertTrue(simd_all([self pixelOfTile:crossing x:13 y:10] == kGray));
	XCTAssertTrue(simd_all([self pixelOfTile:beside x:4 y:12] == kGray));
}

/*! @abstract The output grows to hold a draw area past the edge of the source. */
- (void)testTheOutputCoversTheDrawAreas
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self drawAreaSource]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:0.5 fill:kClear parameter:0];
	NSDictionary *values = @{ @"a": @[ @-0.25, @0.0 ], @"b": @[ @0.5, @0.5 ], @"c": @[ @1.0, @1.0 ], @"r": @[ @4.0 ] };

	[self assertRect:[self destinationRectOfEffect:effect values:values sources:@[ source ] destination:destination] equals:(FxRect){ -2, 0, 10, 10 }];
	[self assertRect:[self destinationRectOfEffect:effect values:@{} sources:@[ source ] destination:destination] equals:(FxRect){ 0, 0, 8, 8 }];
}

/*! @abstract The source around a draw area survives a primaries conversion. */
- (void)testTheBackgroundConvertsWithTheShader
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSString *source = [[self drawAreaSource] stringByReplacingOccurrencesOfString:@"{ parameters:"
																		withString:@"{ colorSpace: { primaries: \"rec2020\" }, parameters:"];
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:source];
	FxRect bounds = { 0, 0, 16, 16 };
	simd_float4 color = simd_make_float4(0.75f, 0.25f, 0.125f, 1.0f);
	FxImageTile *tile = [self tileWithBounds:bounds scale:1.0 fill:color parameter:0];
	FxImageTile *destination = [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];

	[self renderEffect:effect values:[self drawAreaValues] sources:@[ tile ] destination:destination];

	simd_float4 difference = simd_abs([self pixelOfTile:destination x:0 y:0] - color);
	XCTAssertLessThan(simd_reduce_max(difference), 1e-5f);
}

/*! @abstract A generator draws inside its draw areas on a transparent frame, with points as fractions of the frame. */
- (void)testAGeneratorDrawsItsAreasOnATransparentFrame
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestGenerator *generator = [[FxGripShaderGeometryTestGenerator alloc] initWithAPIManager:(id _Nonnull)nil];
	generator.stagedSource = [self drawAreaSource];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];

	[self renderEffect:generator values:[self drawAreaValues] sources:@[] destination:destination];

	XCTAssertTrue(simd_all([self pixelOfTile:destination x:1 y:4] == kClear));
	XCTAssertEqual([self pixelOfTile:destination x:2 y:4].x, 6.0f);
}

#pragma mark Points

/*! @abstract A pixel-unit point follows the source image's origin and the destination's resolution. */
- (void)testAPixelUnitPointIsADestinationPixel
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:FxGripShaderTestSource(
		@"{ values: [ { key: \"at\", type: \"point\", pixelUnits: true }, { key: \"raw\", type: \"point\" } ] }",
		@"struct Uniforms { float2 at; float2 raw; };\n"
		@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return float4(u.at, u.raw); }\n")];
	FxImageTile *source = [self tileWithBounds:(FxRect){ -8, 4, 8, 12 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 4, 4 } scale:0.5 fill:kClear parameter:0];

	[self renderEffect:effect values:@{ @"at": @[ @0.75, @0.5 ], @"raw": @[ @0.75, @0.5 ] } sources:@[ source ] destination:destination];

	// Three quarters across the image from -8 through 8 is 4, and half way from 4 through 12 is 8, at half resolution.
	simd_float4 expected = simd_make_float4(2.0f, 4.0f, 0.75f, 0.5f);
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:1 y:1] == expected));
}

#pragma mark Margin, border, and output

- (NSString *)passSourceWithBody:(NSString *)body
{
	return FxGripShaderTestSource(body,
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]], texture2d<float> source [[texture(0)]])\n"
		@"{\n"
		@"    constexpr sampler nearest(filter::nearest, address::clamp_to_zero);\n"
		@"    return source.sample(nearest, in.texCoord);\n"
		@"}\n");
}

/*! @abstract The margin widens a source tile at the source's own scale, and the answer stays inside the image. */
- (void)testTheMarginWidensTheSourceTiles
{
	FxGripShaderGeometryTestEffect *fixed = [self effectWithSource:[self passSourceWithBody:@"{ margin: 2.5 }"]];
	FxGripShaderGeometryTestEffect *keyed = [self effectWithSource:[self passSourceWithBody:
		@"{ margin: \"radius\", parameters: [ { id: 1, type: \"float\", name: \"Radius\", key: \"radius\" } ] }"]];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 32, 32 } scale:1.0 fill:kClear parameter:0];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 32, 32 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *fine = [self tileWithBounds:(FxRect){ 0, 0, 64, 64 } scale:2.0 fill:kGray parameter:0];
	FxRect tile = { 8, 8, 16, 32 };

	[self assertRect:[self sourceRectOfEffect:fixed index:0 values:@{} sources:@[ source ] destination:destination tile:tile] equals:(FxRect){ 5, 5, 19, 32 }];
	[self assertRect:[self sourceRectOfEffect:fixed index:0 values:@{} sources:@[ fine ] destination:destination tile:tile] equals:(FxRect){ 11, 11, 37, 64 }];
	[self assertRect:[self sourceRectOfEffect:keyed index:0 values:@{ @"radius": @[ @4 ] } sources:@[ source ] destination:destination tile:tile]
			  equals:(FxRect){ 4, 4, 20, 32 }];
	for (NSNumber *nothing in @[ @0, @-3, @(NAN) ]) {
		[self assertRect:[self sourceRectOfEffect:keyed index:0 values:@{ @"radius": @[ nothing ] } sources:@[ source ] destination:destination tile:tile] equals:tile];
	}
	[self assertRect:[self destinationRectOfEffect:fixed values:@{} sources:@[ source ] destination:destination] equals:(FxRect){ 0, 0, 32, 32 }];
}

/*! @abstract The output grows by the border at the resolution of the output. */
- (void)testTheOutputGrowsByABorder
{
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self passSourceWithBody:@"{ grow: 3 }"]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *full = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];
	FxImageTile *half = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:0.5 fill:kClear parameter:0];

	[self assertRect:[self destinationRectOfEffect:effect values:@{} sources:@[ source ] destination:full] equals:(FxRect){ -3, -3, 19, 19 }];
	[self assertRect:[self destinationRectOfEffect:effect values:@{} sources:@[ source ] destination:half] equals:(FxRect){ -2, -2, 10, 10 }];
	[self assertRect:[self sourceRectOfEffect:effect index:0 values:@{} sources:@[ source ] destination:full tile:(FxRect){ -3, -3, 19, 19 }]
			  equals:(FxRect){ 0, 0, 16, 16 }];
}

/*! @abstract A larger image in a well leaves the output at the clip, and so does a placement that does not grow it. */
- (void)testAWellCanLeaveTheOutputAlone
{
	NSString *well = @"parameters: [ { id: 1, type: \"imageref\", name: \"Well\", key: \"well\" }, { id: 2, type: \"point\", name: \"At\", key: \"at\" } ]";
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *large = [self tileWithBounds:(FxRect){ 0, 0, 64, 64 } scale:1.0 fill:kGray parameter:1];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kClear parameter:0];
	NSDictionary *values = @{ @"at": @[ @0.5, @0.5 ] };
	NSDictionary<NSString *, NSValue *> *expected = @{
		@"{ %@ }": [NSValue valueWithBytes:&(FxRect){ 0, 0, 64, 64 } objCType:@encode(FxRect)],
		@"{ %@, output: \"clip\" }": [NSValue valueWithBytes:&(FxRect){ 0, 0, 16, 16 } objCType:@encode(FxRect)],
		@"{ %@, output: \"clip\", placements: [ { image: \"well\", position: \"at\" } ] }": [NSValue valueWithBytes:&(FxRect){ -24, -24, 40, 40 } objCType:@encode(FxRect)],
		@"{ %@, placements: [ { image: \"well\", position: \"at\", grows: false } ] }": [NSValue valueWithBytes:&(FxRect){ 0, 0, 16, 16 } objCType:@encode(FxRect)],
	};
	for (NSString *body in expected) {
		FxRect rect;
		[expected[body] getValue:&rect size:sizeof(rect)];
		FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self passSourceWithBody:[body stringByReplacingOccurrencesOfString:@"%@" withString:well]]];
		[self assertRect:[self destinationRectOfEffect:effect values:values sources:@[ source, large ] destination:destination] equals:rect];
	}
}

#pragma mark Placement of the source

/*! @abstract The source moves, turns, and scales about its anchor, and the output and its tiles follow. */
- (void)testTheSourceIsPlaced
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self passSourceWithBody:
		@"{ values: [ { key: \"center\", type: \"point\" }, { key: \"move\", type: \"point\" }, { key: \"turn\", type: \"angle\" },"
		@"  { key: \"size\", type: \"point\" }, { key: \"slant\", type: \"point\" } ],"
		@"  placements: [ { image: \"source\", position: \"center\", anchor: \"center\", translation: \"move\", rotation: \"turn\", scale: \"size\", skew: \"slant\" } ] }"]];
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 8 } scale:1.0 fill:kGray parameter:0];
	FxGripShaderTestFillTile(source, ^simd_float4(NSUInteger column, NSUInteger row) {
		return simd_make_float4((float)column, (float)row, 0.0f, 1.0f);
	});
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 16, 8 } scale:1.0 fill:kClear parameter:0];
	// A quarter turn counterclockwise about the lower-left corner, then 8 to the right: (x, y) shows at (8 - y, x).
	NSDictionary *turned = @{ @"center": @[ @0, @0 ], @"move": @[ @8, @0 ], @"turn": @[ @(M_PI_2) ], @"size": @[ @1, @1 ], @"slant": @[ @0, @0 ] };
	FxRect rect = [self destinationRectOfEffect:effect values:turned sources:@[ source ] destination:destination];
	XCTAssertTrue(rect.left <= 0 && rect.right >= 8 && rect.bottom <= 0 && rect.top >= 16 && rect.right <= 9 && rect.top <= 17);
	[self renderEffect:effect values:turned sources:@[ source ] destination:destination];
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:5 y:3] == simd_make_float4(3.0f, 2.0f, 0.0f, 1.0f)));
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:12 y:3] == kClear));

	// Mirrored along x about the center.
	NSDictionary *mirrored = @{ @"center": @[ @0.5, @0.5 ], @"move": @[ @0, @0 ], @"turn": @[ @0 ], @"size": @[ @-1, @1 ], @"slant": @[ @0, @0 ] };
	[self assertRect:[self destinationRectOfEffect:effect values:mirrored sources:@[ source ] destination:destination] equals:(FxRect){ 0, 0, 16, 8 }];
	[self assertRect:[self sourceRectOfEffect:effect index:0 values:mirrored sources:@[ source ] destination:destination tile:(FxRect){ 0, 0, 4, 8 }]
			  equals:(FxRect){ 10, 0, 16, 8 }];
	[self renderEffect:effect values:mirrored sources:@[ source ] destination:destination];
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:1 y:3] == simd_make_float4(14.0f, 3.0f, 0.0f, 1.0f)));

	// A skew of 1 along x moves each point right by its height: (x, y) shows at (x + y, y).
	NSDictionary *skewed = @{ @"center": @[ @0, @0 ], @"move": @[ @0, @0 ], @"turn": @[ @0 ], @"size": @[ @1, @1 ], @"slant": @[ @1, @0 ] };
	[self assertRect:[self destinationRectOfEffect:effect values:skewed sources:@[ source ] destination:destination] equals:(FxRect){ 0, 0, 24, 8 }];
	// A scale of 0, or no values at all, shows nothing.
	NSDictionary *flat = @{ @"center": @[ @0, @0 ], @"move": @[ @0, @0 ], @"turn": @[ @0 ], @"size": @[ @0, @1 ], @"slant": @[ @0, @0 ] };
	for (NSDictionary *values in @[ flat, @{} ]) {
		[self assertRect:[self destinationRectOfEffect:effect values:values sources:@[ source ] destination:destination] equals:kFxRect_Empty];
	}
}

/*! The part of a tile a host would deliver for a rectangle, with the whole image as its image. */
- (FxImageTile *)partOfTile:(FxImageTile *)whole rect:(FxRect)rect
{
	if (FxGripRectIsEmpty(rect)) {
		FxImageTile *nothing = [FxImageTile stubTileWithPixelBounds:kFxRect_Empty];
		nothing.imagePixelBounds = whole.imagePixelBounds;
		nothing.pixelTransform = whole.pixelTransform;
		nothing.inversePixelTransform = whole.inversePixelTransform;
		return nothing;
	}
	FxImageTile *part = [self tileWithBounds:rect scale:1.0 fill:kClear parameter:whole.parameterID];
	part.imagePixelBounds = whole.imagePixelBounds;
	part.pixelTransform = whole.pixelTransform;
	part.inversePixelTransform = whole.inversePixelTransform;
	FxGripShaderTestFillTile(part, ^simd_float4(NSUInteger column, NSUInteger row) {
		SInt32 x = rect.left + (SInt32)column, y = rect.bottom + (SInt32)row;
		FxRect all = whole.imagePixelBounds;
		BOOL inside = x >= all.left && x < all.right && y >= all.bottom && y < all.top;
		return inside ? [self pixelOfTile:whole x:x y:y] : kClear;
	});
	return part;
}

/*! Renders an effect whole and in tiles of 8 by 8, and gives the largest difference of a component. */
- (float)largestTileDifferenceOfEffect:(FxGripTileableEffect *)effect values:(NSDictionary *)values source:(FxImageTile *)source output:(FxRect)output scale:(double)scale
{
	FxImageTile *whole = [self tileWithBounds:output scale:scale fill:kClear parameter:0];
	[self renderEffect:effect values:values sources:@[ source ] destination:whole];
	float largest = 0.0f;
	for (SInt32 bottom = output.bottom; bottom < output.top; bottom += 8) {
		for (SInt32 left = output.left; left < output.right; left += 8) {
			FxRect rect = { left, bottom, MIN(left + 8, output.right), MIN(bottom + 8, output.top) };
			FxImageTile *tile = [self tileWithBounds:rect scale:scale fill:kClear parameter:0];
			tile.imagePixelBounds = output;
			FxRect needed = [self sourceRectOfEffect:effect index:0 values:values sources:@[ source ] destination:tile tile:rect];
			[self renderEffect:effect values:values sources:@[ [self partOfTile:source rect:needed] ] destination:tile];
			for (SInt32 y = rect.bottom; y < rect.top; y++) {
				for (SInt32 x = rect.left; x < rect.right; x++) {
					largest = MAX(largest, simd_reduce_max(simd_abs([self pixelOfTile:tile x:x y:y] - [self pixelOfTile:whole x:x y:y])));
				}
			}
		}
	}
	return largest;
}

/*! A source with a different color in each pixel. */
- (FxImageTile *)noisyTileWithBounds:(FxRect)bounds scale:(double)scale
{
	FxImageTile *source = [self tileWithBounds:bounds scale:scale fill:kClear parameter:0];
	FxGripShaderTestFillTile(source, ^simd_float4(NSUInteger column, NSUInteger row) {
		return simd_make_float4((column * 7 + row * 3) % 5 / 5.0f, (column * 3 + row * 11) % 7 / 7.0f, (column + row) % 2, 1.0f);
	});
	return source;
}

/*! @abstract A placed source the shader reads with the cubic filter renders the same in tiles as whole. */
- (void)testACubicReadOfAPlacedSourceHasNoSeams
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:FxGripShaderTestSource(
		@"{ values: [ { key: \"center\", type: \"point\" }, { key: \"turn\", type: \"angle\" }, { key: \"size\", type: \"float\" } ],"
		@"  placements: [ { image: \"source\", position: \"center\", rotation: \"turn\", scale: \"size\" } ] }",
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]], texture2d<float> source [[texture(0)]])\n"
		@"{\n"
		@"    return fxGripShaderSampleCubic(source, in.texCoord);\n"
		@"}\n")];
	FxImageTile *source = [self noisyTileWithBounds:(FxRect){ 0, 0, 32, 32 } scale:1.0];
	for (NSArray<NSNumber *> *place in @[ @[ @0.4, @3.0 ], @[ @0.4, @0.6 ], @[ @0.0, @1.0 ] ]) {
		NSDictionary *values = @{ @"center": @[ @0.51, @0.47 ], @"turn": @[ place[0] ], @"size": @[ place[1] ] };
		float largest = [self largestTileDifferenceOfEffect:effect values:values source:source output:(FxRect){ -24, -24, 56, 56 } scale:1.0];
		XCTAssertLessThan(largest, 1e-4f, @"turned by %@, scaled by %@", place[0], place[1]);
	}
}

/*! @abstract A margin in pixels keeps the reach of a filter on a proxy, where one in image space shrinks with the scale. */
- (void)testAMarginInPixelsHoldsAtEveryResolution
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSString *(^source)(NSString *) = ^(NSString *metadata) {
		return FxGripShaderTestSource(metadata,
			@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]], texture2d<float> source [[texture(0)]])\n"
			@"{\n"
			@"    constexpr sampler nearest(filter::nearest, address::clamp_to_zero);\n"
			@"    float2 step = 3.0 / float2(source.get_width(), source.get_height());\n"
			@"    return 0.5 * (source.sample(nearest, in.texCoord - step) + source.sample(nearest, in.texCoord + step));\n"
			@"}\n");
	};
	// Half resolution.
	FxImageTile *picture = [self noisyTileWithBounds:(FxRect){ 0, 0, 32, 32 } scale:0.5];
	FxRect output = { 0, 0, 32, 32 };
	FxGripShaderGeometryTestEffect *pixels = [self effectWithSource:source(@"{ marginPixels: 3 }")];
	FxGripShaderGeometryTestEffect *units = [self effectWithSource:source(@"{ margin: 3 }")];
	XCTAssertLessThan([self largestTileDifferenceOfEffect:pixels values:@{} source:picture output:output scale:0.5], 1e-6f);
	XCTAssertGreaterThan([self largestTileDifferenceOfEffect:units values:@{} source:picture output:output scale:0.5], 0.1f);

	FxImageTile *destination = [self tileWithBounds:output scale:0.5 fill:kClear parameter:0];
	FxGripShaderGeometryTestEffect *both = [self effectWithSource:source(@"{ margin: 3, marginPixels: 1 }")];
	[self assertRect:[self sourceRectOfEffect:both index:0 values:@{} sources:@[ picture ] destination:destination tile:(FxRect){ 8, 8, 16, 32 }]
			  equals:(FxRect){ 5, 5, 19, 32 }];
}

#pragma mark Mask

- (NSString *)maskedSourceWithPlacement:(BOOL)placed
{
	return FxGripShaderTestSource([NSString stringWithFormat:
		@"{ parameters: [ { id: 1, type: \"imageref\", name: \"Mask\", key: \"mask\" }, { id: 2, type: \"toggle\", name: \"Invert\", key: \"invert\" },"
		@"                { id: 3, type: \"float\", name: \"Mix\", key: \"amount\" } ],"
		@"  values: [ { key: \"at\", type: \"point\" } ],%@"
		@"  mask: { image: \"mask\", invert: \"invert\", mix: \"amount\" } }", placed ? @" placements: [ { image: \"source\", position: \"at\" } ]," : @""],
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]]) { return float4(1.0, 0.0, 0.0, 1.0); }\n");
}

/*! @abstract The mask, its inversion, and the mix blend the result with the source in fragment effects. */
- (void)testTheMaskBlendsTheResultWithTheSource
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self maskedSourceWithPlacement:NO]];
	const simd_float4 red = simd_make_float4(1.0f, 0.0f, 0.0f, 1.0f);
	FxRect bounds = { 0, 0, 16, 16 };
	FxImageTile *source = [self tileWithBounds:bounds scale:1.0 fill:kGray parameter:0];
	// The mask covers the left half; the picture of the well has no more than that.
	FxImageTile *mask = [self tileWithBounds:(FxRect){ 0, 0, 8, 16 } scale:1.0 fill:simd_make_float4(0.5f, 0.5f, 0.5f, 0.5f) parameter:1];
	FxImageTile *unset = [self emptyTileWithParameter:1];
	FxImageTile *outside = [self emptyTileWithParameter:1];
	outside.imagePixelBounds = (FxRect){ 100, 0, 108, 16 };

	const struct { FxImageTile *__unsafe_unretained mask; NSNumber *__unsafe_unretained invert; NSNumber *__unsafe_unretained mix; float left; float right; } cases[] = {
		{ mask, @0, @1, 0.5f, 0.0f }, { mask, @1, @1, 0.5f, 1.0f }, { mask, @0, @0.5, 0.25f, 0.0f },
		{ unset, @1, @1, 1.0f, 1.0f }, { unset, @0, @0.25, 0.25f, 0.25f }, { unset, @0, @0, 0.0f, 0.0f },
		{ outside, @0, @1, 0.0f, 0.0f }, { outside, @1, @1, 1.0f, 1.0f },
	};
	for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
		FxImageTile *destination = [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];
		[self renderEffect:effect values:@{ @"invert": @[ cases[index].invert ], @"amount": @[ cases[index].mix ] }
				   sources:@[ source, cases[index].mask ] destination:destination];
		simd_float4 left = simd_mix(kGray, red, simd_make_float4(cases[index].left, cases[index].left, cases[index].left, cases[index].left));
		simd_float4 right = simd_mix(kGray, red, simd_make_float4(cases[index].right, cases[index].right, cases[index].right, cases[index].right));
		XCTAssertLessThan(simd_length([self pixelOfTile:destination x:3 y:5] - left), 1e-5f, @"case %zu", index);
		XCTAssertLessThan(simd_length([self pixelOfTile:destination x:12 y:5] - right), 1e-5f, @"case %zu", index);
	}
}

/*! @abstract A masked effect that places its source still shows the source where it was, and loads it there. */
- (void)testAMaskShowsTheSourceInItsPlace
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:[self maskedSourceWithPlacement:YES]];
	FxRect bounds = { 0, 0, 16, 16 };
	FxImageTile *source = [self tileWithBounds:bounds scale:1.0 fill:kGray parameter:0];
	NSArray *sources = @[ source, [self emptyTileWithParameter:1] ];
	FxImageTile *destination = [self tileWithBounds:bounds scale:1.0 fill:kClear parameter:0];
	// Centered at (24, 8), the source covers (16, 0) through (32, 16).
	NSDictionary *values = @{ @"at": @[ @1.5, @0.5 ], @"amount": @[ @0 ] };

	[self assertRect:[self destinationRectOfEffect:effect values:values sources:sources destination:destination] equals:(FxRect){ 0, 0, 32, 16 }];
	FxImageTile *wide = [self tileWithBounds:(FxRect){ 0, 0, 64, 64 } scale:1.0 fill:kGray parameter:1];
	[self assertRect:[self destinationRectOfEffect:[self effectWithSource:[self maskedSourceWithPlacement:NO]] values:values sources:@[ source, wide ] destination:destination]
			  equals:bounds];
	[self assertRect:[self sourceRectOfEffect:effect index:0 values:values sources:sources destination:destination tile:(FxRect){ 0, 0, 8, 16 }]
			  equals:(FxRect){ 0, 0, 8, 16 }];
	[self renderEffect:effect values:values sources:sources destination:destination];
	XCTAssertTrue(simd_all([self pixelOfTile:destination x:5 y:5] == kGray));
}

#pragma mark Images by name

/*! @abstract A value tells the shader whether an image is there and where the output shows it. */
- (void)testValuesDescribeImages
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSString *(^returning)(NSString *) = ^(NSString *expression) {
		return FxGripShaderTestSource(
			@"{ parameters: [ { id: 1, type: \"imageref\", name: \"Well\", key: \"well\" }, { id: 2, type: \"point\", name: \"At\", key: \"at\" } ],"
			@"  values: [ { key: \"hasWell\", type: \"toggle\", image: \"well\" }, { key: \"wellBounds\", type: \"rgba\", image: \"well\" },"
			@"            { key: \"hasClip\", type: \"toggle\", image: \"source\" }, { key: \"clipBounds\", type: \"rgba\", image: \"source\" } ],"
			@"  placements: [ { image: \"well\", position: \"at\" } ] }", [NSString stringWithFormat:
			@"struct Uniforms { bool hasWell; float4 wellBounds; bool hasClip; float4 clipBounds; };\n"
			@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return %@; }\n", expression]);
	};
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *well = [self tileWithBounds:(FxRect){ 0, 0, 8, 4 } scale:1.0 fill:kGray parameter:1];
	FxImageTile *unset = [self emptyTileWithParameter:1];
	NSDictionary *values = @{ @"at": @[ @0.5, @0.5 ] };
	const struct { NSString *__unsafe_unretained expression; FxImageTile *__unsafe_unretained well; simd_float4 expected; } cases[] = {
		{ @"float4(u.hasWell, u.hasClip, 0, 1)", well, simd_make_float4(1.0f, 1.0f, 0.0f, 1.0f) },
		{ @"float4(u.hasWell, u.hasClip, 0, 1)", unset, simd_make_float4(0.0f, 1.0f, 0.0f, 1.0f) },
		{ @"u.wellBounds", well, simd_make_float4(2.0f, 3.0f, 6.0f, 5.0f) },
		{ @"u.wellBounds", unset, kClear },
		{ @"u.clipBounds", well, simd_make_float4(0.0f, 0.0f, 8.0f, 8.0f) },
	};
	for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
		// Half resolution: the bounds are in the pixels of the output.
		FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:0.5 fill:kClear parameter:0];
		[self renderEffect:[self effectWithSource:returning(cases[index].expression)] values:values sources:@[ source, cases[index].well ] destination:destination];
		simd_float4 pixel = [self pixelOfTile:destination x:1 y:1];
		XCTAssertLessThan(simd_length(pixel - cases[index].expected), 1e-5f, @"case %zu: %f %f %f %f", index, pixel.x, pixel.y, pixel.z, pixel.w);
	}
}

/*! @abstract An array value describes each frame of an array, and one without a count the first of them. */
- (void)testArrayValuesDescribeEachFrame
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSString *(^returning)(NSString *) = ^(NSString *expression) {
		return FxGripShaderTestSource(
			@"{ values: [ { key: \"offsets\", type: \"float\", count: 4 }, { key: \"held\", type: \"toggle\", image: \"trail\", count: 4 },"
			@"            { key: \"bounds\", type: \"rgba\", image: \"trail\", count: 4 }, { key: \"first\", type: \"rgba\", image: \"trail\" } ],"
			@"  frames: [ { key: \"trail\", offset: \"offsets\" } ] }", [NSString stringWithFormat:
			@"struct Uniforms { bool held[4]; float4 bounds[4]; float4 first; };\n"
			@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return %@; }\n", expression]);
	};
	FxImageTile *current = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:1.0 fill:kGray parameter:0];
	FxImageTile *small = [self tileWithBounds:(FxRect){ 2, 3, 6, 5 } scale:1.0 fill:kGray parameter:0];
	NSDictionary<NSString *, NSValue *> *expected = @{
		@"float4(u.held[0], u.held[1], u.held[2], u.held[3])": [NSValue valueWithBytes:&(simd_float4){ 0.0f, 1.0f, 0.0f, 0.0f } objCType:@encode(float[4])],
		@"u.bounds[1]": [NSValue valueWithBytes:&(simd_float4){ 2.0f, 3.0f, 6.0f, 5.0f } objCType:@encode(float[4])],
		@"u.bounds[0] + u.bounds[2] + u.bounds[3] + u.first": [NSValue valueWithBytes:&kClear objCType:@encode(float[4])],
	};
	FxGripShaderValues *values = [FxGripShaderValues new];
	// Three offsets are set: a frame before the clip, one inside it, and one after it.
	[values setArrayComponents:@[ @-1, @-2, @3 ] forKey:@"offsets"];
	for (NSString *expression in expected) {
		FxGripShaderGeometryTestEffect *effect = [self effectWithSource:returning(expression)];
		FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:1.0 fill:kClear parameter:0];
		NSArray *sources = @[ current, [self emptyTileWithParameter:0], small, [self emptyTileWithParameter:0] ];
		NSError *error = nil;
		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:sources pluginState:[self stateWithShaderValues:values]
											  atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
		simd_float4 pixel = [self pixelOfTile:destination x:1 y:1], wanted;
		[expected[expression] getValue:&wanted size:sizeof(float[4])];
		XCTAssertLessThan(simd_length(pixel - wanted), 1e-5f, @"%@: %f %f %f %f", expression, pixel.x, pixel.y, pixel.z, pixel.w);
	}
}

/*! @abstract The weights of the frames around an offset keep the fraction of a far offset, and add up to 1. */
- (void)testAFrameHasAWeightBetweenTwo
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeometryTestEffect *effect = [self effectWithSource:FxGripShaderTestSource(
		@"{ current: false, values: [ { key: \"at\", type: \"float\" }, { key: \"early\", type: \"float\", image: \"before\" }, { key: \"late\", type: \"float\", image: \"after\" } ],"
		@"  frames: [ { key: \"before\", offset: \"at\", round: \"down\" }, { key: \"after\", offset: \"at\", round: \"up\" } ] }",
		@"struct Uniforms { float at; float early; float late; };\n"
		@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return float4(u.early, u.late, 0, 1); }\n")];
	FxImageTile *frame = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:1.0 fill:kGray parameter:0];
	const double offsets[][2] = { { 0.25, 0.25 }, { -0.25, 0.75 }, { 5000000.125, 0.125 }, { -5000000.125, 0.875 }, { 3.0, 0.0 }, { NAN, 0.0 } };
	for (size_t index = 0; index < sizeof(offsets) / sizeof(offsets[0]); index++) {
		FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 } scale:1.0 fill:kClear parameter:0];
		[self renderEffect:effect values:@{ @"at": @[ @(offsets[index][0]) ] } sources:@[ frame, frame ] destination:destination];
		simd_float4 pixel = [self pixelOfTile:destination x:1 y:1];
		XCTAssertEqualWithAccuracy(pixel.x, 1.0 - offsets[index][1], 1e-6, @"offset %f", offsets[index][0]);
		XCTAssertEqualWithAccuracy(pixel.y, offsets[index][1], 1e-6, @"offset %f", offsets[index][0]);
	}
}

@end
