/*!
	@file       FxGripShaderGeneratorTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripShaderGeneratorTests
	@abstract   Verifies the output bounds, source tiles, and render of FxGripShaderGenerator.
	@discussion Introduced in FxGrip 0.1.0. The tests call the geometry callbacks with staged tiles and
	            render a generator's shader with no source images.
*/

#import <XCTest/XCTest.h>
#import "FxPlugStub.h"
#import <FxGrip/FxGripShaderGenerator.h>
#import "FxGripShaderTestSupport.h"
#import "FxGripParameterClassTestSupport.h"

/*! Fills the frame with a color, in a private notification center. */
@interface FxGripShaderGeneratorTestEffect : FxGripShaderGenerator
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, copy, nullable) NSString *stagedMetadata;
@end

@implementation FxGripShaderGeneratorTestEffect

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = (NSNotificationCenter *)FxGripParamClassTestMakePriorityCenter();
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (NSString *)shaderSource
{
	return FxGripShaderTestSource(self.stagedMetadata ?: @"{}",
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]])\n"
		@"{\n"
		@"    return float4(0.25, 0.5, 0.75, 1.0);\n"
		@"}\n");
}

@end

@interface FxGripShaderGeneratorTests : XCTestCase
@end

@implementation FxGripShaderGeneratorTests

- (FxGripShaderGeneratorTestEffect *)makeGenerator
{
	return [[FxGripShaderGeneratorTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
}

- (FxImageTile *)tileOfImage:(FxRect)imageBounds parameter:(UInt32)parameterID
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 16, 8 })];
	tile.imagePixelBounds = imageBounds;
	tile.parameterID = parameterID;
	return tile;
}

- (void)assertRect:(FxRect)rect equals:(FxRect)expected
{
	XCTAssertEqual(rect.left, expected.left);
	XCTAssertEqual(rect.bottom, expected.bottom);
	XCTAssertEqual(rect.right, expected.right);
	XCTAssertEqual(rect.top, expected.top);
}

- (FxRect)sourceRectAtIndex:(NSUInteger)index ofSources:(NSArray<FxImageTile *> *)sources
{
	FxImageTile *destination = [self tileOfImage:(FxRect){ -3, -5, 640, 480 } parameter:0];
	FxRect rect = { 7, 7, 7, 7 };
	NSError *error = nil;
	XCTAssertTrue([[self makeGenerator] sourceTileRect:&rect sourceImageIndex:index sourceImages:sources
								   destinationTileRect:destination.tilePixelBounds destinationImage:destination
										   pluginCoder:[[NSKeyedArchiver alloc] initRequiringSecureCoding:NO]
												atTime:kCMTimeZero error:&error], @"%@", error);
	return rect;
}

/*! @abstract The output covers the destination image, whatever the tile. */
- (void)testTheOutputCoversTheDestinationImage
{
	FxImageTile *destination = [self tileOfImage:(FxRect){ -3, -5, 640, 480 } parameter:0];
	FxRect rect = { 1, 1, 1, 1 };
	NSError *error = nil;

	XCTAssertTrue([[self makeGenerator] destinationImageRect:&rect sourceImages:@[] destinationImage:destination
												 pluginCoder:[[NSKeyedArchiver alloc] initRequiringSecureCoding:NO]
													  atTime:kCMTimeZero error:&error], @"%@", error);

	[self assertRect:rect equals:destination.imagePixelBounds];
}

/*! @abstract An image parameter's source requests its full image, and any other source requests no pixels. */
- (void)testOnlyAnImageParameterRequestsPixels
{
	NSArray<FxImageTile *> *sources = @[
		[self tileOfImage:(FxRect){ 0, 0, 100, 50 } parameter:0],
		[self tileOfImage:(FxRect){ 0, 0, 200, 90 } parameter:6],
	];

	[self assertRect:[self sourceRectAtIndex:0 ofSources:sources] equals:kFxRect_Empty];
	[self assertRect:[self sourceRectAtIndex:1 ofSources:sources] equals:(FxRect){ 0, 0, 200, 90 }];
	[self assertRect:[self sourceRectAtIndex:0 ofSources:@[]] equals:kFxRect_Empty];
}

/*! @abstract The generator draws its shader with no source image. */
- (void)testTheGeneratorDrawsWithNoSource
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderGeneratorTestEffect *generator = [self makeGenerator];
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 4, 4 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSError *error = nil;
	NSData *state = nil;

	XCTAssertTrue([generator pluginState:&state atTime:kCMTimeZero quality:kFxQuality_HIGH error:&error], @"%@", error);
	XCTAssertTrue([generator renderDestinationImage:destination sourceImages:@[] pluginState:state atTime:kCMTimeZero error:&error], @"%@", error);

	simd_float4 pixel = FxGripShaderTestPixel(destination, 1, 2);
	XCTAssertEqual(pixel.x, 0.25f);
	XCTAssertEqual(pixel.y, 0.5f);
	XCTAssertEqual(pixel.z, 0.75f);
	XCTAssertEqual(pixel.w, 1.0f);
}

/*! @abstract A generator has no source clip, so metadata that declares frames refuses parameter creation. */
- (void)testAGeneratorRefusesDeclaredFrames
{
	FxGripShaderGeneratorTestEffect *generator = [self makeGenerator];
	generator.stagedMetadata = @"{ frames: [ { key: \"previous\", offset: -1 } ] }";
	NSError *error = nil;

	XCTAssertFalse([generator addParametersWithError:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
	XCTAssertTrue([error.localizedDescription containsString:@"frames"]);
}

@end
