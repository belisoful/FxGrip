/*!
	@file       FxGripTextImage.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTextImage
	@abstract   Styles, measures, and rasterizes text into a Metal texture.
	@discussion Introduced in FxGrip 0.1.0. The class builds an attributed string from the values
	            of a font, a size, and a color parameter, reports the size its image takes, and
	            draws it into a premultiplied bitmap that it uploads to a new MTLTexture sized to
	            the text plus padding. Row 0 of the texture is the bottom of the text, the row
	            order of an FxPlug image. The class holds no state, and every call returns an
	            independent object.
*/

#ifndef FxGripTextImage_h
#define FxGripTextImage_h

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <FxGrip/FxGripTypes.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@enum       FxGripTextImageOptions
	@abstract   The row order and color encoding of a text texture.
	@discussion Introduced in FxGrip 0.1.0.
*/
typedef NS_OPTIONS(NSUInteger, FxGripTextImageOptions) {
	/*! Row 0 is the bottom of the text, in an RGBA8 sRGB texture. */
	FxGripTextImageDefault = 0,
	/*! Row 0 is the top of the text. */
	FxGripTextImageTopFirst = 1 << 0,
	/*! The texture is RGBA16Float and holds linear values, for a render in linear light. */
	FxGripTextImageLinear = 1 << 1,
};

/*!
	@class      FxGripTextImage
	@abstract   Styles, measures, and rasterizes text into a Metal texture.
	@discussion Introduced in FxGrip 0.1.0. A texture method draws an attributed string into a
				premultiplied RGBA8 sRGB bitmap and uploads it to a new `MTLTexture` sized to
				the text plus padding. Row 0 of the texture is the bottom of the text, so a
				texture coordinate of 0 reads the bottom, unless the options ask for the top
				first. The class holds no state; every method is a class method that returns an
				independent object.
*/
@interface FxGripTextImage : NSObject

/*!
	@method     attributedStringWithText:fontName:fontSize:color:tightLines:
	@abstract   Styles a string with the values of a font, a size, and a color parameter.
	@param      text The string to style. nil gives an empty string.
	@param      fontName The PostScript or full name a font menu parameter returns. The system font
					replaces a name that is nil, empty, or not installed.
	@param      fontSize The size in points. A size below 1 becomes 1.
	@param      color The color, with components read as sRGB and not multiplied by alpha.
	@param      tightLines YES sets the line height to the font's ascent plus descent, which leaves
					out the font's own line spacing. NO keeps the font's line height.
	@discussion Introduced in FxGrip 0.1.0. An effect reads its parameters and builds the string
				while it encodes its state. The result supports secure coding, so it travels to the
				render in the plug-in coder.
*/
+ (NSAttributedString *)attributedStringWithText:(nullable NSString *)text
										fontName:(nullable NSString *)fontName
										fontSize:(CGFloat)fontSize
										   color:(FxGripColor)color
									  tightLines:(BOOL)tightLines;

/*!
	@method     sizeOfAttributedString:
	@abstract   The size in pixels of the texture an attributed string rasterizes to with no padding.
	@discussion Introduced in FxGrip 0.1.0. The size is in whole pixels, and is CGSizeZero for an
				empty string. One pixel of the texture covers one image-space unit.
*/
+ (CGSize)sizeOfAttributedString:(NSAttributedString *)text;

/*!
	@method     textureForAttributedString:padding:device:
	@abstract   Rasterizes an attributed string into a new texture sized to fit it.
	@param      text The attributed string to draw. Carries its own font and color runs.
	@param      padding Transparent border in pixels added on every side.
	@param      device The Metal device that allocates the texture.
	@discussion The primary rasterizer. Returns nil when text is empty, device is nil, a side of
				the image with its padding is longer than kFxGripMaxTextureSide, or texture
				allocation fails. The pixel size is available from the returned texture's width
				and height.
*/
+ (nullable id<MTLTexture>)textureForAttributedString:(NSAttributedString *)text
											  padding:(NSUInteger)padding
											   device:(id<MTLDevice>)device;

/*!
	@method     textureForAttributedString:padding:options:device:
	@abstract   Rasterizes an attributed string into a new texture with a row order and a color encoding.
	@param      text The attributed string to draw. Carries its own font and color runs.
	@param      padding Transparent border in pixels added on every side.
	@param      options The row order and color encoding.
	@param      device The Metal device that allocates the texture.
	@discussion Introduced in FxGrip 0.1.0. Returns nil under the same conditions as
				`textureForAttributedString:padding:device:`. A render in video gamma reads the encoded
				values of an sRGB texture through an RGBA8Unorm view.
*/
+ (nullable id<MTLTexture>)textureForAttributedString:(NSAttributedString *)text
											  padding:(NSUInteger)padding
											  options:(FxGripTextImageOptions)options
											   device:(id<MTLDevice>)device;

/*!
	@method     textureForText:font:color:device:
	@abstract   Rasterizes a string in one font and color.
	@discussion Convenience over the attributed form using a four-pixel padding.
*/
+ (nullable id<MTLTexture>)textureForText:(NSString *)text
									 font:(NSFont *)font
									color:(NSColor *)color
								   device:(id<MTLDevice>)device;

/*!
	@method     textureForText:fontSize:color:device:
	@abstract   Rasterizes a string in Helvetica at a size and simd color.
	@discussion Convenience for a caller that carries color as a `simd_float4`. The color
				components are read as sRGB. An on-screen control draws text through its own
				`textureForText:fontSize:color:device:`, which puts the top row first.
*/
+ (nullable id<MTLTexture>)textureForText:(NSString *)text
								 fontSize:(CGFloat)fontSize
									color:(simd_float4)color
								   device:(id<MTLDevice>)device;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripTextImage_h */
