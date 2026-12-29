/*!
	@file       FxTileImage+FxGrip.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxTileImage+FxGrip
	@abstract   Metal-device, pixel-format, coordinate, and compositing helpers for FxImageTile.
	@discussion Introduced in FxGrip 0.1.0. FxPlug gives an FxImageTile an IOSurface, a Metal
	            device registry ID, and pixel and inverse-pixel transforms. This file resolves
	            the concrete MTLDevice, maps the surface pixel format to a MTLPixelFormat, and
	            converts points and rectangles between the tile's pixel space and image space.
	            A second category composites a Core Image overlay or rasterized text onto the
	            tile's output texture, the path text drawing and watermarking share.
*/

#ifndef FxTileImage_FxGrip_h
#define FxTileImage_FxGrip_h

#import <FxPlug/FxPlugSDK.h>
#import <Metal/Metal.h>
#import <CoreImage/CoreImage.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@function   FxGripImageRectForPixelBounds
	@abstract   Maps a pixel-space rectangle to image space through an inverse pixel transform.
	@discussion Introduced in FxGrip 0.1.0. Transforms the four corners of pixelBounds by
				inverseTransform and returns their bounding box, so a rotated or skewed transform
				still yields the covering image-space rectangle. Returns CGRectZero when
				inverseTransform is nil.
*/
FOUNDATION_EXPORT CGRect FxGripImageRectForPixelBounds(FxRect pixelBounds, FxMatrix44 *_Nullable inverseTransform);

/*!
	@function   FxGripPixelBoundsForImageRect
	@abstract   Maps an image-space rectangle to pixel bounds through a pixel transform.
	@discussion Introduced in FxGrip 0.1.0. Transforms the four corners of imageRect by transform,
				takes their bounding box, and rounds it outward to whole pixels so the result
				covers the region. An edge within a thousandth of a pixel of a whole pixel rounds to
				that pixel, so a rectangle converted to image space and back keeps its bounds. A bound
				past the integer range takes the range's limit. Returns the empty rectangle when
				transform is nil.
*/
FOUNDATION_EXPORT FxRect FxGripPixelBoundsForImageRect(CGRect imageRect, FxMatrix44 *_Nullable transform);


/*!
	@abstract	Resolves the tile's Metal device and pixel format, and converts tile coordinates.
	@discussion	Introduced in FxGrip 0.1.0. The device is found by registry ID and cached on the
				tile. The coordinate helpers use the tile's pixel and inverse-pixel transforms.
*/
@interface FxImageTile (FxGrip)

/*! The MTLDevice for the tile's device registry ID, found once and cached on the tile. */
@property (readonly, nonatomic) id<MTLDevice>   device;

/*! The tile IOSurface's pixel format as an OSType FourCC. */
@property (readonly) OSType pixelFormat;

//@property (readonly) MTLPixelFormat glPixelFormat;

/*! The tile IOSurface's pixel format as a MTLPixelFormat; zero for an unrecognized format. */
@property (readonly) MTLPixelFormat metalPixelFormat;

/*! The tile's Metal texture on its own device. */
- (id<MTLTexture>)metalTexture;

/*!
	@method     fxg_CIImage
	@abstract   The tile's picture as an upright Core Image image, or nil when the tile has no surface.
	@discussion Introduced in FxGrip 0.1.0. Core Image takes the first row of a surface as the top one,
				so an image made from the surface alone shows some tiles upside down. This image has the
				picture's bottom row at y = 0 for every tile, by firstRowIsTop, which is the space Vision
				and Core Image filters expect. The surface's color space applies.
*/
- (nullable CIImage *)fxg_CIImage;

/*! A pixel-space point converted to image space through the tile's inverse pixel transform. */
- (CGPoint)imagePointFromPixelPoint:(CGPoint)pixelPoint;

/*! An image-space point converted to pixel space through the tile's pixel transform. */
- (CGPoint)pixelPointFromImagePoint:(CGPoint)imagePoint;

/*! The tile's pixel bounds expressed in image space. */
- (CGRect)imageSpaceBounds;

/*! The pixel bounds covering an image-space rectangle, for cropping or sampling this tile. */
- (FxRect)pixelBoundsForImageRect:(CGRect)imageRect;

/*! An image-space rectangle covering a pixel-space region of this tile. */
- (CGRect)imageRectForPixelBounds:(FxRect)pixelBounds;

/*!
	@property	firstRowIsTop
	@abstract	Whether the surface stores the picture's top row first.
	@discussion	Introduced in FxGrip 0.1.0. It does for a tile whose imageOrigin is
				kFxImageOrigin_TOP_LEFT, and for a tile whose pixelTransform counts the rows downward.
				Motion delivers the frames of an analysis the second way: they declare a bottom-left
				origin and start with the top row.
*/
@property (readonly, nonatomic) BOOL firstRowIsTop;

/*!
	@property	pixelScale
	@abstract	The tile's rendered pixels per image-space unit along x and y.
	@discussion	Introduced in FxGrip 0.1.0. Render code multiplies a length given in image-space
				units, such as a blur radius, by this scale to get the length in the tile's pixels, so
				the effect looks the same when the host renders at another resolution. The value is
				the length of each axis under pixelTransform, so it is positive for an image whose y
				is mirrored and for a rotated one, and 1 along both axes when the tile has no pixel
				transform. The destination and each source report their own scale. It equals
				tile.pixelScale in a shader that renders to this tile.
*/
@property (readonly, nonatomic) simd_float2 pixelScale;

@end


/*!
	@abstract	Composites a Core Image overlay or rasterized text onto the tile's output texture.
	@discussion	Introduced in FxGrip 0.1.0. The GPU blends each overlay into the output texture, so the
				picture beside the overlay keeps its exact values at every pixel format. The methods
				have no dependency on FxGrip's extension, notification, or FxFactory subsystems.
*/
@interface FxImageTile (FxGripText)

/*!
	@method     fxg_compositeCIImage:opacity:error:
	@abstract   Composites a Core Image overlay over this tile's output texture.
	@param      overlay A CIImage positioned in the tile texture's pixel space, where the
					origin is the texture's bottom-left corner and one unit is one pixel.
	@param      opacity The overlay's composite alpha, from 0.0 to 1.0. The overlay's own
					per-pixel alpha is scaled by this value, so transparent regions stay
					transparent.
	@discussion Introduced in FxGrip 0.1.0. Core Image converts the overlay to the tile's colorSpace,
				and the GPU blends it over the output texture in that space. A tile with no RGB color
				space takes sRGB values. A host names a gamma-encoded space for a linear tile too, so
				an effect that renders in linear light calls the colorInfo form. The picture beside the overlay keeps its exact values, and
				values above 1 stay above 1. The method returns when the GPU is done. A nil overlay,
				or one beside the tile, draws nothing and returns YES. Returns NO and sets outError
				when the tile has no backing Metal device or the composite fails.
*/
- (BOOL)fxg_compositeCIImage:(CIImage *)overlay
					 opacity:(CGFloat)opacity
					   error:(NSError *_Nullable *_Nullable)outError;

/*!
	@method     fxg_compositeCIImage:opacity:colorInfo:error:
	@abstract   Composites a Core Image overlay over a tile in linear light or in video gamma.
	@param      overlay A CIImage positioned as for `fxg_compositeCIImage:opacity:error:`.
	@param      opacity The overlay's composite alpha, from 0.0 to 1.0.
	@param      colorInfo The encoding of the tile's values: the effect's desiredProcessingColorInfo.
	@discussion Introduced in FxGrip 0.1.0. For kFxImageColorInfo_RGB_LINEAR the overlay is converted to
				the linear form of the tile's colorSpace, so a color looks the same in both encodings.
				Every other value takes the tile's colorSpace as it is.
*/
- (BOOL)fxg_compositeCIImage:(CIImage *)overlay
					 opacity:(CGFloat)opacity
				   colorInfo:(FxImageColorInfo)colorInfo
					   error:(NSError *_Nullable *_Nullable)outError;

/*!
	@method     fxg_drawText:attributes:atPixelPoint:error:
	@abstract   Rasterizes text and composites it onto this tile at native resolution.
	@param      text The string to draw.
	@param      attributes The attributed-string attributes carrying font and color.
	@param      pixelPoint The bottom-left placement of the text in the tile's pixel space.
	@discussion Introduced in FxGrip 0.1.0. The text takes its opacity from its color, and its colors are
				converted to the tile's colorSpace. An effect that renders in linear light calls the
				colorInfo form. Returns NO and sets outError when rasterization or
				compositing fails, which includes an empty string.
*/
- (BOOL)fxg_drawText:(NSString *)text
		 attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
	   atPixelPoint:(CGPoint)pixelPoint
			  error:(NSError *_Nullable *_Nullable)outError;

/*!
	@method     fxg_drawText:attributes:atPixelPoint:colorInfo:error:
	@abstract   Draws text at native resolution onto a tile in linear light or in video gamma.
	@param      text The string to draw.
	@param      attributes The attributed-string attributes carrying font and color.
	@param      pixelPoint The bottom-left placement of the text in the tile's pixel space.
	@param      colorInfo The encoding of the tile's values: the effect's desiredProcessingColorInfo.
	@discussion Introduced in FxGrip 0.1.0. The colors are converted as
				`fxg_compositeCIImage:opacity:colorInfo:error:` describes.
*/
- (BOOL)fxg_drawText:(NSString *)text
		 attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
	   atPixelPoint:(CGPoint)pixelPoint
		  colorInfo:(FxImageColorInfo)colorInfo
			  error:(NSError *_Nullable *_Nullable)outError;

/*!
	@method     fxg_pixelRectForAttributedString:centeredAtPoint:
	@abstract   The rectangle text covers in this image, centered on a point parameter's value.
	@param      text The attributed string, as `FxGripTextImage` rasterizes it.
	@param      point The center as a fraction of the image, from 0, 0 at the bottom left to 1, 1 at
					the top right, the form a point parameter returns.
	@discussion Introduced in FxGrip 0.1.0. The rectangle is in the pixel space of imagePixelBounds.
				The text's size is multiplied by pixelScale, so the text covers the same part of the
				picture at each render resolution and pixel aspect ratio. An effect also uses the
				rectangle to grow its output rectangle around the text.
*/
- (CGRect)fxg_pixelRectForAttributedString:(NSAttributedString *)text centeredAtPoint:(CGPoint)point;

/*!
	@method     fxg_drawAttributedString:inPixelRect:colorInfo:error:
	@abstract   Draws text over this tile's picture, scaled to a rectangle of the image.
	@param      text The attributed string to draw.
	@param      pixelRect Where the text goes, in the pixel space of imagePixelBounds. The part
					outside this tile is cut off, so the same rectangle serves every tile.
	@param      colorInfo The encoding of the tile's values: the effect's desiredProcessingColorInfo.
	@discussion Introduced in FxGrip 0.1.0. Call it after the tile's picture is rendered. The GPU
				blends the text into the output texture, so the picture keeps its own depth and its
				values above 1. The text colors use Rec. 709 primaries. The method returns when the
				GPU is done. An empty string or rectangle draws nothing and returns YES. Returns NO
				and sets outError when the tile has no backing Metal device or the draw fails.
*/
- (BOOL)fxg_drawAttributedString:(NSAttributedString *)text
					 inPixelRect:(CGRect)pixelRect
					   colorInfo:(FxImageColorInfo)colorInfo
						   error:(NSError *_Nullable *_Nullable)outError;

@end

NS_ASSUME_NONNULL_END

#endif	//	NSCoder_AtIndex_AtTime
