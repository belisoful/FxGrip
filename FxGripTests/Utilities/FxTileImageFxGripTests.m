/*!
	@file       FxTileImageFxGripTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-10
	@header     FxTileImageFxGripTests
	@abstract   Verifies the FxImageTile device, pixel-format, coordinate, and compositing categories.
	@discussion Introduced in FxGrip 0.1.0. The tests build IOSurface-backed tiles through the
	            FxPlugStub factory, so the device lookup resolves a real MTLDevice by registry ID
	            and the compositing path writes into a real Metal texture. They pin the pixel-format
	            mapping for every supported IOSurface format and the unrecognized case, the pixel
	            and image space conversions against the tile's transforms, and the error each
	            compositing method reports when the tile has no device or the text rasterizes to
	            nothing.
*/

#import <XCTest/XCTest.h>
#import <CoreVideo/CoreVideo.h>
#import <CoreImage/CoreImage.h>
#import <AppKit/AppKit.h>
#import <IOSurface/IOSurfaceObjC.h>
#import "FxPlugStub.h"
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripRect.h>
#import <FxGrip/FxTileImage+FxGrip.h>
#import <FxGrip/FxGripTextImage.h>
#import <FxGrip/FxGripWatermark.h>

/*!
	The IOSurface designated initializer, reached through the runtime. The test bundle does
	not link IOSurface.framework, so the class and its property-key globals are resolved by
	name and the keys are spelled as the literal strings the framework defines.
*/
@protocol FxGripTestSurfaceAllocation <NSObject>
- (instancetype)initWithProperties:(NSDictionary<NSString *, id> *)properties;
@end

@interface FxTileImageFxGripTests : XCTestCase
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxTileImageFxGripTests

- (void)setUp
{
	[super setUp];
	self.device = MTLCreateSystemDefaultDevice();
}

/*! A tile whose IOSurface carries a pixel format the category does not recognize. */
- (FxImageTile *)tileWithUnrecognizedSurface
{
	id<FxGripTestSurfaceAllocation> allocated = [NSClassFromString(@"IOSurface") alloc];
	id surface = [allocated initWithProperties:@{
		@"IOSurfaceWidth": @8,
		@"IOSurfaceHeight": @8,
		@"IOSurfaceBytesPerElement": @2,
		@"IOSurfacePixelFormat": @(kCVPixelFormatType_422YpCbCr8),
	}];
	XCTAssertNotNil(surface);
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	tile.ioSurface = surface;
	return tile;
}

/*! Fills every pixel of a 32BGRA tile through its Metal texture. */
- (void)fillTile:(FxImageTile *)tile blue:(uint8_t)blue green:(uint8_t)green red:(uint8_t)red alpha:(uint8_t)alpha
{
	id<MTLTexture> texture = tile.metalTexture;
	XCTAssertNotNil(texture);
	NSUInteger rowBytes = texture.width * 4;
	NSMutableData *bytes = [NSMutableData dataWithLength:rowBytes * texture.height];
	uint8_t *pixel = bytes.mutableBytes;
	for (NSUInteger index = 0; index < texture.width * texture.height; index++, pixel += 4) {
		pixel[0] = blue;
		pixel[1] = green;
		pixel[2] = red;
		pixel[3] = alpha;
	}
	[texture replaceRegion:MTLRegionMake2D(0, 0, texture.width, texture.height)
			   mipmapLevel:0
				 withBytes:bytes.bytes
			   bytesPerRow:rowBytes];
}

/*! Reads the bottom-left pixel of a 32BGRA tile through its Metal texture. */
- (void)readTile:(FxImageTile *)tile blue:(uint8_t *)blue green:(uint8_t *)green red:(uint8_t *)red
{
	id<MTLTexture> texture = tile.metalTexture;
	XCTAssertNotNil(texture);
	uint8_t pixel[4] = { 0, 0, 0, 0 };
	[texture getBytes:pixel bytesPerRow:4 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
	*blue = pixel[0];
	*green = pixel[1];
	*red = pixel[2];
}

#pragma mark Device lookup

/*! @abstract The tile's device resolves by registry ID and is answered from the tile's cache on a repeat read. */
- (void)testDeviceResolvesTheRegistryIDAndCachesTheResult
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 16, 16 }];
	tile.deviceRegistryID = self.device.registryID;

	id<MTLDevice> first = tile.device;
	id<MTLDevice> second = tile.device;

	XCTAssertEqual(first, self.device);
	XCTAssertEqual(second, first, @"the resolved device is cached on the tile");
}

/*! @abstract A registry ID no Metal device carries resolves to nil, and a changed ID invalidates the cached device. */
- (void)testDeviceIsNilForAnUnknownRegistryIDAndTheCacheFollowsTheID
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 16, 16 }];
	tile.deviceRegistryID = self.device.registryID;
	XCTAssertEqual(tile.device, self.device);

	tile.deviceRegistryID = 0xFEEDFACEDEADBEEFULL;

	XCTAssertNil(tile.device, @"a cached device whose registry ID no longer matches is discarded");
}

#pragma mark Pixel format

/*! @abstract pixelFormat reports the backing IOSurface's FourCC, and zero when the tile has no surface. */
- (void)testPixelFormatReportsTheSurfaceFormat
{
	FxImageTile *surfaced = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }
													 pixelFormat:kCVPixelFormatType_32BGRA
														  device:nil];
	FxImageTile *bare = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];

	XCTAssertEqual(surfaced.pixelFormat, (OSType)kCVPixelFormatType_32BGRA);
	XCTAssertEqual(bare.pixelFormat, (OSType)0);
}

/*! @abstract Every supported IOSurface format maps to its Metal format. */
- (void)testMetalPixelFormatMapsEverySupportedSurfaceFormat
{
	NSArray<NSNumber *> *surfaceFormats = @[
		@(kCVPixelFormatType_32BGRA), @(kCVPixelFormatType_32RGBA), @(kCVPixelFormatType_64RGBALE),
		@(kCVPixelFormatType_64RGBAHalf), @(kCVPixelFormatType_128RGBAFloat),
	];
	NSArray<NSNumber *> *metalFormats = @[
		@(MTLPixelFormatBGRA8Unorm), @(MTLPixelFormatRGBA8Unorm), @(MTLPixelFormatRGBA16Unorm),
		@(MTLPixelFormatRGBA16Float), @(MTLPixelFormatRGBA32Float),
	];

	for (NSUInteger index = 0; index < surfaceFormats.count; index++) {
		FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }
													 pixelFormat:surfaceFormats[index].unsignedIntValue
														  device:nil];
		XCTAssertEqual(tile.metalPixelFormat, (MTLPixelFormat)metalFormats[index].unsignedIntegerValue,
					   @"format %@", surfaceFormats[index]);
	}
}

/*! @abstract An unrecognized IOSurface format maps to no Metal format. */
- (void)testMetalPixelFormatIsZeroForAnUnrecognizedSurfaceFormat
{
	FxImageTile *tile = [self tileWithUnrecognizedSurface];

	XCTAssertEqual(tile.pixelFormat, (OSType)kCVPixelFormatType_422YpCbCr8);
	XCTAssertEqual(tile.metalPixelFormat, (MTLPixelFormat)0);
}

/*! @abstract metalTexture answers the surface's texture on the tile's own device. */
- (void)testMetalTextureUsesTheTilesOwnDevice
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 32, 16 }
												 pixelFormat:kCVPixelFormatType_32BGRA
													  device:self.device];

	id<MTLTexture> texture = tile.metalTexture;

	XCTAssertNotNil(texture);
	XCTAssertEqual(texture.device, self.device);
	XCTAssertEqual(texture.pixelFormat, MTLPixelFormatBGRA8Unorm);
	XCTAssertEqual(texture.width, (NSUInteger)32);
	XCTAssertEqual(texture.height, (NSUInteger)16);
	XCTAssertEqualObjects(tile.stubRequestedDevices.firstObject, self.device);
}

/*! @abstract metalTexture is nil when the tile's registry ID matches no device. */
- (void)testMetalTextureIsNilWithoutADevice
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	tile.deviceRegistryID = 0xFEEDFACEDEADBEEFULL;

	XCTAssertNil(tile.metalTexture);
}

#pragma mark Coordinate conversion

/*! @abstract A pixel point converts to image space through the tile's inverse pixel transform. */
- (void)testImagePointFromPixelPointUsesTheInverseTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 100, 100 }];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:0.25 translationX:3.0 translationY:-4.0];

	CGPoint point = [tile imagePointFromPixelPoint:CGPointMake(20.0, 40.0)];

	XCTAssertEqualWithAccuracy(point.x, 13.0, 1e-9);
	XCTAssertEqualWithAccuracy(point.y, 6.0, 1e-9);
}

/*! @abstract An image point converts to pixel space through the tile's pixel transform. */
- (void)testPixelPointFromImagePointUsesThePixelTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 100, 100 }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:2.0 scaleY:4.0 translationX:-6.0 translationY:8.0];

	CGPoint point = [tile pixelPointFromImagePoint:CGPointMake(13.0, 6.0)];

	XCTAssertEqualWithAccuracy(point.x, 20.0, 1e-9);
	XCTAssertEqualWithAccuracy(point.y, 32.0, 1e-9);
}

/*! @abstract imageSpaceBounds maps the tile's whole image pixel bounds through the inverse transform. */
- (void)testImageSpaceBoundsCoversTheImagePixelBounds
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 10, 20, 110, 220 }];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScale:0.5];

	CGRect bounds = tile.imageSpaceBounds;

	XCTAssertEqualWithAccuracy(CGRectGetMinX(bounds), 5.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetMinY(bounds), 10.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetWidth(bounds), 50.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetHeight(bounds), 100.0, 1e-9);
}

/*! @abstract imageSpaceBounds is empty when the tile carries no inverse transform. */
- (void)testImageSpaceBoundsIsEmptyWithoutAnInverseTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 64, 64 }];
	tile.inversePixelTransform = nil;

	XCTAssertTrue(CGRectEqualToRect(tile.imageSpaceBounds, CGRectZero));
}

/*! @abstract pixelBoundsForImageRect: transforms the rectangle and rounds outward to whole pixels. */
- (void)testPixelBoundsForImageRectRoundsOutward
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 200, 200 }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScale:2.0];

	FxRect bounds = [tile pixelBoundsForImageRect:CGRectMake(1.25, 2.75, 10.0, 4.0)];

	XCTAssertEqual(bounds.left, (SInt32)2);
	XCTAssertEqual(bounds.bottom, (SInt32)5);
	XCTAssertEqual(bounds.right, (SInt32)23);
	XCTAssertEqual(bounds.top, (SInt32)14);
}

/*! @abstract pixelBoundsForImageRect: is the empty rectangle when the tile carries no pixel transform. */
- (void)testPixelBoundsForImageRectIsEmptyWithoutAPixelTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 200, 200 }];
	tile.pixelTransform = nil;

	FxRect bounds = [tile pixelBoundsForImageRect:CGRectMake(0.0, 0.0, 10.0, 10.0)];

	XCTAssertTrue(FxRectsAreEqual(bounds, FxGripRectZero()));
}

/*! @abstract imageRectForPixelBounds: maps an arbitrary pixel region through the inverse transform. */
- (void)testImageRectForPixelBoundsMapsThroughTheInverseTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 200, 200 }];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:0.5 translationX:1.0 translationY:2.0];

	CGRect rect = [tile imageRectForPixelBounds:(FxRect){ 10, 20, 30, 60 }];

	XCTAssertEqualWithAccuracy(CGRectGetMinX(rect), 6.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetMinY(rect), 12.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetWidth(rect), 10.0, 1e-9);
	XCTAssertEqualWithAccuracy(CGRectGetHeight(rect), 20.0, 1e-9);
}

/*! @abstract pixelScale reports the pixels per image-space unit along each axis, whatever the translation. */
- (void)testPixelScaleReportsTheScaleOfEachAxis
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 100, 100 }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:0.25 translationX:960.0 translationY:-540.0];

	XCTAssertEqualWithAccuracy(tile.pixelScale.x, 0.5f, 1e-6f);
	XCTAssertEqualWithAccuracy(tile.pixelScale.y, 0.25f, 1e-6f);
}

/*! @abstract pixelScale is positive for an image whose pixel y increases downward. */
- (void)testPixelScaleIsPositiveForAMirroredImage
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 640, 360 }];
	tile.imageOrigin = kFxImageOrigin_TOP_LEFT;
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:-0.5 translationX:320.0 translationY:180.0];

	XCTAssertEqualWithAccuracy(tile.pixelScale.x, 0.5f, 1e-6f);
	XCTAssertEqualWithAccuracy(tile.pixelScale.y, 0.5f, 1e-6f);
}

/*! @abstract pixelScale measures the length of each image-space axis under a rotation. */
- (void)testPixelScaleMeasuresTheAxesOfARotatedImage
{
	Matrix44Data quarterTurn = {
		{ 0.0, -3.0, 0.0, 7.0 },
		{ 2.0, 0.0, 0.0, 9.0 },
		{ 0.0, 0.0, 1.0, 0.0 },
		{ 0.0, 0.0, 0.0, 1.0 },
	};
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 100, 100 }];
	tile.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:quarterTurn];

	XCTAssertEqualWithAccuracy(tile.pixelScale.x, 2.0f, 1e-6f);
	XCTAssertEqualWithAccuracy(tile.pixelScale.y, 3.0f, 1e-6f);
}

/*! @abstract pixelScale is 1 along both axes when the tile carries no pixel transform. */
- (void)testPixelScaleIsOneWithoutAPixelTransform
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 64, 64 }];
	tile.pixelTransform = nil;

	XCTAssertEqual(tile.pixelScale.x, 1.0f);
	XCTAssertEqual(tile.pixelScale.y, 1.0f);
}

/*! @abstract A length multiplied by pixelScale spans the pixels its image-space length maps to. */
- (void)testPixelScaleConvertsALengthToPixels
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 1920, 1080 }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:0.5 translationX:960.0 translationY:540.0];

	CGPoint start = [tile pixelPointFromImagePoint:CGPointMake(-30.0, 12.0)];
	CGPoint end = [tile pixelPointFromImagePoint:CGPointMake(-10.0, 12.0)];

	XCTAssertEqualWithAccuracy(20.0f * tile.pixelScale.x, end.x - start.x, 1e-4);
}

#pragma mark Compositing

/*! @abstract A nil overlay composites nothing and succeeds. */
- (void)testCompositingANilOverlaySucceeds
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = [NSError errorWithDomain:@"unset" code:0 userInfo:nil];

	XCTAssertTrue([tile fxg_compositeCIImage:(CIImage * _Nonnull)nil opacity:1.0 error:&error]);
	XCTAssertEqualObjects(error.domain, @"unset", @"a nil overlay leaves the error untouched");
}

/*! @abstract Compositing onto a tile with no backing Metal device reports the no-device error. */
- (void)testCompositingWithoutADeviceReportsTheNoDeviceError
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	tile.deviceRegistryID = 0xFEEDFACEDEADBEEFULL;
	CIImage *overlay = [CIImage imageWithColor:CIColor.redColor];
	NSError *error = nil;

	BOOL composited = [tile fxg_compositeCIImage:overlay opacity:1.0 error:&error];

	XCTAssertFalse(composited);
	XCTAssertEqualObjects(error.domain, FxGripPlugErrorDomain);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_WatermarkNoDevice);
}

/*! @abstract An opaque overlay composites into the tile's own texture, changing its pixels. */
- (void)testCompositingAnOverlayWritesTheTileTexture
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 16, 16 }
												 pixelFormat:kCVPixelFormatType_32BGRA
													  device:self.device];
	CIImage *overlay = [[CIImage imageWithColor:CIColor.redColor]
						imageByCroppingToRect:CGRectMake(0.0, 0.0, 16.0, 16.0)];
	NSError *error = nil;

	BOOL composited = [tile fxg_compositeCIImage:overlay opacity:1.0 error:&error];

	XCTAssertTrue(composited, @"%@", error);
	XCTAssertNil(error);

	uint8_t blue = 0, green = 0, red = 0;
	[self readTile:tile blue:&blue green:&green red:&red];

	XCTAssertGreaterThan(red, (uint8_t)200, @"the red overlay reaches the surface");
	XCTAssertLessThan(green, (uint8_t)64);
	XCTAssertLessThan(blue, (uint8_t)64);
}

/*! @abstract A fully transparent overlay leaves the tile's existing pixels in place. */
- (void)testCompositingATransparentOverlayLeavesTheTileUnchanged
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 16, 16 }
												 pixelFormat:kCVPixelFormatType_32BGRA
													  device:self.device];
	[self fillTile:tile blue:0 green:255 red:0 alpha:255];
	CIImage *overlay = [[CIImage imageWithColor:[CIColor colorWithRed:0.0 green:0.0 blue:0.0 alpha:0.0]]
						imageByCroppingToRect:CGRectMake(0.0, 0.0, 16.0, 16.0)];
	NSError *error = nil;

	BOOL composited = [tile fxg_compositeCIImage:overlay opacity:1.0 error:&error];

	uint8_t blue = 0, green = 0, red = 0;
	[self readTile:tile blue:&blue green:&green red:&red];

	XCTAssertTrue(composited, @"%@", error);
	XCTAssertGreaterThan(green, (uint8_t)128, @"a transparent overlay must not erase the tile's own pixels");
	XCTAssertLessThan(red, (uint8_t)128);
	XCTAssertLessThan(blue, (uint8_t)128);
}

/*! @abstract Drawing text rasterizes and composites it onto the tile's texture. */
- (void)testDrawingTextCompositesOntoTheTile
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 128, 64 }
												 pixelFormat:kCVPixelFormatType_32BGRA
													  device:self.device];
	NSDictionary<NSAttributedStringKey, id> *attributes = @{
		NSFontAttributeName: [NSFont systemFontOfSize:24.0],
		NSForegroundColorAttributeName: NSColor.whiteColor,
	};
	NSError *error = nil;

	BOOL drawn = [tile fxg_drawText:@"Fx" attributes:attributes atPixelPoint:CGPointMake(4.0, 4.0) error:&error];

	XCTAssertTrue(drawn, @"%@", error);
	XCTAssertNil(error);
}

/*! @abstract Text that rasterizes to nothing reports the render error and composites nothing. */
- (void)testDrawingEmptyTextReportsTheRenderError
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 32, 32 }
												 pixelFormat:kCVPixelFormatType_32BGRA
													  device:self.device];
	NSError *error = nil;

	BOOL drawn = [tile fxg_drawText:@"" attributes:@{} atPixelPoint:CGPointZero error:&error];

	XCTAssertFalse(drawn);
	XCTAssertEqualObjects(error.domain, FxGripPlugErrorDomain);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_WatermarkRender);
}

#pragma mark The upright image

/*! @abstract The Core Image form of a tile has the picture's bottom row at y = 0 for each row order. */
- (void)testTheCoreImageFormIsUprightForEachImageOrigin
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	CIContext *context = [CIContext contextWithOptions:@{ kCIContextWorkingColorSpace: NSNull.null }];
	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		const FxRect bounds = { 0, 0, 16, 8 };
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 1.0f }];
		tile.imageOrigin = origin.unsignedIntegerValue;
		// Red marks the picture's lowest row.
		const NSUInteger row = tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? 7 : 0;
		simd_float4 red[16];
		for (NSUInteger column = 0; column < 16; column++) {
			red[column] = (simd_float4){ 1.0f, 0.0f, 0.0f, 1.0f };
		}
		[tile.metalTexture replaceRegion:MTLRegionMake2D(0, row, 16, 1) mipmapLevel:0 withBytes:red bytesPerRow:sizeof(red)];

		CIImage *image = tile.fxg_CIImage;
		XCTAssertTrue(CGRectEqualToRect(image.extent, CGRectMake(0, 0, 16, 8)));
		simd_float4 lowest = { 0 }, highest = { 0 };
		[context render:image toBitmap:&lowest rowBytes:sizeof(lowest) bounds:CGRectMake(3, 0, 1, 1) format:kCIFormatRGBAf colorSpace:nil];
		[context render:image toBitmap:&highest rowBytes:sizeof(highest) bounds:CGRectMake(3, 7, 1, 1) format:kCIFormatRGBAf colorSpace:nil];
		XCTAssertGreaterThan(lowest.x, 0.9f, @"origin %@", origin);
		XCTAssertLessThan(highest.x, 0.1f, @"origin %@", origin);
	}
}

/*! @abstract A frame of an analysis declares a bottom-left origin and counts its rows downward. */
- (void)testTheCoreImageFormOfAnAnalysisFrameIsUpright
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 16, 8 };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 1.0f }];
	tile.imageOrigin = kFxImageOrigin_BOTTOM_LEFT;
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 scaleY:-1.0 translationX:8.0 translationY:4.0];
	XCTAssertTrue(tile.firstRowIsTop);
	// Red marks the picture's lowest row, which the surface stores last.
	simd_float4 red[16];
	for (NSUInteger column = 0; column < 16; column++) {
		red[column] = (simd_float4){ 1.0f, 0.0f, 0.0f, 1.0f };
	}
	[tile.metalTexture replaceRegion:MTLRegionMake2D(0, 7, 16, 1) mipmapLevel:0 withBytes:red bytesPerRow:sizeof(red)];

	CIContext *context = [CIContext contextWithOptions:@{ kCIContextWorkingColorSpace: NSNull.null }];
	simd_float4 lowest = { 0 };
	[context render:tile.fxg_CIImage toBitmap:&lowest rowBytes:sizeof(lowest) bounds:CGRectMake(3, 0, 1, 1) format:kCIFormatRGBAf colorSpace:nil];
	XCTAssertGreaterThan(lowest.x, 0.9f);
}

/*! @abstract A tile without a surface has no Core Image form. */
- (void)testATileWithoutASurfaceHasNoCoreImageForm
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	XCTAssertNil(tile.fxg_CIImage);
}

#pragma mark Placed text

- (NSAttributedString *)styledText:(NSString *)text
{
	return [FxGripTextImage attributedStringWithText:text fontName:@"Menlo" fontSize:32.0 color:(FxGripColor){ 1.0, 1.0, 1.0, 1.0 } tightLines:YES];
}

/*! A 128 bit float tile of an image, filled with one color. */
- (FxImageTile *)floatTileWithBounds:(FxRect)tileBounds imageBounds:(FxRect)imageBounds color:(simd_float4)color
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:tileBounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:self.device];
	tile.imagePixelBounds = imageBounds;
	id<MTLTexture> texture = tile.metalTexture;
	NSMutableData *pixels = [NSMutableData dataWithLength:texture.width * texture.height * sizeof(simd_float4)];
	simd_float4 *pixel = pixels.mutableBytes;
	for (NSUInteger index = 0; index < texture.width * texture.height; index++) {
		pixel[index] = color;
	}
	[texture replaceRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0 withBytes:pixels.bytes bytesPerRow:texture.width * sizeof(simd_float4)];
	return tile;
}

/*! The color of a float tile at a texture column and row. */
- (simd_float4)colorOfTile:(FxImageTile *)tile column:(NSUInteger)column row:(NSUInteger)row
{
	simd_float4 color = { 0.0f, 0.0f, 0.0f, 0.0f };
	[tile.metalTexture getBytes:&color bytesPerRow:sizeof(color) fromRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0];
	return color;
}

/*! The texture row of a tile with the most red. */
- (NSUInteger)brightestRowOfTile:(FxImageTile *)tile
{
	id<MTLTexture> texture = tile.metalTexture;
	NSUInteger brightest = 0;
	float most = -1.0f;
	for (NSUInteger row = 0; row < texture.height; row++) {
		float sum = 0.0f;
		for (NSUInteger column = 0; column < texture.width; column++) {
			sum += [self colorOfTile:tile column:column row:row].x;
		}
		if (sum > most) {
			most = sum;
			brightest = row;
		}
	}
	return brightest;
}

/*! @abstract The text rectangle is centered on the point and follows the image's origin and render scale. */
- (void)testTheTextRectangleFollowsTheImageOriginAndScale
{
	NSAttributedString *text = [self styledText:@"Fx"];
	CGSize size = [FxGripTextImage sizeOfAttributedString:text];
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ -100, -50, 100, 50 }];

	CGRect full = [tile fxg_pixelRectForAttributedString:text centeredAtPoint:CGPointMake(0.25, 0.75)];
	XCTAssertEqualWithAccuracy(CGRectGetMidX(full), -50.0, 1.0e-6);
	XCTAssertEqualWithAccuracy(CGRectGetMidY(full), 25.0, 1.0e-6);
	XCTAssertEqualWithAccuracy(full.size.width, size.width, 1.0e-6);
	XCTAssertEqualWithAccuracy(full.size.height, size.height, 1.0e-6);

	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:0.5 scaleY:0.25 translationX:0.0 translationY:0.0];
	CGRect scaled = [tile fxg_pixelRectForAttributedString:text centeredAtPoint:CGPointMake(0.25, 0.75)];
	XCTAssertEqualWithAccuracy(CGRectGetMidX(scaled), -50.0, 1.0e-6);
	XCTAssertEqualWithAccuracy(scaled.size.width, size.width * 0.5, 1.0e-4);
	XCTAssertEqualWithAccuracy(scaled.size.height, size.height * 0.25, 1.0e-4);
}

/*! @abstract An image whose pixel y increases downward places a high point at a low y. */
- (void)testTheTextRectangleFollowsAMirroredImage
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 200, 100 }];
	tile.imageOrigin = kFxImageOrigin_TOP_LEFT;
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:1.0 scaleY:-1.0 translationX:0.0 translationY:0.0];

	CGRect rect = [tile fxg_pixelRectForAttributedString:[self styledText:@"Fx"] centeredAtPoint:CGPointMake(0.5, 0.9)];
	XCTAssertEqualWithAccuracy(CGRectGetMidY(rect), 10.0, 1.0e-6);
}

/*! @abstract Text draws upright for each row order: the bar of an L lands at the bottom of the rectangle. */
- (void)testDrawnTextIsUprightForEachImageOrigin
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	NSAttributedString *text = [self styledText:@"L"];
	CGSize size = [FxGripTextImage sizeOfAttributedString:text];
	const FxRect bounds = { 0, 0, (SInt32)size.width, (SInt32)size.height };

	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 0.0f }];
		tile.imageOrigin = origin.unsignedIntegerValue;
		NSError *error = nil;
		XCTAssertTrue([tile fxg_drawAttributedString:text inPixelRect:CGRectMake(0.0, 0.0, size.width, size.height)
										   colorInfo:kFxImageColorInfo_RGB_LINEAR error:&error], @"%@", error);
		NSUInteger bar = [self brightestRowOfTile:tile];
		if (origin.unsignedIntegerValue == kFxImageOrigin_TOP_LEFT) {
			XCTAssertGreaterThan(bar, tile.metalTexture.height / 2);
		} else {
			XCTAssertLessThan(bar, tile.metalTexture.height / 2);
		}
	}
}

/*! @abstract The picture outside the text keeps values above 1, and the text's alpha blends with the picture under it. */
- (void)testDrawnTextKeepsAHighDynamicRangePicture
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 96, 64 };
	NSAttributedString *text = [FxGripTextImage attributedStringWithText:@"\u2588" fontName:@"Menlo" fontSize:40.0
																  color:(FxGripColor){ 0.0, 1.0, 0.0, 0.5 } tightLines:YES];
	for (NSNumber *colorInfo in @[ @(kFxImageColorInfo_RGB_LINEAR), @(kFxImageColorInfo_RGB_GAMMA_VIDEO) ]) {
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 4.0f, 0.0f, 0.0f, 1.0f }];
		CGRect rect = [tile fxg_pixelRectForAttributedString:text centeredAtPoint:CGPointMake(0.5, 0.5)];
		NSError *error = nil;
		XCTAssertTrue([tile fxg_drawAttributedString:text inPixelRect:rect colorInfo:colorInfo.unsignedIntegerValue error:&error], @"%@", error);

		XCTAssertEqual([self colorOfTile:tile column:2 row:2].x, 4.0f);
		simd_float4 middle = [self colorOfTile:tile column:48 row:32];
		XCTAssertEqualWithAccuracy(middle.x, 2.0f, 0.02f);
		XCTAssertEqualWithAccuracy(middle.y, 0.5f, 0.01f);
		XCTAssertEqualWithAccuracy(middle.w, 1.0f, 0.01f);
	}
}

/*! @abstract Two tiles of one image show the same text as the whole image, with no seam. */
- (void)testTilesShowTheirOwnPartOfTheText
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect image = { -48, -32, 48, 32 };
	const FxRect left = { -48, -32, 0, 32 };
	const FxRect right = { 0, -32, 48, 32 };
	const simd_float4 clear = { 0.0f, 0.0f, 0.0f, 0.0f };
	NSAttributedString *text = [self styledText:@"Grip"];
	FxImageTile *whole = [self floatTileWithBounds:image imageBounds:image color:clear];
	FxImageTile *leftTile = [self floatTileWithBounds:left imageBounds:image color:clear];
	FxImageTile *rightTile = [self floatTileWithBounds:right imageBounds:image color:clear];
	CGRect rect = [whole fxg_pixelRectForAttributedString:text centeredAtPoint:CGPointMake(0.5, 0.5)];
	for (FxImageTile *tile in @[ whole, leftTile, rightTile ]) {
		XCTAssertTrue([tile fxg_drawAttributedString:text inPixelRect:rect colorInfo:kFxImageColorInfo_RGB_LINEAR error:NULL]);
	}

	float ink = 0.0f;
	for (NSUInteger row = 0; row < 64; row++) {
		for (NSUInteger column = 0; column < 96; column++) {
			float expected = [self colorOfTile:whole column:column row:row].w;
			float actual = column < 48 ? [self colorOfTile:leftTile column:column row:row].w : [self colorOfTile:rightTile column:column - 48 row:row].w;
			XCTAssertEqualWithAccuracy(actual, expected, 0.01f, @"column %lu row %lu", (unsigned long)column, (unsigned long)row);
			ink += expected;
		}
	}
	XCTAssertGreaterThan(ink, 100.0f);
}

/*! @abstract No text draws nothing and succeeds; a tile with no device reports the error. */
- (void)testDrawingPlacedTextReportsAMissingDevice
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 32, 32 }];
	tile.deviceRegistryID = 0;
	NSError *error = nil;
	XCTAssertTrue([tile fxg_drawAttributedString:[[NSAttributedString alloc] init] inPixelRect:CGRectMake(0.0, 0.0, 8.0, 8.0) colorInfo:kFxImageColorInfo_RGB_LINEAR error:&error]);
	XCTAssertNil(error);
	XCTAssertFalse([tile fxg_drawAttributedString:[self styledText:@"Fx"] inPixelRect:CGRectMake(0.0, 0.0, 8.0, 8.0) colorInfo:kFxImageColorInfo_RGB_LINEAR error:&error]);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_WatermarkNoDevice);
}

#pragma mark Compositing depth and color

/*! Gives a tile a named color space, as a host does. */
- (void)setColorSpaceNamed:(CFStringRef)name ofTile:(FxImageTile *)tile
{
	CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(name);
	tile.colorSpace = colorSpace;
	CGColorSpaceRelease(colorSpace);
}

/*! An overlay of one sRGB color in a rectangle of the texture. */
- (CIImage *)overlayWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha inRect:(CGRect)rect
{
	return [[CIImage imageWithColor:[CIColor colorWithRed:red green:green blue:blue alpha:alpha]] imageByCroppingToRect:rect];
}

- (void)assertTile:(FxImageTile *)tile column:(NSUInteger)column row:(NSUInteger)row isColor:(simd_float4)expected accuracy:(float)accuracy
{
	simd_float4 color = [self colorOfTile:tile column:column row:row];
	XCTAssertEqualWithAccuracy(color.x, expected.x, accuracy, @"red");
	XCTAssertEqualWithAccuracy(color.y, expected.y, accuracy, @"green");
	XCTAssertEqualWithAccuracy(color.z, expected.z, accuracy, @"blue");
	XCTAssertEqualWithAccuracy(color.w, expected.w, accuracy, @"alpha");
}

/*! @abstract The picture beside an overlay keeps its exact values, above 1 and between 8-bit steps. */
- (void)testCompositingKeepsTheExactPictureBesideTheOverlay
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 32, 16 };
	const simd_float4 picture = { 4.0f, 0.5012345f, -0.25f, 1.0f };
	for (NSString *name in @[ (__bridge NSString *)kCGColorSpaceExtendedLinearSRGB, (__bridge NSString *)kCGColorSpaceITUR_709, (__bridge NSString *)kCGColorSpaceExtendedLinearITUR_2020 ]) {
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:picture];
		[self setColorSpaceNamed:(__bridge CFStringRef)name ofTile:tile];
		NSError *error = nil;
		XCTAssertTrue([tile fxg_compositeCIImage:[self overlayWithRed:1.0 green:1.0 blue:1.0 alpha:1.0 inRect:CGRectMake(0.0, 0.0, 8.0, 16.0)]
										 opacity:1.0 error:&error], @"%@", error);
		[self assertTile:tile column:20 row:8 isColor:picture accuracy:0.0f];
		[self assertTile:tile column:4 row:8 isColor:(simd_float4){ 1.0f, 1.0f, 1.0f, 1.0f } accuracy:0.01f];
	}
}

/*! @abstract An overlay's color is converted to the tile's color space; a tile with none takes sRGB values. */
- (void)testCompositingConvertsTheOverlayToTheTilesColorSpace
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 16, 16 };
	CIImage *overlay = [self overlayWithRed:0.5 green:0.5 blue:0.5 alpha:1.0 inRect:CGRectMake(0.0, 0.0, 16.0, 16.0)];

	FxImageTile *linear = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 1.0f }];
	[self setColorSpaceNamed:kCGColorSpaceExtendedLinearSRGB ofTile:linear];
	XCTAssertTrue([linear fxg_compositeCIImage:overlay opacity:1.0 error:NULL]);
	[self assertTile:linear column:8 row:8 isColor:(simd_float4){ 0.2140f, 0.2140f, 0.2140f, 1.0f } accuracy:0.003f];

	FxImageTile *unknown = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 1.0f }];
	XCTAssertTrue([unknown fxg_compositeCIImage:overlay opacity:1.0 error:NULL]);
	[self assertTile:unknown column:8 row:8 isColor:(simd_float4){ 0.5f, 0.5f, 0.5f, 1.0f } accuracy:0.003f];
}

/*! @abstract Opacity scales the overlay's own alpha, and the overlay blends with a picture above 1. */
- (void)testCompositingScalesTheOverlayByItsOpacity
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 16, 16 };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 4.0f, 0.0f, 0.0f, 1.0f }];
	[self setColorSpaceNamed:kCGColorSpaceExtendedLinearSRGB ofTile:tile];
	CIImage *overlay = [self overlayWithRed:0.0 green:1.0 blue:0.0 alpha:0.5 inRect:CGRectMake(0.0, 0.0, 16.0, 16.0)];

	XCTAssertTrue([tile fxg_compositeCIImage:overlay opacity:0.5 error:NULL]);
	[self assertTile:tile column:8 row:8 isColor:(simd_float4){ 3.0f, 0.25f, 0.0f, 1.0f } accuracy:0.01f];
}

/*! @abstract An overlay's y counts up from the bottom of the picture for each row order. */
- (void)testCompositingPlacesTheOverlayFromTheBottomLeft
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 16, 16 };
	const simd_float4 black = { 0.0f, 0.0f, 0.0f, 1.0f };
	const simd_float4 white = { 1.0f, 1.0f, 1.0f, 1.0f };
	CIImage *overlay = [self overlayWithRed:1.0 green:1.0 blue:1.0 alpha:1.0 inRect:CGRectMake(2.0, 1.0, 3.0, 2.0)];
	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:black];
		tile.imageOrigin = origin.unsignedIntegerValue;
		XCTAssertTrue([tile fxg_compositeCIImage:overlay opacity:1.0 error:NULL]);
		BOOL topFirst = origin.unsignedIntegerValue == kFxImageOrigin_TOP_LEFT;
		for (NSUInteger y = 0; y < 5; y++) {
			NSUInteger row = topFirst ? 15 - y : y;
			[self assertTile:tile column:1 row:row isColor:black accuracy:0.0f];
			[self assertTile:tile column:2 row:row isColor:(y == 1 || y == 2) ? white : black accuracy:0.01f];
			[self assertTile:tile column:4 row:row isColor:(y == 1 || y == 2) ? white : black accuracy:0.01f];
			[self assertTile:tile column:5 row:row isColor:black accuracy:0.0f];
		}
	}
}

/*! @abstract An overlay beside the tile draws nothing and succeeds. */
- (void)testCompositingAnOverlayBesideTheTileLeavesThePicture
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 16, 16 };
	const simd_float4 picture = { 0.3f, 0.6f, 0.9f, 1.0f };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:picture];
	NSError *error = nil;
	XCTAssertTrue([tile fxg_compositeCIImage:[self overlayWithRed:1.0 green:0.0 blue:0.0 alpha:1.0 inRect:CGRectMake(40.0, 0.0, 8.0, 8.0)] opacity:1.0 error:&error]);
	XCTAssertNil(error);
	[self assertTile:tile column:8 row:8 isColor:picture accuracy:0.0f];
}

/*! @abstract Text drawn at a point is upright, takes its color, and leaves the picture beside it exact. */
- (void)testDrawingTextKeepsTheExactPictureBesideTheText
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 96, 64 };
	const simd_float4 picture = { 2.5f, 0.5012345f, 0.0f, 1.0f };
	NSDictionary<NSAttributedStringKey, id> *attributes = @{
		NSFontAttributeName: [NSFont fontWithName:@"Menlo" size:32.0],
		NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.5 green:0.5 blue:0.5 alpha:1.0],
	};
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:picture];
	[self setColorSpaceNamed:kCGColorSpaceExtendedLinearSRGB ofTile:tile];
	NSError *error = nil;
	XCTAssertTrue([tile fxg_drawText:@"\u2588" attributes:attributes atPixelPoint:CGPointMake(40.0, 10.0) error:&error], @"%@", error);
	[self assertTile:tile column:5 row:30 isColor:picture accuracy:0.0f];
	[self assertTile:tile column:90 row:30 isColor:picture accuracy:0.0f];
	[self assertTile:tile column:48 row:30 isColor:(simd_float4){ 0.2140f, 0.2140f, 0.2140f, 1.0f } accuracy:0.006f];

	FxImageTile *letter = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 1.0f }];
	XCTAssertTrue([letter fxg_drawText:@"L" attributes:attributes atPixelPoint:CGPointMake(8.0, 0.0) error:&error], @"%@", error);
	XCTAssertLessThan([self brightestRowOfTile:letter], (NSUInteger)18, @"the bar is at the bottom of the letter");
}

/*! @abstract A watermark blends at its opacity and leaves the picture beside it exact. */
- (void)testAWatermarkKeepsTheExactPictureBesideIt
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 160, 90 };
	const simd_float4 picture = { 3.0f, 0.5012345f, 0.0f, 1.0f };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:picture];
	[self setColorSpaceNamed:kCGColorSpaceExtendedLinearSRGB ofTile:tile];
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"\u2588\u2588"];
	configuration.fontName = @"Menlo";
	configuration.fontSize = 40.0;
	configuration.style = FxGripWatermarkStyleSingle;
	configuration.opacity = 0.5;
	NSError *error = nil;
	XCTAssertTrue([[FxGripWatermark watermarkWithConfiguration:configuration] renderOntoImageTile:tile error:&error], @"%@", error);

	[self assertTile:tile column:3 row:3 isColor:picture accuracy:0.0f];
	[self assertTile:tile column:156 row:86 isColor:picture accuracy:0.0f];
	[self assertTile:tile column:80 row:45 isColor:(simd_float4){ 2.0f, 0.7506f, 0.5f, 1.0f } accuracy:0.02f];
}

/*! Where a watermark's ink lies on a 480 by 272 picture, in units of the picture. */
typedef struct {
	double area;	/*!< The summed alpha. */
	double x, y;	/*!< The center of the ink. */
	double spreadX, spreadY;	/*!< The standard deviation of the ink around its center. */
	double left, bottom;	/*!< The first column and row with ink. */
} FxGripInkMeasure;

/*! The ink of a watermark drawn on a clear 480 by 272 picture that the host renders at a scale. */
- (FxGripInkMeasure)inkOfWatermark:(FxGripWatermarkConfiguration *)configuration scaleX:(double)scaleX scaleY:(double)scaleY
{
	const FxRect bounds = { 0, 0, (SInt32)lround(480.0 * scaleX), (SInt32)lround(272.0 * scaleY) };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 0.0f }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:scaleX scaleY:scaleY translationX:0.0 translationY:0.0];
	NSError *error = nil;
	XCTAssertTrue([[FxGripWatermark watermarkWithConfiguration:configuration] renderOntoImageTile:tile error:&error], @"%@", error);

	const NSUInteger width = tile.metalTexture.width, height = tile.metalTexture.height;
	NSMutableData *pixels = [NSMutableData dataWithLength:width * height * sizeof(simd_float4)];
	[tile.metalTexture getBytes:pixels.mutableBytes bytesPerRow:width * sizeof(simd_float4) fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
	const simd_float4 *pixel = pixels.bytes;
	double sum = 0.0, sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumYY = 0.0;
	double left = 480.0, bottom = 272.0;
	for (NSUInteger row = 0; row < height; row++) {
		for (NSUInteger column = 0; column < width; column++) {
			const double ink = pixel[row * width + column].w;
			const double x = (column + 0.5) / scaleX, y = (row + 0.5) / scaleY;
			sum += ink;
			sumX += ink * x;
			sumY += ink * y;
			sumXX += ink * x * x;
			sumYY += ink * y * y;
			if (ink > 0.5) {
				left = MIN(left, column / scaleX);
				bottom = MIN(bottom, row / scaleY);
			}
		}
	}
	XCTAssertGreaterThan(sum, 1.0, @"the watermark draws");
	const double x = sumX / sum, y = sumY / sum;
	return (FxGripInkMeasure){
		.area = sum / (scaleX * scaleY), .x = x, .y = y,
		.spreadX = sqrt(sumXX / sum - x * x), .spreadY = sqrt(sumYY / sum - y * y),
		.left = left, .bottom = bottom,
	};
}

/*! Two renders agree when the ink has the same area, spread, and place. Core Image moves an overlay with a fractional
	edge to a whole pixel, so each render may be off by one of its own pixels. Half a unit allows for the edges of the letters. */
- (void)assertInk:(FxGripInkMeasure)ink matches:(FxGripInkMeasure)full atScale:(double)scale message:(NSString *)message
{
	const double offset = 1.5 + 1.0 / scale;
	XCTAssertEqualWithAccuracy(ink.area / full.area, 1.0, 0.03, @"area, %@", message);
	XCTAssertEqualWithAccuracy(ink.spreadX / full.spreadX, 1.0, 0.03, @"width, %@", message);
	XCTAssertEqualWithAccuracy(ink.spreadY / full.spreadY, 1.0, 0.03, @"height, %@", message);
	XCTAssertEqualWithAccuracy(ink.x, full.x, offset, @"x, %@", message);
	XCTAssertEqualWithAccuracy(ink.y, full.y, offset, @"y, %@", message);
	XCTAssertEqualWithAccuracy(ink.left, full.left, offset + 1.0, @"left edge, %@", message);
	XCTAssertEqualWithAccuracy(ink.bottom, full.bottom, offset + 1.0, @"bottom edge, %@", message);
}

/*! A watermark in one style, with a blurred shadow. */
- (FxGripWatermarkConfiguration *)watermarkInStyle:(FxGripWatermarkStyle)style
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"TRIAL"];
	configuration.style = style;
	configuration.opacity = 1.0;
	configuration.angleDegrees = 10.0;
	configuration.fontSize = 60.0;
	configuration.tileSpacing = CGSizeMake(40.0, 24.0);
	configuration.inset = 36.0;
	configuration.shadowColor = NSColor.blueColor;
	configuration.blur = 8.0;
	return configuration;
}

/*! @abstract One placement of the text covers the same part of the picture at reduced and enlarged render resolutions. */
- (void)testAWatermarkCoversTheSamePartOfThePictureAtEachResolution
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	for (NSNumber *style in @[ @(FxGripWatermarkStyleSingle), @(FxGripWatermarkStyleBanner), @(FxGripWatermarkStyleCorner) ]) {
		FxGripWatermarkConfiguration *configuration = [self watermarkInStyle:style.integerValue];
		FxGripInkMeasure full = [self inkOfWatermark:configuration scaleX:1.0 scaleY:1.0];
		for (NSNumber *scale in @[ @0.25, @0.5, @0.75, @3.0 ]) {
			FxGripInkMeasure ink = [self inkOfWatermark:configuration scaleX:scale.doubleValue scaleY:scale.doubleValue];
			[self assertInk:ink matches:full atScale:scale.doubleValue message:[NSString stringWithFormat:@"style %@ at scale %@", style, scale]];
		}
	}
}

/*! The watermark's alpha on the picture at a scale, averaged to a 60 by 34 grid. */
- (NSArray<NSNumber *> *)gridOfWatermark:(FxGripWatermarkConfiguration *)configuration scale:(double)scale
{
	const FxRect bounds = { 0, 0, (SInt32)lround(480.0 * scale), (SInt32)lround(272.0 * scale) };
	FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:(simd_float4){ 0.0f, 0.0f, 0.0f, 0.0f }];
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScale:scale];
	XCTAssertTrue([[FxGripWatermark watermarkWithConfiguration:configuration] renderOntoImageTile:tile error:NULL]);
	const NSUInteger width = tile.metalTexture.width, height = tile.metalTexture.height;
	NSMutableData *pixels = [NSMutableData dataWithLength:width * height * sizeof(simd_float4)];
	[tile.metalTexture getBytes:pixels.mutableBytes bytesPerRow:width * sizeof(simd_float4) fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
	const simd_float4 *pixel = pixels.bytes;
	const NSUInteger side = width / 60;
	NSMutableArray<NSNumber *> *grid = [NSMutableArray array];
	for (NSUInteger cell = 0; cell < 60 * 34; cell++) {
		double sum = 0.0;
		for (NSUInteger index = 0; index < side * side; index++) {
			sum += pixel[(cell / 60 * side + index / side) * width + cell % 60 * side + index % side].w;
		}
		[grid addObject:@(sum / (side * side))];
	}
	return grid;
}

/*! @abstract The repeats of a tiled watermark stay in place at each render resolution, with no drift toward the edges. */
- (void)testTheRepeatsOfATiledWatermarkStayInPlaceAtEachResolution
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripWatermarkConfiguration *configuration = [self watermarkInStyle:FxGripWatermarkStyleDiagonalTiled];
	NSArray<NSNumber *> *full = [self gridOfWatermark:configuration scale:1.0];
	const double sum = [[full valueForKeyPath:@"@sum.self"] doubleValue];
	XCTAssertGreaterThan(sum, 1.0);
	for (NSNumber *scale in @[ @0.25, @0.5, @0.75, @3.0 ]) {
		NSArray<NSNumber *> *grid = [self gridOfWatermark:configuration scale:scale.doubleValue];
		double difference = 0.0;
		for (NSUInteger index = 0; index < full.count; index++) {
			difference += fabs(grid[index].doubleValue - full[index].doubleValue);
		}
		XCTAssertLessThan(difference / sum, 0.06, @"scale %@", scale);
	}
}

/*! @abstract The inset keeps a corner watermark the same distance from the picture's edges at half resolution. */
- (void)testTheInsetOfACornerWatermarkFollowsTheResolution
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripWatermarkConfiguration *configuration = [self watermarkInStyle:FxGripWatermarkStyleCorner];
	configuration.text = @"\u2588";
	configuration.fontName = @"Menlo";
	configuration.shadowColor = nil;
	configuration.corner = FxGripWatermarkCornerBottomLeft;
	FxGripInkMeasure full = [self inkOfWatermark:configuration scaleX:1.0 scaleY:1.0];
	FxGripInkMeasure half = [self inkOfWatermark:configuration scaleX:0.5 scaleY:0.5];
	XCTAssertEqualWithAccuracy(full.left, 36.0, 1.0);
	XCTAssertEqualWithAccuracy(half.left, full.left, 2.0);
	XCTAssertEqualWithAccuracy(half.bottom, full.bottom, 2.0);
}

/*! @abstract The larger scale of the two axes sets the size, so non-square pixels leave the letters' proportions in pixels. */
- (void)testAWatermarkTakesTheLargerScaleOfTheTwoAxes
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripWatermarkConfiguration *configuration = [self watermarkInStyle:FxGripWatermarkStyleCorner];
	FxGripInkMeasure full = [self inkOfWatermark:configuration scaleX:1.0 scaleY:1.0];
	const simd_double2 scales[2] = { { 0.75, 1.0 }, { 1.0, 0.75 } };
	for (NSUInteger index = 0; index < 2; index++) {
		const simd_double2 scale = scales[index];
		FxGripInkMeasure ink = [self inkOfWatermark:configuration scaleX:scale.x scaleY:scale.y];
		XCTAssertEqualWithAccuracy(ink.spreadX * scale.x, full.spreadX, 1.0);
		XCTAssertEqualWithAccuracy(ink.spreadY * scale.y, full.spreadY, 1.0);
		FxGripInkMeasure half = [self inkOfWatermark:configuration scaleX:scale.x / 2.0 scaleY:scale.y / 2.0];
		[self assertInk:half matches:ink atScale:MIN(scale.x, scale.y) / 2.0 message:@"half of a non-square picture"];
	}
}

/*! @abstract A linear tile whose color space carries a transfer curve, as a host reports it, takes linear values. */
- (void)testDrawingOnALinearTileIgnoresTheTransferCurveOfItsColorSpace
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	const FxRect bounds = { 0, 0, 96, 64 };
	const simd_float4 black = { 0.0f, 0.0f, 0.0f, 1.0f };
	const simd_float4 linearGray = { 0.2140f, 0.2140f, 0.2140f, 1.0f };
	NSColor *gray = [NSColor colorWithSRGBRed:0.5 green:0.5 blue:0.5 alpha:1.0];
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"\u2588\u2588"];
	configuration.fontName = @"Menlo";
	configuration.fontSize = 40.0;
	configuration.style = FxGripWatermarkStyleSingle;
	configuration.opacity = 1.0;
	configuration.color = gray;
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:configuration];
	NSDictionary<NSAttributedStringKey, id> *attributes = @{ NSFontAttributeName: [NSFont fontWithName:@"Menlo" size:40.0], NSForegroundColorAttributeName: gray };

	for (NSString *name in @[ (__bridge NSString *)kCGColorSpaceSRGB, (__bridge NSString *)kCGColorSpaceITUR_2020, (__bridge NSString *)kCGColorSpaceExtendedLinearSRGB ]) {
		FxImageTile *tile = [self floatTileWithBounds:bounds imageBounds:bounds color:black];
		[self setColorSpaceNamed:(__bridge CFStringRef)name ofTile:tile];
		XCTAssertTrue([tile fxg_drawText:@"\u2588" attributes:attributes atPixelPoint:CGPointMake(30.0, 5.0) colorInfo:kFxImageColorInfo_RGB_LINEAR error:NULL]);
		[self assertTile:tile column:42 row:28 isColor:linearGray accuracy:0.006f];

		tile = [self floatTileWithBounds:bounds imageBounds:bounds color:black];
		[self setColorSpaceNamed:(__bridge CFStringRef)name ofTile:tile];
		XCTAssertTrue([watermark renderOntoImageTile:tile colorInfo:kFxImageColorInfo_RGB_LINEAR error:NULL]);
		[self assertTile:tile column:48 row:32 isColor:linearGray accuracy:0.006f];
	}

	FxImageTile *gamma = [self floatTileWithBounds:bounds imageBounds:bounds color:black];
	[self setColorSpaceNamed:kCGColorSpaceSRGB ofTile:gamma];
	XCTAssertTrue([watermark renderOntoImageTile:gamma colorInfo:kFxImageColorInfo_RGB_GAMMA_VIDEO error:NULL]);
	[self assertTile:gamma column:48 row:32 isColor:(simd_float4){ 0.5f, 0.5f, 0.5f, 1.0f } accuracy:0.006f];
}

@end
