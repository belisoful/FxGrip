/*!
	@file       FxTileImage+FxGrip.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxTileImage+FxGrip
	@abstract   Implements the FxImageTile device, format, coordinate, and compositing helpers.
	@discussion Introduced in FxGrip 0.1.0. The free functions transform a rectangle's four
	            corners and take their bounding box, so a rotated transform still yields a
	            covering rectangle. The compositing path renders the overlay alone into a half-float
	            texture and blends that texture over the tile on the GPU, so the picture is never
	            copied or converted.
*/

#import "FxTileImage+FxGrip.h"
#import "FxGripRect.h"
#import "FxGripErrors.h"
#import "FxGripTextImage.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripShaderPipelineInternal.h"
#import "FxGripOSCShaderTypes.h"
#import <objc/runtime.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import "FxGrip_ARC.h"

/*! @abstract The bounding image-space rectangle of pixelBounds under inverseTransform; CGRectZero when it is nil. */
CGRect FxGripImageRectForPixelBounds(FxRect pixelBounds, FxMatrix44 *inverseTransform)
{
	if (inverseTransform == nil) {
		return CGRectZero;
	}
	CGPoint corners[4];
	FxGripCGRectGetCorners(FxGripRectToCGRect(pixelBounds), corners);
	for (NSUInteger index = 0; index < 4; index++) {
		corners[index] = [inverseTransform transform2DPoint:corners[index]];
	}
	return FxGripCGRectBoundingPoints(corners, 4);
}

/*! A pixel edge limited to the range an FxRect holds. */
static SInt32 FxGripSaturatedPixel(double edge)
{
	return (SInt32)MIN(MAX(edge, (double)INT32_MIN), (double)INT32_MAX);
}

/*! @abstract The pixel bounds covering imageRect under transform, rounded outward; the empty rectangle when it is nil. */
FxRect FxGripPixelBoundsForImageRect(CGRect imageRect, FxMatrix44 *transform)
{
	if (transform == nil) {
		return FxGripRectZero();
	}
	CGPoint corners[4];
	FxGripCGRectGetCorners(imageRect, corners);
	for (NSUInteger index = 0; index < 4; index++) {
		corners[index] = [transform transform2DPoint:corners[index]];
	}
	CGRect box = FxGripCGRectBoundingPoints(corners, 4);
	const double tolerance = 1.0e-3;
	return FxGripRectMake(FxGripSaturatedPixel(floor(CGRectGetMinX(box) + tolerance)),
						  FxGripSaturatedPixel(floor(CGRectGetMinY(box) + tolerance)),
						  FxGripSaturatedPixel(ceil(CGRectGetMaxX(box) - tolerance)),
						  FxGripSaturatedPixel(ceil(CGRectGetMaxY(box) - tolerance)));
}

/*!
	@abstract	Resolves the tile's Metal device and pixel format, and converts tile coordinates.
	@discussion	Introduced in FxGrip 0.1.0. The device lookup caches the resolved device on the
				tile as an associated object.
*/
@implementation FxImageTile (FxGrip)

/*!
	@method		device
	@abstract	The MTLDevice for the tile's device registry ID.
	@discussion	Introduced in FxGrip 0.1.0. A device cached on the tile is reused when its
				registry ID still matches. Otherwise the matching device is found among all Metal
				devices and cached. */
- (id<MTLDevice>)device
{
	void *deviceKey = @selector(device);
	id<MTLDevice>   foundDevice = objc_getAssociatedObject(self, deviceKey);
	
	if (foundDevice && foundDevice.registryID == self.deviceRegistryID) {
		return foundDevice;
	}
	
	foundDevice = nil;
	// Didn't find one, so create one with the right settings
	NSArray<id<MTLDevice>>* devices = MTLCopyAllDevices();
	foundDevice = nil;
	for (id<MTLDevice> nextDevice in devices)
	{
		if (nextDevice.registryID == self.deviceRegistryID)
		{
			foundDevice = nextDevice;
			break;
		}
	}
	NARC_RELEASE(devices);
	
	if (foundDevice) {
		objc_setAssociatedObject(self, deviceKey, foundDevice, OBJC_ASSOCIATION_RETAIN);
	}
	
	return NARC_RETAIN_AUTORELEASE(foundDevice);
}

- (OSType)pixelFormat
{
	return self.ioSurface.pixelFormat;
}

/*! @abstract The IOSurface pixel format mapped to a MTLPixelFormat; zero and a log for an unexpected format. */
- (MTLPixelFormat)metalPixelFormat
{
	MTLPixelFormat  result = 0;
	OSType pixelFormat = self.ioSurface.pixelFormat;
	switch (pixelFormat)
	{
		case kCVPixelFormatType_32BGRA:
			result = MTLPixelFormatBGRA8Unorm;
			break;
			
		case kCVPixelFormatType_32RGBA:
			result = MTLPixelFormatRGBA8Unorm;
			break;
			
		case kCVPixelFormatType_64RGBALE:
			result = MTLPixelFormatRGBA16Unorm;
			break;
			
		case kCVPixelFormatType_64RGBAHalf: // Most Common Case
			result = MTLPixelFormatRGBA16Float;
			break;
			
		case kCVPixelFormatType_128RGBAFloat:
			result = MTLPixelFormatRGBA32Float;
			break;
			
			
		default:
			NSLog (@"Got an unexpected pixel format in the IOSurface: %c%c%c%c",
				   (pixelFormat >> 24) & 0x000000FF,
				   (pixelFormat >> 16) & 0x000000FF,
				   (pixelFormat >> 8) & 0x000000FF,
				   (pixelFormat & 0x000000FF));
			break;
	}
	
	return result;
}

- (id<MTLTexture>)metalTexture
{
	return [self metalTextureForDevice:self.device];
}

- (BOOL)firstRowIsTop
{
	if (self.imageOrigin == kFxImageOrigin_TOP_LEFT) {
		return YES;
	}
	FxMatrix44 *transform = self.pixelTransform;
	if (transform == nil) {
		return NO;
	}
	const FxPoint2D origin = [transform transform2DPoint:(FxPoint2D){ 0.0, 0.0 }];
	const FxPoint2D right = [transform transform2DPoint:(FxPoint2D){ 1.0, 0.0 }];
	const FxPoint2D up = [transform transform2DPoint:(FxPoint2D){ 0.0, 1.0 }];
	return (right.x - origin.x) * (up.y - origin.y) - (right.y - origin.y) * (up.x - origin.x) < 0.0;
}

- (nullable CIImage *)fxg_CIImage
{
	IOSurfaceRef surface = (__bridge IOSurfaceRef)self.ioSurface;
	CIImage *image = surface != NULL ? [CIImage imageWithIOSurface:surface] : nil;
	if (self.firstRowIsTop) {
		return image;
	}
	return [image imageByApplyingCGOrientation:kCGImagePropertyOrientationDownMirrored];
}

- (CGPoint)imagePointFromPixelPoint:(CGPoint)pixelPoint
{
	return [self.inversePixelTransform transform2DPoint:pixelPoint];
}

- (CGPoint)pixelPointFromImagePoint:(CGPoint)imagePoint
{
	return [self.pixelTransform transform2DPoint:imagePoint];
}

- (CGRect)imageSpaceBounds
{
	return FxGripImageRectForPixelBounds(self.imagePixelBounds, self.inversePixelTransform);
}

- (FxRect)pixelBoundsForImageRect:(CGRect)imageRect
{
	return FxGripPixelBoundsForImageRect(imageRect, self.pixelTransform);
}

- (CGRect)imageRectForPixelBounds:(FxRect)pixelBounds
{
	return FxGripImageRectForPixelBounds(pixelBounds, self.inversePixelTransform);
}

- (simd_float2)pixelScale
{
	return FxGripShaderPixelScale(self.pixelTransform);
}

@end


/*!
	@abstract	Composites a Core Image overlay or rasterized text onto the tile's output texture.
	@discussion	Introduced in FxGrip 0.1.0. The GPU blends each overlay into the output texture.
*/
@implementation FxImageTile (FxGripText)

/*! Where a texture lands on the output texture, in columns and rows. */
typedef struct {
	CGFloat firstColumn;
	CGFloat lastColumn;
	CGFloat firstRow;	/*!< The output row the texture's first row edge lands on. */
	CGFloat lastRow;
} FxGripOverlayQuad;

/*! Blends a premultiplied texture over the output texture; NO when the pipeline is missing or the GPU fails. */
static BOOL FxGripBlendOverlay(FxGripMTLCommandQueue *commandQueue, id<MTLCommandBuffer> commandBuffer, id<MTLTexture> overlay,
							   id<MTLTexture> output, FxGripOverlayQuad quad, float opacity, NSError *_Nullable *_Nullable outError)
{
	FxGripMTLPipelineOptions *options = [FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModePremultipliedOver];
	id<MTLRenderPipelineState> pipeline =
		[commandQueue.deviceCacheItem pipelineStateWithLibrary:[FxGripMTLDeviceCache frameworkLibraryForDevice:output.device]
												  vertexShader:@"fxGripOSCTexturedVertexShader"
												fragmentShader:@"fxGripOSCTexturedFragmentShader"
												constantValues:nil
											 specializedFormat:nil
													   options:options];
	if (pipeline == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The overlay pipeline is missing.", nil);
	}

	FxGripOSCTexturedVertex vertices[4];
	for (NSUInteger index = 0; index < 4; index++) {
		BOOL last = (index & 1) != 0;
		BOOL lastRow = (index & 2) != 0;
		CGFloat column = last ? quad.lastColumn : quad.firstColumn;
		CGFloat row = lastRow ? quad.lastRow : quad.firstRow;
		vertices[index].position = simd_make_float2((float)(column - output.width / 2.0), (float)(output.height / 2.0 - row));
		vertices[index].texCoord = simd_make_float2(last ? 1.0f : 0.0f, lastRow ? 1.0f : 0.0f);
	}
	const simd_uint2 viewportSize = { (unsigned int)output.width, (unsigned int)output.height };
	const simd_float4 tint = { opacity, opacity, opacity, opacity };

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = output;
	pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
	[encoder setRenderPipelineState:pipeline];
	[encoder setVertexBytes:vertices length:sizeof(vertices) atIndex:FxGripOSCVertexInputIndexVertices];
	[encoder setVertexBytes:&viewportSize length:sizeof(viewportSize) atIndex:FxGripOSCVertexInputIndexViewportSize];
	[encoder setFragmentTexture:overlay atIndex:FxGripOSCFragmentTextureIndexColor];
	[encoder setFragmentBytes:&tint length:sizeof(tint) atIndex:FxGripOSCFragmentInputIndexColor];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	if (commandBuffer.status != MTLCommandBufferStatusCompleted) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The overlay failed to draw.", commandBuffer.error);
	}
	return YES;
}

/*!
	The color space of a tile's values. The host names the project's color space with its transfer curve, for a
	linear tile too, so a linear tile takes the linear form. sRGB replaces a space Core Image does not render to.
*/
static CGColorSpaceRef FxGripCreateOverlayColorSpace(FxImageTile *tile, FxImageColorInfo colorInfo)
{
	CGColorSpaceRef colorSpace = tile.colorSpace;
	if (colorSpace == NULL || CGColorSpaceGetModel(colorSpace) != kCGColorSpaceModelRGB || !CGColorSpaceSupportsOutput(colorSpace)) {
		colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	} else {
		CGColorSpaceRetain(colorSpace);
	}
	if (colorInfo == kFxImageColorInfo_RGB_LINEAR) {
		CGColorSpaceRef linear = CGColorSpaceCreateExtendedLinearized(colorSpace);
		CGColorSpaceRelease(colorSpace);
		colorSpace = linear ?: CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
	}
	return colorSpace;
}

/*! @abstract Blends an overlay over a tile whose values are encoded as its color space says. */
- (BOOL)fxg_compositeCIImage:(CIImage *)overlay
					 opacity:(CGFloat)opacity
					   error:(NSError *_Nullable *_Nullable)outError
{
	return [self fxg_compositeCIImage:overlay opacity:opacity colorInfo:kFxImageColorInfo_RGB_GAMMA_VIDEO error:outError];
}

/*!
	@method		fxg_compositeCIImage:opacity:colorInfo:error:
	@abstract	Blends a Core Image overlay over the tile's output texture.
	@discussion	Introduced in FxGrip 0.1.0. Core Image renders the part of the overlay on the tile into
				a half-float texture, in the tile's color space, and the GPU blends that texture over
				the output. */
- (BOOL)fxg_compositeCIImage:(CIImage *)overlay
					 opacity:(CGFloat)opacity
				   colorInfo:(FxImageColorInfo)colorInfo
					   error:(NSError *_Nullable *_Nullable)outError
{
	if (overlay == nil) {
		return YES;
	}
	id<MTLDevice> gpuDevice = self.device;
	id<MTLTexture> outputTexture = gpuDevice ? [self metalTextureForDevice:gpuDevice] : nil;
	if (outputTexture == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkNoDevice, @"The tile has no backing Metal device.", nil);
	}
	CGRect bounds = CGRectIntersection(overlay.extent, CGRectMake(0.0, 0.0, outputTexture.width, outputTexture.height));
	if (CGRectIsEmpty(bounds) || opacity <= 0.0) {
		return YES;
	}
	bounds = CGRectIntegral(bounds);

	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
																						  width:(NSUInteger)bounds.size.width
																						 height:(NSUInteger)bounds.size.height
																					  mipmapped:NO];
	descriptor.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
	descriptor.storageMode = MTLStorageModePrivate;
	id<MTLTexture> overlayTexture = NARC_AUTORELEASE([gpuDevice newTextureWithDescriptor:descriptor]);
	FxGripMTLCommandQueue *commandQueue = [FxGripMTLDeviceCache scopedCommandQueueForImageTile:self];
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	if (overlayTexture == nil || commandBuffer == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The overlay texture could not be created.", nil);
	}
	commandBuffer.label = @"FxGrip overlay";

	CIContext *ciContext = [CIContext contextWithMTLDevice:gpuDevice
												   options:@{ kCIContextWorkingFormat: @(kCIFormatRGBAh),
															  kCIContextCacheIntermediates: @NO }];
	CGColorSpaceRef colorSpace = FxGripCreateOverlayColorSpace(self, colorInfo);
	[ciContext render:overlay toMTLTexture:overlayTexture commandBuffer:commandBuffer bounds:bounds colorSpace:colorSpace];
	CGColorSpaceRelease(colorSpace);

	// Row 0 of the overlay texture is the lowest y of the overlay.
	BOOL bottomFirst = FxGripShaderRowsAscend(self) && !FxGripShaderIsLeftHanded(self);
	CGFloat height = outputTexture.height;
	FxGripOverlayQuad quad = {
		.firstColumn = CGRectGetMinX(bounds),
		.lastColumn = CGRectGetMaxX(bounds),
		.firstRow = bottomFirst ? CGRectGetMinY(bounds) : height - CGRectGetMinY(bounds),
		.lastRow = bottomFirst ? CGRectGetMaxY(bounds) : height - CGRectGetMaxY(bounds),
	};
	return FxGripBlendOverlay(commandQueue, commandBuffer, overlayTexture, outputTexture, quad, (float)MIN(opacity, 1.0), outError);
}

/*! @abstract Draws text over a tile whose values are encoded as its color space says. */
- (BOOL)fxg_drawText:(NSString *)text
		 attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
	   atPixelPoint:(CGPoint)pixelPoint
			  error:(NSError *_Nullable *_Nullable)outError
{
	return [self fxg_drawText:text attributes:attributes atPixelPoint:pixelPoint colorInfo:kFxImageColorInfo_RGB_GAMMA_VIDEO error:outError];
}

/*!
	@method		fxg_drawText:attributes:atPixelPoint:colorInfo:error:
	@abstract	Rasterizes text and composites it onto the tile at the pixel point.
	@discussion	Introduced in FxGrip 0.1.0. The text rasterizes in linear light with no padding, so
				Core Image converts its colors to the tile's color space. */
- (BOOL)fxg_drawText:(NSString *)text
		 attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
	   atPixelPoint:(CGPoint)pixelPoint
		  colorInfo:(FxImageColorInfo)colorInfo
			  error:(NSError *_Nullable *_Nullable)outError
{
	NSAttributedString *attributed = NARC_AUTORELEASE([[NSAttributedString alloc] initWithString:text attributes:attributes]);
	id<MTLTexture> textTexture = [FxGripTextImage textureForAttributedString:attributed
																	 padding:0
																	 options:FxGripTextImageLinear
																	  device:self.device];
	if (textTexture == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The text produced no image.", nil);
	}
	CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
	CIImage *textImage = [CIImage imageWithMTLTexture:textTexture options:@{ kCIImageColorSpace: (__bridge id)colorSpace }];
	CGColorSpaceRelease(colorSpace);
	textImage = [textImage imageByApplyingTransform:CGAffineTransformMakeTranslation(pixelPoint.x, pixelPoint.y)];
	return [self fxg_compositeCIImage:textImage opacity:1.0 colorInfo:colorInfo error:outError];
}

- (CGRect)fxg_pixelRectForAttributedString:(NSAttributedString *)text centeredAtPoint:(CGPoint)point
{
	CGSize size = [FxGripTextImage sizeOfAttributedString:text];
	simd_float2 scale = self.pixelScale;
	CGFloat width = size.width * scale.x;
	CGFloat height = size.height * scale.y;

	CGRect image = FxGripRectToCGRect(self.imagePixelBounds);
	CGFloat fromLowestY = FxGripShaderIsLeftHanded(self) ? 1.0 - point.y : point.y;
	return CGRectMake(CGRectGetMinX(image) + point.x * CGRectGetWidth(image) - width / 2.0,
					  CGRectGetMinY(image) + fromLowestY * CGRectGetHeight(image) - height / 2.0,
					  width, height);
}

/*!
	@method		fxg_drawAttributedString:inPixelRect:colorInfo:error:
	@abstract	Blends text into the tile's output texture.
	@discussion	Introduced in FxGrip 0.1.0. A linear tile takes text rasterized in linear light. A tile
				in video gamma takes the text's sRGB values as they are. */
- (BOOL)fxg_drawAttributedString:(NSAttributedString *)text
					 inPixelRect:(CGRect)pixelRect
					   colorInfo:(FxImageColorInfo)colorInfo
						   error:(NSError *_Nullable *_Nullable)outError
{
	if (text.length == 0 || CGRectIsEmpty(pixelRect)) {
		return YES;
	}
	id<MTLDevice> gpuDevice = self.device;
	id<MTLTexture> outputTexture = gpuDevice ? [self metalTextureForDevice:gpuDevice] : nil;
	if (outputTexture == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkNoDevice, @"The tile has no backing Metal device.", nil);
	}

	BOOL linear = colorInfo == kFxImageColorInfo_RGB_LINEAR;
	id<MTLTexture> textTexture = [FxGripTextImage textureForAttributedString:text
																	 padding:0
																	 options:linear ? FxGripTextImageLinear : FxGripTextImageDefault
																	  device:gpuDevice];
	if (!linear) {
		textTexture = NARC_AUTORELEASE([textTexture newTextureViewWithPixelFormat:MTLPixelFormatRGBA8Unorm]);
	}

	if (textTexture == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The text produced no image.", nil);
	}

	// Row 0 of the text texture is the bottom of the text.
	FxRect tile = self.tilePixelBounds;
	BOOL rowsAscend = FxGripShaderRowsAscend(self);
	BOOL bottomIsLowestY = !FxGripShaderIsLeftHanded(self);
	CGFloat bottom = bottomIsLowestY ? CGRectGetMinY(pixelRect) : CGRectGetMaxY(pixelRect);
	CGFloat top = bottomIsLowestY ? CGRectGetMaxY(pixelRect) : CGRectGetMinY(pixelRect);
	FxGripOverlayQuad quad = {
		.firstColumn = CGRectGetMinX(pixelRect) - tile.left,
		.lastColumn = CGRectGetMaxX(pixelRect) - tile.left,
		.firstRow = rowsAscend ? bottom - tile.bottom : tile.top - bottom,
		.lastRow = rowsAscend ? top - tile.bottom : tile.top - top,
	};
	FxGripMTLCommandQueue *commandQueue = [FxGripMTLDeviceCache scopedCommandQueueForImageTile:self];
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	commandBuffer.label = @"FxGrip text";
	return FxGripBlendOverlay(commandQueue, commandBuffer, textTexture, outputTexture, quad, 1.0f, outError);
}

@end
