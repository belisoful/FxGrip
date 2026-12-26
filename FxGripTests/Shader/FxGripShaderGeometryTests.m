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

/*! A tile whose pixel y increases downward from the top of the image, as Final Cut Pro delivers its images
	and Motion the image of an image well. */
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

/*! @abstract A destination tile needs the part of the placed image it shows, with a pixel around it. */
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
			  equals:(FxRect){ 3, 0, 9, 16 }];
	[self assertRect:[self sourceRectOfEffect:effect index:1 values:values sources:sources destination:destination tile:(FxRect){ 0, 0, 4, 16 }]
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

@end
