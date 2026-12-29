/*!
	@file       FxGripTilePixelsTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTilePixelsTests
	@abstract   Tests the copy of a tile's pixels to and from shared memory.
	@discussion Introduced in FxGrip 0.1.0. The stub tiles have real surfaces of each pixel format.
*/

#import <XCTest/XCTest.h>
#import <CoreVideo/CoreVideo.h>
#import <FxGrip/FxGripTilePixels.h>
#import <FxGrip/FxTileImage+FxGrip.h>
#import "FxPlugStub.h"

@interface FxGripTilePixelsTests : XCTestCase
@property (strong) id<MTLDevice> device;
@end

@implementation FxGripTilePixelsTests

- (void)setUp
{
	self.device = MTLCreateSystemDefaultDevice();
}

- (FxImageTile *)tileWithBounds:(FxRect)bounds format:(OSType)format
{
	return [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:format device:self.device];
}

/*! Red is the column, green the row, so every position has a color of its own. */
- (FxGripTilePixels *)rampForTile:(FxImageTile *)tile
{
	NSError *error = nil;
	FxGripTilePixels *pixels = [FxGripTilePixels pixelsForTile:tile error:&error];
	XCTAssertNotNil(pixels, @"%@", error);
	[pixels forEachRow:^(simd_float4 *row, NSInteger left, NSInteger y, NSUInteger width) {
		for (NSUInteger i = 0; i < width; i++) {
			row[i] = simd_make_float4((left + (NSInteger)i + 8) / 32.0f, (y + 8) / 32.0f, 0.25f, 1.0f);
		}
	}];
	return pixels;
}

- (void)testEveryFormatKeepsPositionsAndChannels
{
	const OSType formats[] = {kCVPixelFormatType_32BGRA, kCVPixelFormatType_32RGBA, kCVPixelFormatType_64RGBALE, kCVPixelFormatType_64RGBAHalf, kCVPixelFormatType_128RGBAFloat};
	const FxRect bounds = {.left = -3, .bottom = -2, .right = 10, .top = 5};
	for (size_t f = 0; f < sizeof(formats) / sizeof(formats[0]); f++) {
		FxImageTile *tile = [self tileWithBounds:bounds format:formats[f]];
		NSError *error = nil;
		XCTAssertTrue([[self rampForTile:tile] writeToTile:tile error:&error], @"%@", error);
		FxGripTilePixels *read = [FxGripTilePixels pixelsOfTile:tile error:&error];
		XCTAssertNotNil(read, @"%@", error);
		XCTAssertEqual(read.width, 13);
		XCTAssertEqual(read.height, 7);
		for (NSInteger y = bounds.bottom; y < bounds.top; y++) {
			for (NSInteger x = bounds.left; x < bounds.right; x++) {
				simd_float4 pixel = [read pixelAtX:x y:y];
				XCTAssertEqualWithAccuracy(pixel.x, (x + 8) / 32.0f, 0.003, @"format %zu", f);
				XCTAssertEqualWithAccuracy(pixel.y, (y + 8) / 32.0f, 0.003, @"format %zu", f);
				XCTAssertEqualWithAccuracy(pixel.z, 0.25f, 0.003);
				XCTAssertEqualWithAccuracy(pixel.w, 1.0f, 0.003);
			}
		}
	}
}

- (void)testTheFirstSurfaceRowFollowsTheImageOrigin
{
	const FxRect bounds = {.left = 0, .bottom = 0, .right = 4, .top = 3};
	for (NSNumber *origin in @[@(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT)]) {
		FxImageTile *tile = [self tileWithBounds:bounds format:kCVPixelFormatType_128RGBAFloat];
		tile.imageOrigin = (FxImageOrigin)origin.unsignedIntegerValue;
		XCTAssertTrue([[self rampForTile:tile] writeToTile:tile error:NULL]);
		[tile.ioSurface lockWithOptions:kIOSurfaceLockReadOnly seed:NULL];
		const float firstRow = ((const simd_float4 *)tile.ioSurface.baseAddress)[0].y;
		[tile.ioSurface unlockWithOptions:kIOSurfaceLockReadOnly seed:NULL];
		XCTAssertEqualWithAccuracy(firstRow, (tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? 10 : 8) / 32.0f, 1e-6);
		XCTAssertEqualWithAccuracy([[FxGripTilePixels pixelsOfTile:tile error:NULL] pixelAtX:0 y:2].y, 10 / 32.0f, 1e-6);
	}
}

- (void)testAWriteKeepsTheTileOutsideThePixels
{
	FxImageTile *large = [self tileWithBounds:(FxRect){.left = 0, .bottom = 0, .right = 6, .top = 6} format:kCVPixelFormatType_64RGBAHalf];
	FxImageTile *small = [self tileWithBounds:(FxRect){.left = 2, .bottom = 1, .right = 4, .top = 3} format:kCVPixelFormatType_64RGBAHalf];
	XCTAssertTrue([[self rampForTile:large] writeToTile:large error:NULL]);
	XCTAssertTrue([[FxGripTilePixels pixelsForTile:small error:NULL] writeToTile:large error:NULL]);
	FxGripTilePixels *read = [FxGripTilePixels pixelsOfTile:large error:NULL];
	XCTAssertEqual([read pixelAtX:2 y:1].w, 0.0f);
	XCTAssertEqual([read pixelAtX:3 y:2].w, 0.0f);
	XCTAssertEqual([read pixelAtX:4 y:2].w, 1.0f);
	XCTAssertEqual([read pixelAtX:2 y:3].w, 1.0f);
}

- (void)testValuesOutsideZeroToOneStayInAFloatTile
{
	FxImageTile *tile = [self tileWithBounds:(FxRect){.left = 0, .bottom = 0, .right = 1, .top = 1} format:kCVPixelFormatType_128RGBAFloat];
	FxGripTilePixels *pixels = [FxGripTilePixels pixelsForTile:tile error:NULL];
	pixels.pixels[0] = simd_make_float4(-1.5f, 12.0f, 0.0f, 1.0f);
	XCTAssertTrue([pixels writeToTile:tile error:NULL]);
	simd_float4 read = [[FxGripTilePixels pixelsOfTile:tile error:NULL] pixelAtX:0 y:0];
	XCTAssertEqual(read.x, -1.5f);
	XCTAssertEqual(read.y, 12.0f);
}

/*! The frame of an analysis on the CPU names no GPU. */
- (void)testATileWithoutAGPUIsRead
{
	FxImageTile *tile = [self tileWithBounds:(FxRect){.left = 0, .bottom = 0, .right = 4, .top = 3} format:kCVPixelFormatType_128RGBAFloat];
	XCTAssertTrue([[self rampForTile:tile] writeToTile:tile error:NULL]);
	tile.deviceRegistryID = 0;
	NSError *error = nil;
	FxGripTilePixels *pixels = [FxGripTilePixels pixelsOfTile:tile error:&error];
	XCTAssertNotNil(pixels, @"%@", error);
	XCTAssertEqualWithAccuracy([pixels pixelAtX:2 y:1].x, 10 / 32.0f, 1e-5);
}

// Motion's analysis frames declare a bottom-left origin and count their rows downward.
- (void)testTheFirstRowOfAnAnalysisFrameIsTheTop
{
	FxImageTile *tile = [self tileWithBounds:(FxRect){.left = 0, .bottom = 0, .right = 4, .top = 3} format:kCVPixelFormatType_128RGBAFloat];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScale:1.0];
	FxGripTilePixels *stored = [self rampForTile:tile];
	XCTAssertTrue([stored writeToTile:tile error:NULL]);
	XCTAssertFalse(tile.firstRowIsTop);
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 scaleY:-1.0 translationX:2.0 translationY:1.5];
	XCTAssertTrue(tile.firstRowIsTop);
	FxGripTilePixels *pixels = [FxGripTilePixels pixelsOfTile:tile error:NULL];
	XCTAssertEqualWithAccuracy([pixels pixelAtX:2 y:0].x, [stored pixelAtX:2 y:2].x, 1e-5);
	XCTAssertEqualWithAccuracy([pixels pixelAtX:2 y:2].x, [stored pixelAtX:2 y:0].x, 1e-5);
}

- (void)testATileWithoutASurfaceFails
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){.left = 0, .bottom = 0, .right = 4, .top = 4}];
	NSError *error = nil;
	XCTAssertNil([FxGripTilePixels pixelsOfTile:tile error:&error]);
	XCTAssertNotNil(error);
	XCTAssertNil([FxGripTilePixels pixelsForTile:tile error:NULL]);
}

- (void)testAPositionOutsideIsTransparentBlack
{
	FxImageTile *tile = [self tileWithBounds:(FxRect){.left = 0, .bottom = 0, .right = 2, .top = 2} format:kCVPixelFormatType_32BGRA];
	FxGripTilePixels *pixels = [self rampForTile:tile];
	XCTAssertTrue(simd_all([pixels pixelAtX:-1 y:0] == simd_make_float4(0, 0, 0, 0)));
	XCTAssertTrue(simd_all([pixels pixelAtX:0 y:2] == simd_make_float4(0, 0, 0, 0)));
}

@end
