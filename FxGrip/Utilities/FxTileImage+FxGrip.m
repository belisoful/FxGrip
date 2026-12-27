/*!
	@file       FxTileImage+FxGrip.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxTileImage+FxGrip
	@abstract   Implements the FxImageTile device, format, coordinate, and compositing helpers.
	@discussion Introduced in FxGrip 0.1.0. The free functions transform a rectangle's four
	            corners and take their bounding box, so a rotated transform still yields a
	            covering rectangle. The compositing path reads the tile texture as a CIImage,
	            source-over composites the overlay through a CIContext, and scales the result back
	            onto the output texture with an MPS bilinear encoder.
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
#import <MetalKit/MetalKit.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <BEFoundation/CIImage+BExtension.h>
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
	@discussion	Introduced in FxGrip 0.1.0. Compositing reads the output texture, source-over
				combines the overlay, and writes the result back.
*/
@implementation FxImageTile (FxGripText)

/*!
	@method		fxg_compositeCIImage:opacity:error:
	@abstract	Source-over composites a Core Image overlay onto the tile's output texture.
	@discussion	Introduced in FxGrip 0.1.0. The overlay's alpha is scaled by opacity. The
				combined image renders through a CIContext to a CGImage, loads as a texture, and
				an MPS bilinear encoder writes it back to the output texture. The command buffer
				waits so the source texture outlives the GPU work. Returns NO and sets outError
				when the tile has no device or texture, or the composite produces no image; a nil
				overlay returns YES. */
- (BOOL)fxg_compositeCIImage:(CIImage *)overlay
					 opacity:(CGFloat)opacity
					   error:(NSError *_Nullable *_Nullable)outError
{
	if (overlay == nil) {
		return YES;
	}
	id<MTLDevice> gpuDevice = self.device;
	id<MTLTexture> outputTexture = gpuDevice ? [self metalTextureForDevice:gpuDevice] : nil;
	if (gpuDevice == nil || outputTexture == nil) {
		if (outError != NULL) {
			*outError = [NSError errorWithDomain:FxGripPlugErrorDomain
											code:kFxGripError_WatermarkNoDevice
										userInfo:@{ NSLocalizedDescriptionKey:
														@"the tile has no backing Metal device" }];
		}
		return NO;
	}

	CGColorSpaceRef colorSpace = [NSColorSpace sRGBColorSpace].CGColorSpace;
	CIImage *base = [CIImage imageWithMTLTexture:outputTexture
										 options:@{ kCIImageColorSpace: (__bridge id)colorSpace }];
	CIImage *combined = [CIImage combineImage:overlay alpha:opacity withImage:base];

	CIContext *ciContext = [CIContext contextWithMTLDevice:gpuDevice];
	CGRect extent = CGRectMake(0, 0, outputTexture.width, outputTexture.height);
	CGImageRef cgImage = [ciContext createCGImage:combined fromRect:extent];
	if (cgImage == NULL) {
		if (outError != NULL) {
			*outError = [NSError errorWithDomain:FxGripPlugErrorDomain
											code:kFxGripError_WatermarkRender
										userInfo:@{ NSLocalizedDescriptionKey:
														@"the composite produced no image" }];
		}
		return NO;
	}

	MTKTextureLoader *loader = [[MTKTextureLoader alloc] initWithDevice:gpuDevice];
	id<MTLTexture> sourceTexture = [loader newTextureWithCGImage:cgImage
														options:@{ MTKTextureLoaderOptionSRGB: @(YES),
																   MTKTextureLoaderOptionOrigin: MTKTextureLoaderOriginBottomLeft }
														  error:outError];
	CGImageRelease(cgImage);
	if (sourceTexture == nil) {
		return NO;
	}

	id<MTLCommandQueue> commandQueue = [FxGripMTLDeviceCache commandQueueForImageTile:self];
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	MPSImageBilinearScale *scaleEncoder = [[MPSImageBilinearScale alloc] initWithDevice:gpuDevice];
	[scaleEncoder encodeToCommandBuffer:commandBuffer sourceTexture:sourceTexture destinationTexture:outputTexture];
	// Wait so the source texture outlives the GPU work before the loader is released.
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	[FxGripMTLDeviceCache returnCommandQueue:commandQueue];

	return YES;
}

/*!
	@method		fxg_drawText:attributes:atPixelPoint:error:
	@abstract	Rasterizes text and composites it onto the tile at the pixel point.
	@discussion	Introduced in FxGrip 0.1.0. The text rasterizes opaque with no padding, translates
				to the placement, and composites at full opacity. Returns NO and sets outError
				when rasterization or compositing fails. */
- (BOOL)fxg_drawText:(NSString *)text
		 attributes:(NSDictionary<NSAttributedStringKey, id> *)attributes
	   atPixelPoint:(CGPoint)pixelPoint
			  error:(NSError *_Nullable *_Nullable)outError
{
	NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:text attributes:attributes];
	id<MTLTexture> textTexture = [FxGripTextImage textureForAttributedString:attributed padding:0 device:self.device];
	if (textTexture == nil) {
		if (outError != NULL) {
			*outError = [NSError errorWithDomain:FxGripPlugErrorDomain
											code:kFxGripError_WatermarkRender
										userInfo:@{ NSLocalizedDescriptionKey:
														@"the text produced no image" }];
		}
		return NO;
	}
	CGColorSpaceRef colorSpace = [NSColorSpace sRGBColorSpace].CGColorSpace;
	CIImage *textImage = [CIImage imageWithMTLTexture:textTexture
											 options:@{ kCIImageColorSpace: (__bridge id)colorSpace }];
	textImage = [textImage imageByApplyingTransform:CGAffineTransformMakeTranslation(pixelPoint.x, pixelPoint.y)];
	return [self fxg_compositeCIImage:textImage opacity:1.0 error:outError];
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

	FxGripMTLCommandQueue *commandQueue = [FxGripMTLDeviceCache scopedCommandQueueForImageTile:self];
	FxGripMTLPipelineOptions *options = [FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModePremultipliedOver];
	id<MTLRenderPipelineState> pipeline =
		[commandQueue.deviceCacheItem pipelineStateWithLibrary:[FxGripMTLDeviceCache frameworkLibraryForDevice:gpuDevice]
												  vertexShader:@"fxGripOSCTexturedVertexShader"
												fragmentShader:@"fxGripOSCTexturedFragmentShader"
												constantValues:nil
											 specializedFormat:nil
													   options:options];
	if (textTexture == nil || pipeline == nil) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The text produced no image.", nil);
	}

	FxRect tile = self.tilePixelBounds;
	BOOL rowsAscend = FxGripShaderRowsAscend(self);
	BOOL bottomIsLowestY = !FxGripShaderIsLeftHanded(self);
	FxGripOSCTexturedVertex vertices[4];
	for (NSUInteger index = 0; index < 4; index++) {
		BOOL right = (index & 1) != 0;
		BOOL highY = (index & 2) != 0;
		CGFloat y = highY ? CGRectGetMaxY(pixelRect) : CGRectGetMinY(pixelRect);
		CGFloat column = (right ? CGRectGetMaxX(pixelRect) : CGRectGetMinX(pixelRect)) - tile.left;
		CGFloat row = rowsAscend ? y - tile.bottom : tile.top - y;
		vertices[index].position = simd_make_float2((float)(column - outputTexture.width / 2.0), (float)(outputTexture.height / 2.0 - row));
		vertices[index].texCoord = simd_make_float2(right ? 1.0f : 0.0f, highY == bottomIsLowestY ? 1.0f : 0.0f);
	}
	const simd_uint2 viewportSize = { (unsigned int)outputTexture.width, (unsigned int)outputTexture.height };
	const simd_float4 tint = { 1.0f, 1.0f, 1.0f, 1.0f };

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = outputTexture;
	pass.colorAttachments[0].loadAction = MTLLoadActionLoad;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	commandBuffer.label = @"FxGrip text";
	id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
	[encoder setRenderPipelineState:pipeline];
	[encoder setVertexBytes:vertices length:sizeof(vertices) atIndex:FxGripOSCVertexInputIndexVertices];
	[encoder setVertexBytes:&viewportSize length:sizeof(viewportSize) atIndex:FxGripOSCVertexInputIndexViewportSize];
	[encoder setFragmentTexture:textTexture atIndex:FxGripOSCFragmentTextureIndexColor];
	[encoder setFragmentBytes:&tint length:sizeof(tint) atIndex:FxGripOSCFragmentInputIndexColor];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	if (commandBuffer.status != MTLCommandBufferStatusCompleted) {
		return FxGripShaderFail(outError, kFxGripError_WatermarkRender, @"The text failed to draw.", commandBuffer.error);
	}
	return YES;
}

@end
