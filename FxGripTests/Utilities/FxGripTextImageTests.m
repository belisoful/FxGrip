/*!
	@file       FxGripTextImageTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTextImageTests
	@abstract   Tests the text rasterizer that turns an attributed string into a Metal texture.
	@discussion Introduced in FxGrip 0.1.0. The tests confirm the texture is sized to the glyphs plus padding, empty or device-less input yields no texture, and the color and font conveniences reach the primary rasterizer. They also confirm the styled string's font, color, and line height, its measured size, and the row order and encoding of the texture options. Metal-dependent tests skip when no device is available.
*/

#import <XCTest/XCTest.h>
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <FxGrip/FxGripTextImage.h>

typedef void *(*FxGripTextImageTestCreateDevice)(void);

@interface FxGripTextImageTests : XCTestCase
@end

@implementation FxGripTextImageTests

- (id<MTLDevice>)metalDevice
{
	FxGripTextImageTestCreateDevice create =
		(FxGripTextImageTestCreateDevice)dlsym(RTLD_DEFAULT, "MTLCreateSystemDefaultDevice");
	if (create == NULL) {
		return nil;
	}
	return (__bridge_transfer id<MTLDevice>)create();
}

/*! @abstract Empty text returns no texture even when a Metal device is present. */
- (void)testEmptyTextMakesNoTexture
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");

	XCTAssertNil([FxGripTextImage textureForText:@"" fontSize:24.0 color:simd_make_float4(1, 1, 1, 1) device:device]);
}

/*! @abstract A nil device returns no texture. */
- (void)testNilDeviceMakesNoTexture
{
	id<MTLDevice> noDevice = nil;
	XCTAssertNil([FxGripTextImage textureForText:@"Frame 01" fontSize:24.0 color:simd_make_float4(1, 1, 1, 1) device:noDevice]);
}

/*! @abstract Rasterized text produces an sRGB RGBA8 texture wider and taller than eight pixels. */
- (void)testTextMakesAnSRGBTextureSizedToTheGlyphs
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");

	id<MTLTexture> texture = [FxGripTextImage textureForText:@"Frame 01"
												  fontSize:24.0
													 color:simd_make_float4(1, 1, 1, 1)
													device:device];
	XCTAssertNotNil(texture);
	XCTAssertEqual(texture.pixelFormat, MTLPixelFormatRGBA8Unorm_sRGB);
	XCTAssertGreaterThan(texture.width, 8u);
	XCTAssertGreaterThan(texture.height, 8u);
}

/*! @abstract An eight-character string produces a wider texture than a single character at the same font size. */
- (void)testALongerStringIsWider
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");

	id<MTLTexture> shortText = [FxGripTextImage textureForText:@"A" fontSize:24.0 color:simd_make_float4(1, 1, 1, 1) device:device];
	id<MTLTexture> longText = [FxGripTextImage textureForText:@"AAAAAAAA" fontSize:24.0 color:simd_make_float4(1, 1, 1, 1) device:device];
	XCTAssertNotNil(shortText);
	XCTAssertNotNil(longText);
	XCTAssertGreaterThan(longText.width, shortText.width);
}

/*! @abstract Padding of ten points adds twenty pixels to both the width and the height of the attributed-string texture. */
- (void)testAttributedStringPaddingWidensTheTexture
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");

	// A nil attribute dictionary draws in the default font, which keeps this test from
	// referencing AppKit symbols the test bundle does not link.
	NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"Watermark" attributes:nil];

	id<MTLTexture> tight = [FxGripTextImage textureForAttributedString:text padding:0 device:device];
	id<MTLTexture> padded = [FxGripTextImage textureForAttributedString:text padding:10 device:device];
	XCTAssertNotNil(tight);
	XCTAssertNotNil(padded);
	XCTAssertEqual(padded.width, tight.width + 20u);
	XCTAssertEqual(padded.height, tight.height + 20u);
}

#pragma mark Styled text

- (NSAttributedString *)text:(NSString *)text color:(FxGripColor)color tightLines:(BOOL)tightLines
{
	return [FxGripTextImage attributedStringWithText:text fontName:@"Menlo" fontSize:48.0 color:color tightLines:tightLines];
}

/*! The alpha of each row of a texture, summed over its columns. */
- (NSArray<NSNumber *> *)rowInkOfTexture:(id<MTLTexture>)texture
{
	NSUInteger rowBytes = texture.width * 4;
	NSMutableData *bytes = [NSMutableData dataWithLength:rowBytes * texture.height];
	[texture getBytes:bytes.mutableBytes bytesPerRow:rowBytes fromRegion:MTLRegionMake2D(0, 0, texture.width, texture.height) mipmapLevel:0];
	NSMutableArray<NSNumber *> *ink = [NSMutableArray array];
	const uint8_t *pixels = bytes.bytes;
	for (NSUInteger row = 0; row < texture.height; row++) {
		NSUInteger sum = 0;
		for (NSUInteger column = 0; column < texture.width; column++) {
			sum += pixels[row * rowBytes + column * 4 + 3];
		}
		[ink addObject:@(sum)];
	}
	return ink;
}

/*! @abstract The styled string carries the font, the size, and the sRGB color of the parameters. */
- (void)testStyledTextCarriesTheParameterValues
{
	NSAttributedString *text = [self text:@"Scene 4" color:(FxGripColor){ 0.25, 0.5, 0.75, 0.5 } tightLines:NO];
	NSDictionary *attributes = [text attributesAtIndex:0 effectiveRange:NULL];
	NSFont *font = attributes[NSFontAttributeName];
	NSColor *color = attributes[NSForegroundColorAttributeName];

	XCTAssertEqualObjects(text.string, @"Scene 4");
	XCTAssertEqualObjects(font.familyName, @"Menlo");
	XCTAssertEqual(font.pointSize, 48.0);
	XCTAssertEqualObjects(color, [NSColor colorWithSRGBRed:0.25 green:0.5 blue:0.75 alpha:0.5]);
	XCTAssertNil(attributes[NSParagraphStyleAttributeName]);
}

/*! @abstract A font that is not installed gives the system font, a size below one gives one, and no text gives an empty string. */
- (void)testStyledTextReplacesValuesItCannotUse
{
	const FxGripColor white = { 1.0, 1.0, 1.0, 1.0 };
	for (NSString *name in @[ @"", @"FxGrip No Such Font" ]) {
		NSAttributedString *text = [FxGripTextImage attributedStringWithText:@"A" fontName:name fontSize:0.0 color:white tightLines:NO];
		NSFont *font = [text attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL];
		XCTAssertEqualObjects(font, [NSFont systemFontOfSize:1.0]);
	}
	XCTAssertEqual([FxGripTextImage attributedStringWithText:nil fontName:nil fontSize:12.0 color:white tightLines:NO].length, 0u);
}

/*! @abstract Tight lines measure the font's ascent plus descent for each line. */
- (void)testTightLinesMeasureTheAscentAndDescent
{
	const FxGripColor white = { 1.0, 1.0, 1.0, 1.0 };
	NSFont *font = [NSFont fontWithName:@"Menlo" size:48.0];
	CGFloat line = font.ascender - font.descender;

	XCTAssertEqualWithAccuracy([FxGripTextImage sizeOfAttributedString:[self text:@"Ag" color:white tightLines:YES]].height, line, 1.0);
	XCTAssertEqualWithAccuracy([FxGripTextImage sizeOfAttributedString:[self text:@"Ag\nAg" color:white tightLines:YES]].height, 2.0 * line, 1.0);
}

/*! @abstract The measured size is the size of the texture with no padding, and zero for no text. */
- (void)testTheMeasuredSizeIsTheTextureSize
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");
	NSAttributedString *text = [self text:@"01:02:03:04" color:(FxGripColor){ 1.0, 1.0, 1.0, 1.0 } tightLines:YES];

	CGSize size = [FxGripTextImage sizeOfAttributedString:text];
	id<MTLTexture> texture = [FxGripTextImage textureForAttributedString:text padding:0 device:device];

	XCTAssertEqual(size.width, (CGFloat)texture.width);
	XCTAssertEqual(size.height, (CGFloat)texture.height);
	XCTAssertTrue(CGSizeEqualToSize([FxGripTextImage sizeOfAttributedString:[[NSAttributedString alloc] init]], CGSizeZero));
}

/*! @abstract The styled string survives the secure coding a plug-in coder uses. */
- (void)testStyledTextSurvivesSecureCoding
{
	NSAttributedString *text = [self text:@"Scene 4" color:(FxGripColor){ 0.25, 0.5, 0.75, 1.0 } tightLines:YES];
	NSError *error = nil;
	NSData *data = [NSKeyedArchiver archivedDataWithRootObject:text requiringSecureCoding:YES error:&error];
	NSAttributedString *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:NSAttributedString.class fromData:data error:&error];

	XCTAssertNotNil(decoded, @"%@", error);
	XCTAssertTrue(CGSizeEqualToSize([FxGripTextImage sizeOfAttributedString:decoded], [FxGripTextImage sizeOfAttributedString:text]));
}

/*! @abstract Row 0 is the bottom of the text, and the top of it with FxGripTextImageTopFirst. The bar of an L is at its bottom. */
- (void)testTheRowOrderFollowsTheOptions
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");
	NSAttributedString *text = [self text:@"L" color:(FxGripColor){ 1.0, 1.0, 1.0, 1.0 } tightLines:YES];

	NSArray<NSNumber *> *bottomFirst = [self rowInkOfTexture:[FxGripTextImage textureForAttributedString:text padding:0 device:device]];
	NSArray<NSNumber *> *topFirst = [self rowInkOfTexture:[FxGripTextImage textureForAttributedString:text padding:0 options:FxGripTextImageTopFirst device:device]];
	NSNumber *bar = [bottomFirst valueForKeyPath:@"@max.self"];

	XCTAssertLessThan([bottomFirst indexOfObject:bar], bottomFirst.count / 2);
	XCTAssertGreaterThan([topFirst indexOfObject:bar], topFirst.count / 2);
	XCTAssertEqualObjects(topFirst, bottomFirst.reverseObjectEnumerator.allObjects);
}

/*! @abstract A linear texture holds the linear value of the text color, multiplied by its alpha. */
- (void)testALinearTextureHoldsLinearValues
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");
	NSAttributedString *text = [self text:@"\u2588" color:(FxGripColor){ 0.5, 1.0, 0.0, 0.5 } tightLines:YES];

	id<MTLTexture> texture = [FxGripTextImage textureForAttributedString:text padding:0 options:FxGripTextImageLinear device:device];
	XCTAssertEqual(texture.pixelFormat, MTLPixelFormatRGBA16Float);
	__fp16 pixel[4] = { 0, 0, 0, 0 };
	[texture getBytes:pixel bytesPerRow:sizeof(pixel) fromRegion:MTLRegionMake2D(texture.width / 2, texture.height / 2, 1, 1) mipmapLevel:0];

	XCTAssertEqualWithAccuracy(pixel[0], 0.21404 * 0.5, 0.003);
	XCTAssertEqualWithAccuracy(pixel[1], 0.5, 0.003);
	XCTAssertEqualWithAccuracy(pixel[2], 0.0, 0.003);
	XCTAssertEqualWithAccuracy(pixel[3], 0.5, 0.003);
}

/*! @abstract A text image longer than a Metal texture can be is refused. Metal ends the process for one. */
- (void)testATextImageLargerThanATextureIsRefused
{
	id<MTLDevice> device = [self metalDevice];
	XCTSkipIf(device == nil, @"No Metal device.");
	NSAttributedString *text = [[NSAttributedString alloc] initWithString:@"A"];

	XCTAssertNil([FxGripTextImage textureForAttributedString:text padding:8192 device:device]);
	XCTAssertNil([FxGripTextImage textureForAttributedString:text padding:NSUIntegerMax / 2 device:device]);
	XCTAssertNotNil([FxGripTextImage textureForAttributedString:text padding:4 device:device]);
}

@end
