/*!
	@file       FxGripWatermarkTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripWatermarkTests
	@abstract   Unit tests for the FxGripWatermark configuration, presets, copy semantics, and generated image geometry.
	@discussion Introduced in FxGrip 0.1.0. The tests cover the configuration defaults and presets, the value-copy semantics of the configuration and the watermark, and the extent of the Core Image each layout style generates. The GPU composite onto a render tile is covered by FxTileImageFxGripTests.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripWatermark.h>

@interface FxGripWatermarkTests : XCTestCase
@end

@implementation FxGripWatermarkTests

#pragma mark Configuration

/*! @abstract A newly initialized configuration has empty text, Helvetica 48pt, the diagonal-tiled style, 0.5 opacity, and no shadow color. */
- (void)testDefaultConfiguration
{
	FxGripWatermarkConfiguration *configuration = [[FxGripWatermarkConfiguration alloc] init];
	XCTAssertEqualObjects(configuration.text, @"");
	XCTAssertEqualObjects(configuration.fontName, @"Helvetica");
	XCTAssertEqual(configuration.fontSize, 48.0);
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleDiagonalTiled);
	XCTAssertEqual(configuration.opacity, 0.5);
	XCTAssertNil(configuration.shadowColor);
}

/*! @abstract configurationWithText: sets the text and leaves the style at the diagonal-tiled default. */
- (void)testConfigurationWithTextSetsOnlyTheText
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"UNREGISTERED"];
	XCTAssertEqualObjects(configuration.text, @"UNREGISTERED");
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleDiagonalTiled);
}

/*! @abstract The trial preset carries the given text, the diagonal-tiled style, and 0.35 opacity. */
- (void)testTrialPresetIsTiledAndTranslucent
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration trialConfigurationWithText:@"TRIAL"];
	XCTAssertEqualObjects(configuration.text, @"TRIAL");
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleDiagonalTiled);
	XCTAssertEqual(configuration.opacity, 0.35);
}

/*! @abstract The centered preset uses the single style, a 96pt font, and a -30 degree angle. */
- (void)testCenteredPresetIsSingleAndRotated
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration centeredConfigurationWithText:@"SAMPLE"];
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleSingle);
	XCTAssertEqual(configuration.fontSize, 96.0);
	XCTAssertEqual(configuration.angleDegrees, -30.0);
}

/*! @abstract A copied configuration holds its own text and opacity, so mutating the copy leaves the original unchanged. */
- (void)testCopyIsIndependent
{
	FxGripWatermarkConfiguration *original = [FxGripWatermarkConfiguration configurationWithText:@"A"];
	original.opacity = 0.9;
	FxGripWatermarkConfiguration *copy = [original copy];
	copy.text = @"B";
	copy.opacity = 0.1;

	XCTAssertEqualObjects(original.text, @"A");
	XCTAssertEqual(original.opacity, 0.9);
	XCTAssertEqualObjects(copy.text, @"B");
	XCTAssertEqual(copy.opacity, 0.1);
}

/*! @abstract A watermark copies the configuration it is built from, so a later mutation of that configuration does not change the watermark. */
- (void)testWatermarkCopiesItsConfiguration
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"A"];
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:configuration];
	configuration.text = @"mutated";
	XCTAssertEqualObjects(watermark.configuration.text, @"A");
}

#pragma mark Generated image geometry

- (CIImage *)imageForStyle:(FxGripWatermarkStyle)style size:(CGSize)size
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"WATERMARK"];
	configuration.style = style;
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:configuration];
	id<MTLDevice> noDevice = nil;
	return [watermark watermarkImageForSize:size device:noDevice];
}

/*! @abstract A watermark with empty text produces no image. */
- (void)testEmptyTextMakesNoImage
{
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:[[FxGripWatermarkConfiguration alloc] init]];
	id<MTLDevice> noDevice = nil;
	XCTAssertNil([watermark watermarkImageForSize:CGSizeMake(640, 480) device:noDevice]);
}

/*! @abstract A zero size produces no image. */
- (void)testZeroSizeMakesNoImage
{
	XCTAssertNil([self imageForStyle:FxGripWatermarkStyleSingle size:CGSizeMake(0, 0)]);
}

/*! @abstract Each style produces an image whose extent is positive, bounded to a few frame widths, and overlaps the requested frame. */
- (void)testEachStyleProducesAFiniteImageWithinTheFrame
{
	CGSize size = CGSizeMake(640, 480);
	FxGripWatermarkStyle styles[] = {
		FxGripWatermarkStyleSingle,
		FxGripWatermarkStyleDiagonalTiled,
		FxGripWatermarkStyleBanner,
		FxGripWatermarkStyleCorner,
	};
	// CGRect predicate functions live in CoreGraphics, which the test bundle does not link,
	// so the extent is checked with the inline CGRectGet* accessors alone.
	for (NSUInteger index = 0; index < sizeof(styles) / sizeof(styles[0]); index++) {
		CIImage *image = [self imageForStyle:styles[index] size:size];
		CGRect extent = image.extent;
		XCTAssertNotNil(image, @"style %ld", (long)styles[index]);
		XCTAssertGreaterThan(extent.size.width, 0.0, @"style %ld", (long)styles[index]);
		XCTAssertGreaterThan(extent.size.height, 0.0, @"style %ld", (long)styles[index]);
		XCTAssertLessThan(extent.size.width, size.width * 4.0, @"style %ld", (long)styles[index]);
		XCTAssertLessThan(extent.size.height, size.height * 4.0, @"style %ld", (long)styles[index]);
		XCTAssertGreaterThan(extent.origin.x + extent.size.width, 0.0, @"style %ld", (long)styles[index]);
		XCTAssertLessThan(extent.origin.x, size.width, @"style %ld", (long)styles[index]);
		XCTAssertGreaterThan(extent.origin.y + extent.size.height, 0.0, @"style %ld", (long)styles[index]);
		XCTAssertLessThan(extent.origin.y, size.height, @"style %ld", (long)styles[index]);
	}
}

/*! @abstract The diagonal-tiled style produces an image covering at least ninety percent of the frame in each dimension. */
- (void)testDiagonalTiledCoversMostOfTheFrame
{
	CGSize size = CGSizeMake(640, 480);
	CIImage *image = [self imageForStyle:FxGripWatermarkStyleDiagonalTiled size:size];
	XCTAssertNotNil(image);
	XCTAssertGreaterThanOrEqual(image.extent.size.width, size.width * 0.9);
	XCTAssertGreaterThanOrEqual(image.extent.size.height, size.height * 0.9);
}

/*! @abstract The corner style produces an image narrower than the full frame width. */
- (void)testCornerImageStaysNearOneCorner
{
	CGSize size = CGSizeMake(640, 480);
	CIImage *image = [self imageForStyle:FxGripWatermarkStyleCorner size:size];
	XCTAssertNotNil(image);
	// A corner badge occupies a fraction of the frame, not the whole width.
	XCTAssertLessThan(image.extent.size.width, size.width);
}

/*! @abstract A frame at half scale carries the corner watermark at half its size and inset. */
- (void)testTheScaleAppliesToTheTextAndTheInset
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"WATERMARK"];
	configuration.style = FxGripWatermarkStyleCorner;
	configuration.corner = FxGripWatermarkCornerBottomLeft;
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:configuration];
	id<MTLDevice> noDevice = nil;
	CGRect full = [watermark watermarkImageForSize:CGSizeMake(640, 480) scale:1.0 device:noDevice].extent;
	CGRect half = [watermark watermarkImageForSize:CGSizeMake(320, 240) scale:0.5 device:noDevice].extent;
	XCTAssertEqualWithAccuracy(full.origin.x, 24.0, 1.0);
	XCTAssertEqualWithAccuracy(half.origin.x, 12.0, 1.0);
	XCTAssertEqualWithAccuracy(half.origin.y, 12.0, 1.0);
	XCTAssertEqualWithAccuracy(half.size.width, full.size.width / 2.0, 3.0);
	XCTAssertEqualWithAccuracy(half.size.height, full.size.height / 2.0, 3.0);
	XCTAssertEqual(watermark.configuration.fontSize, 48.0, @"the configuration keeps its own lengths");
}

/*! @abstract A scale of 1, the form without a scale, and an unusable scale make the same image. */
- (void)testAnUnusableScaleCountsAsFullResolution
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithText:@"WATERMARK"];
	configuration.style = FxGripWatermarkStyleCorner;
	FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:configuration];
	id<MTLDevice> noDevice = nil;
	const CGSize size = CGSizeMake(640, 480);
	CGRect expected = [watermark watermarkImageForSize:size device:noDevice].extent;
	for (NSNumber *scale in @[ @1.0, @0.0, @(-1.0), @(NAN), @(INFINITY) ]) {
		CGRect extent = [watermark watermarkImageForSize:size scale:scale.doubleValue device:noDevice].extent;
		XCTAssertTrue(CGRectEqualToRect(extent, expected), @"scale %@", scale);
	}
}

#pragma mark Dictionary form

/*! @abstract A dictionary applies every key by its property name, with colors as hex strings and the enums as names. */
- (void)testConfigurationWithDictionaryAppliesEveryKey
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithDictionary:@{
		@"text": @"TRIAL", @"fontName": @"Menlo", @"fontSize": @36, @"color": @"#FF0000",
		@"angleDegrees": @15, @"opacity": @0.25, @"blur": @4, @"shadowColor": @"#00000080",
		@"style": @"corner", @"tileSpacing": @[@10, @20], @"corner": @"topLeft", @"inset": @8,
	}];
	XCTAssertEqualObjects(configuration.text, @"TRIAL");
	XCTAssertEqualObjects(configuration.fontName, @"Menlo");
	XCTAssertEqual(configuration.fontSize, 36.0);
	XCTAssertEqualWithAccuracy([configuration.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent, 1.0, 0.001);
	XCTAssertEqualWithAccuracy([configuration.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace].greenComponent, 0.0, 0.001);
	XCTAssertEqual(configuration.angleDegrees, 15.0);
	XCTAssertEqual(configuration.opacity, 0.25);
	XCTAssertEqual(configuration.blur, 4.0);
	XCTAssertEqualWithAccuracy([configuration.shadowColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace].alphaComponent, 128.0 / 255.0, 0.01);
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleCorner);
	XCTAssertTrue(CGSizeEqualToSize(configuration.tileSpacing, CGSizeMake(10, 20)));
	XCTAssertEqual(configuration.corner, FxGripWatermarkCornerTopLeft);
	XCTAssertEqual(configuration.inset, 8.0);
}

/*! @abstract An absent, mistyped, or unknown value keeps the receiver's field. */
- (void)testApplyingADictionaryKeepsUnmatchedFields
{
	FxGripWatermarkConfiguration *base = [FxGripWatermarkConfiguration centeredConfigurationWithText:@"BASE"];
	FxGripWatermarkConfiguration *applied = [base configurationByApplyingDictionary:@{
		@"fontSize": @"big", @"color": @"not a color", @"style": @"spiral", @"corner": @7,
		@"tileSpacing": @[@1], @"opacity": @0.9,
	}];
	XCTAssertEqualObjects(applied.text, @"BASE");
	XCTAssertEqual(applied.fontSize, 96.0, @"a mistyped number keeps the receiver's value");
	XCTAssertEqualObjects(applied.color, NSColor.whiteColor, @"a malformed color keeps the receiver's value");
	XCTAssertEqual(applied.style, FxGripWatermarkStyleSingle, @"an unknown style keeps the receiver's value");
	XCTAssertEqual(applied.corner, FxGripWatermarkCornerBottomRight);
	XCTAssertTrue(CGSizeEqualToSize(applied.tileSpacing, CGSizeMake(80, 80)), @"a one-element spacing is ignored");
	XCTAssertEqual(applied.opacity, 0.9);
	XCTAssertEqual(base.opacity, 0.5, @"the receiver is left unchanged");
	XCTAssertEqualObjects([FxGripWatermarkConfiguration configurationWithDictionary:@{}].text, @"");
}

/*! @abstract The style and corner names match case-insensitively. */
- (void)testStyleAndCornerNamesAreCaseInsensitive
{
	FxGripWatermarkConfiguration *configuration = [FxGripWatermarkConfiguration configurationWithDictionary:@{@"style": @"DiagonalTiled", @"corner": @"BOTTOMLEFT"}];
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleDiagonalTiled);
	XCTAssertEqual(configuration.corner, FxGripWatermarkCornerBottomLeft);
	configuration = [FxGripWatermarkConfiguration configurationWithDictionary:@{@"style": @"banner", @"corner": @"topRight"}];
	XCTAssertEqual(configuration.style, FxGripWatermarkStyleBanner);
	XCTAssertEqual(configuration.corner, FxGripWatermarkCornerTopRight);
}

@end
