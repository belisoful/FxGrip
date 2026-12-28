/*!
	@file       FxGripTextImage.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTextImage
	@abstract   Implements text-to-Metal-texture rasterization.
	@discussion Introduced in FxGrip 0.1.0. The primary method draws into a CoreGraphics sRGB
	            bitmap, allocates a matching texture, and uploads the rows. The bitmap holds the
	            top of the text in its first row, so the rows reverse on upload unless the options
	            ask for the top first. The convenience methods build an attributed string and defer
	            to it.
*/

#import "FxGripTextImage.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	Styles, measures, and rasterizes text into a Metal texture.
	@discussion	Introduced in FxGrip 0.1.0. Each call allocates an independent premultiplied
				RGBA8 sRGB texture sized to the text plus padding.
*/
@implementation FxGripTextImage

+ (NSAttributedString *)attributedStringWithText:(nullable NSString *)text
										fontName:(nullable NSString *)fontName
										fontSize:(CGFloat)fontSize
										   color:(FxGripColor)color
									  tightLines:(BOOL)tightLines
{
	CGFloat size = MAX(fontSize, 1.0);
	NSFont *font = fontName.length > 0 ? [NSFont fontWithName:fontName size:size] : nil;
	font = font ?: [NSFont systemFontOfSize:size];

	NSMutableDictionary<NSAttributedStringKey, id> *attributes = [NSMutableDictionary dictionary];
	attributes[NSFontAttributeName] = font;
	attributes[NSForegroundColorAttributeName] = [NSColor colorWithSRGBRed:color.r green:color.g blue:color.b alpha:color.a];
	if (tightLines) {
		NSMutableParagraphStyle *style = NARC_AUTORELEASE([[NSMutableParagraphStyle alloc] init]);
		style.minimumLineHeight = font.ascender - font.descender;
		style.maximumLineHeight = style.minimumLineHeight;
		attributes[NSParagraphStyleAttributeName] = style;
	}
	return NARC_AUTORELEASE([[NSAttributedString alloc] initWithString:text ?: @"" attributes:attributes]);
}

+ (CGSize)sizeOfAttributedString:(NSAttributedString *)text
{
	if (text.length == 0) {
		return CGSizeZero;
	}
	CGRect bounds = [text boundingRectWithSize:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)
									   options:NSStringDrawingUsesLineFragmentOrigin
									   context:nil];
	return CGSizeMake(ceil(bounds.size.width), ceil(bounds.size.height));
}

/*! @abstract Rasterizes an attributed string with its bottom row first into an RGBA8 sRGB texture. */
+ (nullable id<MTLTexture>)textureForAttributedString:(NSAttributedString *)text
											  padding:(NSUInteger)padding
											   device:(id<MTLDevice>)device
{
	return [self textureForAttributedString:text padding:padding options:FxGripTextImageDefault device:device];
}

/*!
	@method		textureForAttributedString:padding:options:device:
	@abstract	Rasterizes an attributed string into a new texture sized to fit it.
	@param		text	The attributed string to draw, carrying its own font and color runs.
	@param		padding	The transparent border in pixels added on every side.
	@param		options	The row order and color encoding.
	@param		device	The Metal device that allocates the texture.
	@return		A new texture, or nil when text is empty, device is nil, a side is longer than
				kFxGripMaxTextureSide, or allocation fails.
	@discussion	Introduced in FxGrip 0.1.0. A linear texture is drawn in a linear bitmap, so the
				color of a partly covered pixel is multiplied by its alpha in linear light. */
+ (nullable id<MTLTexture>)textureForAttributedString:(NSAttributedString *)text
											  padding:(NSUInteger)padding
											  options:(FxGripTextImageOptions)options
											   device:(id<MTLDevice>)device
{
	if (text.length == 0 || device == nil) {
		return nil;
	}

	CGSize size = [self sizeOfAttributedString:text];
	double border = (double)padding * 2.0;
	// Written so that a size that is not a number is refused too.
	if (!(size.width + border <= kFxGripMaxTextureSide && size.height + border <= kFxGripMaxTextureSide)) {
		NSLog(@"Error: a text image of %g by %g pixels is larger than a texture can be.", size.width + border, size.height + border);
		return nil;
	}
	NSUInteger pixelWidth = (NSUInteger)size.width + padding * 2;
	NSUInteger pixelHeight = (NSUInteger)size.height + padding * 2;
	if (pixelWidth == 0 || pixelHeight == 0) {
		return nil;
	}

	BOOL linear = (options & FxGripTextImageLinear) != 0;
	size_t bitsPerComponent = linear ? 16 : 8;
	NSUInteger bytesPerRow = pixelWidth * bitsPerComponent / 2;
	CGBitmapInfo bitmapInfo = linear
		? ((CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little)
		: ((CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
	NSMutableData *pixels = [NSMutableData dataWithLength:pixelHeight * bytesPerRow];
	if (pixels == nil) {
		return nil;
	}
	CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(linear ? kCGColorSpaceLinearSRGB : kCGColorSpaceSRGB);
	CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, pixelWidth, pixelHeight, bitsPerComponent, bytesPerRow,
												 colorSpace, bitmapInfo);
	CGColorSpaceRelease(colorSpace);
	if (context == NULL) {
		return nil;
	}

	NSGraphicsContext *previous = [NSGraphicsContext currentContext];
	NSGraphicsContext *drawing = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
	[NSGraphicsContext setCurrentContext:drawing];
	[text drawAtPoint:NSMakePoint(padding, padding)];
	[NSGraphicsContext setCurrentContext:previous];
	CGContextRelease(context);

	MTLTextureDescriptor *descriptor =
		[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:linear ? MTLPixelFormatRGBA16Float : MTLPixelFormatRGBA8Unorm_sRGB
														   width:pixelWidth
														  height:pixelHeight
													   mipmapped:NO];
	descriptor.usage = MTLTextureUsageShaderRead;
	id<MTLTexture> texture = NARC_AUTORELEASE([device newTextureWithDescriptor:descriptor]);

	// The bitmap context stores the visual top in its first row.
	const uint8_t *rows = pixels.bytes;
	BOOL topFirst = (options & FxGripTextImageTopFirst) != 0;
	for (NSUInteger row = 0; row < pixelHeight; row++) {
		NSUInteger source = topFirst ? row : pixelHeight - 1 - row;
		[texture replaceRegion:MTLRegionMake2D(0, row, pixelWidth, 1)
				   mipmapLevel:0
					 withBytes:rows + source * bytesPerRow
				   bytesPerRow:bytesPerRow];
	}
	return texture;
}

/*! @abstract Rasterizes a string in one font and color, using four-pixel padding. */
+ (nullable id<MTLTexture>)textureForText:(NSString *)text
									 font:(NSFont *)font
									color:(NSColor *)color
								   device:(id<MTLDevice>)device
{
	if (text.length == 0) {
		return nil;
	}
	NSDictionary *attributes = @{
		NSFontAttributeName				: font,
		NSForegroundColorAttributeName	: color,
	};
	NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:text attributes:attributes];
	return [self textureForAttributedString:attributed padding:4 device:device];
}

/*! @abstract Rasterizes a string in Helvetica at a size, reading the simd color as sRGB. */
+ (nullable id<MTLTexture>)textureForText:(NSString *)text
								 fontSize:(CGFloat)fontSize
									color:(simd_float4)color
								   device:(id<MTLDevice>)device
{
	CGFloat clampedSize = MAX(fontSize, 1.0);
	NSFont *font = [NSFont fontWithName:@"Helvetica" size:clampedSize];
	NSColor *textColor = [NSColor colorWithSRGBRed:color.x green:color.y blue:color.z alpha:color.w];
	return [self textureForText:text font:font color:textColor device:device];
}

@end
