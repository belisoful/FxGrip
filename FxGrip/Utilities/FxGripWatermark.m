/*!
	@file       FxGripWatermark.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripWatermark
	@abstract   Implements text-watermark rendering onto a render tile.
	@discussion Introduced in FxGrip 0.1.0. The text layer rasterizes through Core Image, with an
	            optional drop shadow composited under it. Each style places the text with an
	            affine transform. renderOntoImageTile: blends the placed image over the tile's
	            Metal texture at the configuration's opacity.
*/

#import "FxGripWatermark.h"
#import "FxGripErrors.h"
#import "FxTileImage+FxGrip.h"
#import <BEFoundation/CIImage+BExtension.h>
#import <BEFoundation/BEColor+BExtension.h>

/*!
	@abstract	A declarative description of a watermark's text, typography, and layout.
	@discussion	Introduced in FxGrip 0.1.0. A default instance describes a diagonally tiled,
				semi-transparent watermark.
*/
@implementation FxGripWatermarkConfiguration

- (instancetype)init
{
	self = [super init];
	if (self) {
		_text = @"";
		_fontName = @"Helvetica";
		_fontSize = 48.0;
		_color = NSColor.whiteColor;
		_angleDegrees = 0.0;
		_opacity = 0.5;
		_blur = 0.0;
		_shadowColor = nil;
		_style = FxGripWatermarkStyleDiagonalTiled;
		_tileSpacing = CGSizeMake(80.0, 80.0);
		_corner = FxGripWatermarkCornerBottomRight;
		_inset = 24.0;
	}
	return self;
}

+ (instancetype)configurationWithText:(NSString *)text
{
	FxGripWatermarkConfiguration *configuration = [[self alloc] init];
	configuration.text = text;
	return configuration;
}

/*! @abstract A diagonally tiled configuration at 35% opacity, the common trial look. */
+ (instancetype)trialConfigurationWithText:(NSString *)text
{
	FxGripWatermarkConfiguration *configuration = [self configurationWithText:text];
	configuration.style = FxGripWatermarkStyleDiagonalTiled;
	configuration.opacity = 0.35;
	return configuration;
}

/*! @abstract A single centered configuration, rotated -30 degrees at 50% opacity. */
+ (instancetype)centeredConfigurationWithText:(NSString *)text
{
	FxGripWatermarkConfiguration *configuration = [self configurationWithText:text];
	configuration.style = FxGripWatermarkStyleSingle;
	configuration.fontSize = 96.0;
	configuration.angleDegrees = -30.0;
	configuration.opacity = 0.5;
	return configuration;
}

+ (instancetype)configurationWithDictionary:(NSDictionary<NSString *, id> *)dictionary
{
	return [[[self alloc] init] configurationByApplyingDictionary:dictionary];
}

static NSNumber *FxGripWatermarkNumber(NSDictionary *dictionary, NSString *key)
{
	id value = dictionary[key];
	return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static NSString *FxGripWatermarkString(NSDictionary *dictionary, NSString *key)
{
	id value = dictionary[key];
	return [value isKindOfClass:NSString.class] ? value : nil;
}

static NSColor *FxGripWatermarkColor(NSDictionary *dictionary, NSString *key)
{
	NSString *hex = FxGripWatermarkString(dictionary, key);
	return hex != nil ? [NSColor colorWithHexString:hex] : nil;
}

- (instancetype)configurationByApplyingDictionary:(NSDictionary<NSString *, id> *)dictionary
{
	FxGripWatermarkConfiguration *configuration = [self copy];
	NSString *text = FxGripWatermarkString(dictionary, @"text");
	if (text != nil) {
		configuration.text = text;
	}
	NSString *fontName = FxGripWatermarkString(dictionary, @"fontName");
	if (fontName != nil) {
		configuration.fontName = fontName;
	}
	NSNumber *fontSize = FxGripWatermarkNumber(dictionary, @"fontSize");
	if (fontSize != nil) {
		configuration.fontSize = fontSize.doubleValue;
	}
	NSColor *color = FxGripWatermarkColor(dictionary, @"color");
	if (color != nil) {
		configuration.color = color;
	}
	NSNumber *angle = FxGripWatermarkNumber(dictionary, @"angleDegrees");
	if (angle != nil) {
		configuration.angleDegrees = angle.doubleValue;
	}
	NSNumber *opacity = FxGripWatermarkNumber(dictionary, @"opacity");
	if (opacity != nil) {
		configuration.opacity = opacity.doubleValue;
	}
	NSNumber *blur = FxGripWatermarkNumber(dictionary, @"blur");
	if (blur != nil) {
		configuration.blur = blur.doubleValue;
	}
	NSColor *shadowColor = FxGripWatermarkColor(dictionary, @"shadowColor");
	if (shadowColor != nil) {
		configuration.shadowColor = shadowColor;
	}
	NSString *style = FxGripWatermarkString(dictionary, @"style");
	if (style != nil) {
		NSDictionary<NSString *, NSNumber *> *styles = @{
			@"single": @(FxGripWatermarkStyleSingle),
			@"diagonaltiled": @(FxGripWatermarkStyleDiagonalTiled),
			@"banner": @(FxGripWatermarkStyleBanner),
			@"corner": @(FxGripWatermarkStyleCorner),
		};
		NSNumber *value = styles[style.lowercaseString];
		if (value != nil) {
			configuration.style = value.integerValue;
		}
	}
	NSArray *tileSpacing = dictionary[@"tileSpacing"];
	if ([tileSpacing isKindOfClass:NSArray.class] && tileSpacing.count == 2
		&& [tileSpacing[0] isKindOfClass:NSNumber.class] && [tileSpacing[1] isKindOfClass:NSNumber.class]) {
		configuration.tileSpacing = CGSizeMake([tileSpacing[0] doubleValue], [tileSpacing[1] doubleValue]);
	}
	NSString *corner = FxGripWatermarkString(dictionary, @"corner");
	if (corner != nil) {
		NSDictionary<NSString *, NSNumber *> *corners = @{
			@"bottomleft": @(FxGripWatermarkCornerBottomLeft),
			@"bottomright": @(FxGripWatermarkCornerBottomRight),
			@"topleft": @(FxGripWatermarkCornerTopLeft),
			@"topright": @(FxGripWatermarkCornerTopRight),
		};
		NSNumber *value = corners[corner.lowercaseString];
		if (value != nil) {
			configuration.corner = value.integerValue;
		}
	}
	NSNumber *inset = FxGripWatermarkNumber(dictionary, @"inset");
	if (inset != nil) {
		configuration.inset = inset.doubleValue;
	}
	return configuration;
}

- (id)copyWithZone:(NSZone *)zone
{
	FxGripWatermarkConfiguration *copy = [[FxGripWatermarkConfiguration allocWithZone:zone] init];
	copy.text = self.text;
	copy.fontName = self.fontName;
	copy.fontSize = self.fontSize;
	copy.color = self.color;
	copy.angleDegrees = self.angleDegrees;
	copy.opacity = self.opacity;
	copy.blur = self.blur;
	copy.shadowColor = self.shadowColor;
	copy.style = self.style;
	copy.tileSpacing = self.tileSpacing;
	copy.corner = self.corner;
	copy.inset = self.inset;
	return copy;
}

/*! @abstract A copy with every length multiplied by the scale. */
- (FxGripWatermarkConfiguration *)configurationScaledBy:(CGFloat)scale
{
	FxGripWatermarkConfiguration *scaled = [self copy];
	scaled.fontSize = self.fontSize * scale;
	scaled.blur = self.blur * scale;
	scaled.tileSpacing = CGSizeMake(self.tileSpacing.width * scale, self.tileSpacing.height * scale);
	scaled.inset = self.inset * scale;
	return scaled;
}

@end


/*!
	@abstract	Renders a watermark configuration onto a render tile.
	@discussion	Introduced in FxGrip 0.1.0. The watermark holds a copy of the configuration and
				composites the placed text onto the destination tile's Metal texture.
*/
@implementation FxGripWatermark

/*! @abstract A watermark that renders the given configuration. */
+ (instancetype)watermarkWithConfiguration:(FxGripWatermarkConfiguration *)configuration
{
	return [[self alloc] initWithConfiguration:configuration];
}

- (instancetype)initWithConfiguration:(FxGripWatermarkConfiguration *)configuration
{
	self = [super init];
	if (self) {
		_configuration = [configuration copy];
	}
	return self;
}

/*! @abstract The configuration's text rasterized, with the shadow color composited under it when set. */
- (nullable CIImage *)textLayerForConfiguration:(FxGripWatermarkConfiguration *)configuration
{
	CIImage *textImage = [CIImage createImageText:configuration.text
										 fontName:configuration.fontName
										 fontSize:configuration.fontSize
											angle:0.0
											color:configuration.color
											 blur:0.0
										 position:CGPointZero];
	if (textImage == nil) {
		return nil;
	}
	if (configuration.shadowColor != nil) {
		CIImage *shadowImage = [CIImage createImageText:configuration.text
											   fontName:configuration.fontName
											   fontSize:configuration.fontSize
												  angle:0.0
												  color:configuration.shadowColor
												   blur:MAX(configuration.blur, 0.0)
											   position:CGPointZero];
		if (shadowImage != nil) {
			textImage = [CIImage combineImage:textImage alpha:1.0 withImage:shadowImage];
		}
	}
	return textImage;
}

/*! @abstract The text centered on the frame and rotated by the angle. */
- (CIImage *)centeredImageFromText:(CIImage *)text frame:(CGRect)frame angle:(CGFloat)angleDegrees
{
	CGRect extent = text.extent;
	CGFloat radians = angleDegrees * M_PI / 180.0;
	CGAffineTransform transform = CGAffineTransformIdentity;
	transform = CGAffineTransformTranslate(transform, CGRectGetMidX(frame), CGRectGetMidY(frame));
	transform = CGAffineTransformRotate(transform, radians);
	transform = CGAffineTransformTranslate(transform, -CGRectGetMidX(extent), -CGRectGetMidY(extent));
	return [text imageByApplyingTransform:transform];
}

/*! @abstract The text scaled to span 90% of the frame width, centered, and rotated by the angle. */
- (nullable CIImage *)bannerImageFromText:(CIImage *)text frame:(CGRect)frame angle:(CGFloat)angleDegrees
{
	CGRect extent = text.extent;
	if (extent.size.width <= 0.0) {
		return nil;
	}
	CGFloat scale = (frame.size.width * 0.9) / extent.size.width;
	CGFloat radians = angleDegrees * M_PI / 180.0;
	CGAffineTransform transform = CGAffineTransformIdentity;
	transform = CGAffineTransformTranslate(transform, CGRectGetMidX(frame), CGRectGetMidY(frame));
	transform = CGAffineTransformRotate(transform, radians);
	transform = CGAffineTransformScale(transform, scale, scale);
	transform = CGAffineTransformTranslate(transform, -CGRectGetMidX(extent), -CGRectGetMidY(extent));
	return [text imageByApplyingTransform:transform];
}

/*! @abstract The text pinned to a frame corner with the inset. */
- (CIImage *)cornerImageFromText:(CIImage *)text frame:(CGRect)frame corner:(FxGripWatermarkCorner)corner inset:(CGFloat)inset
{
	CGRect extent = text.extent;
	CGFloat x = 0.0;
	CGFloat y = 0.0;
	switch (corner) {
		case FxGripWatermarkCornerBottomRight:
			x = CGRectGetMaxX(frame) - inset - CGRectGetMaxX(extent);
			y = inset - CGRectGetMinY(extent);
			break;
		case FxGripWatermarkCornerTopLeft:
			x = inset - CGRectGetMinX(extent);
			y = CGRectGetMaxY(frame) - inset - CGRectGetMaxY(extent);
			break;
		case FxGripWatermarkCornerTopRight:
			x = CGRectGetMaxX(frame) - inset - CGRectGetMaxX(extent);
			y = CGRectGetMaxY(frame) - inset - CGRectGetMaxY(extent);
			break;
		case FxGripWatermarkCornerBottomLeft:
		default:
			x = inset - CGRectGetMinX(extent);
			y = inset - CGRectGetMinY(extent);
			break;
	}
	return [text imageByApplyingTransform:CGAffineTransformMakeTranslation(x, y)];
}

/*!
	@method		diagonalTiledImageFromText:frame:spacing:
	@abstract	The text tiled across the frame on a grid and rotated 45 degrees.
	@discussion	Introduced in FxGrip 0.1.0. The text seats inside a transparent cell that carries
				the spacing as its own margin, so CIAffineTile repeats it evenly. */
- (nullable CIImage *)diagonalTiledImageFromText:(CIImage *)text frame:(CGRect)frame spacing:(CGSize)spacing
{
	CGRect extent = text.extent;
	if (CGRectIsEmpty(extent) || CGRectIsInfinite(extent)) {
		return nil;
	}
	CGFloat spacingX = MAX(spacing.width, 0.0);
	CGFloat spacingY = MAX(spacing.height, 0.0);
	CGFloat cellWidth = extent.size.width + spacingX;
	CGFloat cellHeight = extent.size.height + spacingY;

	// Seat the text inside a transparent cell anchored at the origin so CIAffineTile repeats
	// a cell that carries the spacing as its own margin.
	CGFloat dx = spacingX / 2.0 - CGRectGetMinX(extent);
	CGFloat dy = spacingY / 2.0 - CGRectGetMinY(extent);
	CIImage *cell = [text imageByApplyingTransform:CGAffineTransformMakeTranslation(dx, dy)];
	cell = [cell imageByCroppingToRect:CGRectMake(0.0, 0.0, cellWidth, cellHeight)];

	NSAffineTransform *identity = [NSAffineTransform transform];
	CIImage *tiled = [cell imageByApplyingFilter:@"CIAffineTile"
							 withInputParameters:@{ kCIInputTransformKey: identity }];

	CGFloat radians = -45.0 * M_PI / 180.0;
	CGAffineTransform rotation = CGAffineTransformIdentity;
	rotation = CGAffineTransformTranslate(rotation, CGRectGetMidX(frame), CGRectGetMidY(frame));
	rotation = CGAffineTransformRotate(rotation, radians);
	rotation = CGAffineTransformTranslate(rotation, -CGRectGetMidX(frame), -CGRectGetMidY(frame));
	return [tiled imageByApplyingTransform:rotation];
}

/*! @abstract The watermark image placed in a full-resolution frame of the given pixel size. */
- (nullable CIImage *)watermarkImageForSize:(CGSize)pixelSize device:(id<MTLDevice>)device
{
	return [self watermarkImageForSize:pixelSize scale:1.0 device:device];
}

/*!
	@method		textLayerWithDensity:
	@abstract	The text rasterized at a whole number of samples per image-space unit.
	@discussion	Introduced in FxGrip 0.1.0. Core Image rounds the extent of a text image up to whole
				samples. The extent here is the one at a density of 1 multiplied by the density, so the
				layout around the text is the same at each density. */
- (nullable CIImage *)textLayerWithDensity:(CGFloat)density
{
	CIImage *text = [self textLayerForConfiguration:self.configuration];
	if (text == nil || density == 1.0) {
		return text;
	}
	CGRect extent = CGRectApplyAffineTransform(text.extent, CGAffineTransformMakeScale(density, density));
	CIImage *clear = [[CIImage imageWithColor:CIColor.clearColor] imageByCroppingToRect:extent];
	CIImage *dense = [self textLayerForConfiguration:[self.configuration configurationScaledBy:density]];
	return [[dense imageByCompositingOverImage:clear] imageByCroppingToRect:extent];
}

/*! The most samples per image-space unit the text is rasterized at. */
static const CGFloat FxGripWatermarkMaximumDensity = 8.0;

/*!
	@method		watermarkImageForSize:scale:device:
	@abstract	Builds the watermark image placed in a frame of the given pixel size and scale.
	@discussion	Introduced in FxGrip 0.1.0. The watermark is laid out at full resolution, or at the next
				whole multiple of it for an enlarged frame, and the finished layout is scaled to the frame.
				Text laid out at the frame's own resolution would drift, because each repeat of the text
				rounds to whole pixels. The result is cropped to the frame and is opaque; the
				opacity applies at composite time. Returns nil when the text is empty, the size is
				not positive, or text generation fails. */
- (nullable CIImage *)watermarkImageForSize:(CGSize)pixelSize scale:(CGFloat)scale device:(id<MTLDevice>)device
{
	if (!isfinite(scale) || scale <= 0.0) {
		scale = 1.0;
	}
	// The tolerance keeps a host's rounding error in a scale of 1 from doubling the density.
	const CGFloat density = MIN(MAX(ceil(scale - 0.001), 1.0), FxGripWatermarkMaximumDensity);
	const CGFloat pixelsPerSample = scale / density;
	FxGripWatermarkConfiguration *configuration = [self.configuration configurationScaledBy:density];
	if (configuration.text.length == 0 || pixelSize.width <= 0.0 || pixelSize.height <= 0.0) {
		return nil;
	}
	CIImage *text = [self textLayerWithDensity:density];
	if (text == nil) {
		return nil;
	}

	CGRect frame = CGRectMake(0.0, 0.0, pixelSize.width / pixelsPerSample, pixelSize.height / pixelsPerSample);
	CIImage *placed = nil;
	switch (configuration.style) {
		case FxGripWatermarkStyleDiagonalTiled:
			placed = [self diagonalTiledImageFromText:text frame:frame spacing:configuration.tileSpacing];
			break;
		case FxGripWatermarkStyleBanner:
			placed = [self bannerImageFromText:text frame:frame angle:configuration.angleDegrees];
			break;
		case FxGripWatermarkStyleCorner:
			placed = [self cornerImageFromText:text frame:frame corner:configuration.corner inset:configuration.inset];
			break;
		case FxGripWatermarkStyleSingle:
		default:
			placed = [self centeredImageFromText:text frame:frame angle:configuration.angleDegrees];
			break;
	}
	if (placed == nil) {
		return nil;
	}
	if (pixelsPerSample != 1.0) {
		placed = [placed imageByApplyingTransform:CGAffineTransformMakeScale(pixelsPerSample, pixelsPerSample)];
	}
	return [placed imageByCroppingToRect:CGRectMake(0.0, 0.0, pixelSize.width, pixelSize.height)];
}

/*! @abstract Composites the watermark onto a tile whose values are encoded as its color space says. */
- (BOOL)renderOntoImageTile:(FxImageTile *)destinationImage
					  error:(NSError *_Nullable *_Nullable)outError
{
	return [self renderOntoImageTile:destinationImage colorInfo:kFxImageColorInfo_RGB_GAMMA_VIDEO error:outError];
}

/*!
	@method		renderOntoImageTile:colorInfo:error:
	@abstract	Composites the configured watermark onto the destination tile.
	@discussion	Introduced in FxGrip 0.1.0. Returns NO and sets outError when the tile has no
				backing Metal device or texture. Returns YES with no change when the text is empty
				or the watermark image is nil. */
- (BOOL)renderOntoImageTile:(FxImageTile *)destinationImage
				  colorInfo:(FxImageColorInfo)colorInfo
					  error:(NSError *_Nullable *_Nullable)outError
{
	if (self.configuration.text.length == 0) {
		return YES;
	}
	id<MTLDevice> device = destinationImage.device;
	id<MTLTexture> outputTexture = device ? [destinationImage metalTextureForDevice:device] : nil;
	if (device == nil || outputTexture == nil) {
		if (outError != NULL) {
			*outError = [NSError errorWithDomain:FxGripPlugErrorDomain
											code:kFxGripError_WatermarkNoDevice
										userInfo:@{ NSLocalizedDescriptionKey:
														@"the tile has no backing Metal device" }];
		}
		return NO;
	}

	CGSize pixelSize = CGSizeMake(outputTexture.width, outputTexture.height);
	// One factor for both axes keeps the letters' proportions. The larger axis is the render scale when the
	// image has pixels wider than high, or when a layer turned in 3D is foreshortened along one axis.
	const simd_float2 pixelScale = destinationImage.pixelScale;
	CIImage *watermark = [self watermarkImageForSize:pixelSize scale:MAX(pixelScale.x, pixelScale.y) device:device];
	if (watermark == nil) {
		return YES;
	}
	return [destinationImage fxg_compositeCIImage:watermark opacity:self.configuration.opacity colorInfo:colorInfo error:outError];
}

@end
