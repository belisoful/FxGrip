/*!
	@file       FxGripShaderPasses.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderPasses
	@abstract   Implements the mask pass and the fit of a picture.
	@discussion Introduced in FxGrip 0.1.0.
*/

#import "FxGripShaderPasses.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripRect.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

/*! The uniform struct of the mask pass; matches FxGripShaderMaskAmount in its source. */
typedef struct {
	float mix;
	uint32_t hasMask;
	uint32_t invert;
} FxGripShaderMaskAmount;

static FxGripShaderPipeline *FxGripShaderPassPipeline(NSString *source, NSString *functionName)
{
	return NARC_AUTORELEASE([[FxGripShaderPipeline alloc] initWithSource:source
																metadata:[FxGripShaderMetadata metadataWithSource:source error:NULL]
													fragmentFunctionName:functionName]);
}

static FxGripShaderPipeline *FxGripShaderMaskPipeline(void)
{
	static FxGripShaderPipeline *pipeline = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// A pixel center that lands on a texel center reads that texel exactly.
		pipeline = NARC_RETAIN(FxGripShaderPassPipeline(
			@"struct FxGripShaderMaskAmount { float mix; uint hasMask; uint invert; };\n"
			@"fragment float4 fxGripShaderMask(FxGripShaderVertexOut in [[stage_in]],\n"
			@"                                 texture2d<float> source [[texture(0)]],\n"
			@"                                 texture2d<float, access::read> result [[texture(1)]],\n"
			@"                                 texture2d<float> mask [[texture(2)]],\n"
			@"                                 constant FxGripShaderMaskAmount &amount [[buffer(0)]],\n"
			@"                                 constant FxGripShaderTile &tile [[buffer(1)]])\n"
			@"{\n"
			@"    constexpr sampler bilinear(filter::linear, address::clamp_to_zero, coord::pixel);\n"
			@"    float2 texel = in.texCoord * float2(source.get_width(), source.get_height());\n"
			@"    float2 center = floor(texel) + 0.5;\n"
			@"    float4 original = source.sample(bilinear, all(abs(texel - center) < 0.01) ? center : texel);\n"
			@"    float shown = amount.mix;\n"
			@"    if (amount.hasMask != 0u) {\n"
			@"        float2 place = fxGripShaderTexCoord(tile, 2u, in.imagePixel) * float2(mask.get_width(), mask.get_height());\n"
			@"        float inside = saturate(mask.sample(bilinear, place).a);\n"
			@"        shown *= amount.invert != 0u ? 1.0 - inside : inside;\n"
			@"    }\n"
			@"    return mix(original, result.read(uint2(in.position.xy)), shown);\n"
			@"}\n", @"fxGripShaderMask"));
	});
	return pipeline;
}

static FxGripShaderPipeline *FxGripShaderFitPipeline(void)
{
	static FxGripShaderPipeline *pipeline = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		pipeline = NARC_RETAIN(FxGripShaderPassPipeline(
			@"fragment float4 fxGripShaderFit(FxGripShaderVertexOut in [[stage_in]], texture2d<float> picture [[texture(0)]])\n"
			@"{\n"
			@"    constexpr sampler bilinear(filter::linear, address::clamp_to_edge, coord::pixel);\n"
			@"    if (any(in.texCoord < 0.0) || any(in.texCoord > 1.0)) {\n"
			@"        return float4(0.0);\n"
			@"    }\n"
			@"    float2 texel = in.texCoord * float2(picture.get_width(), picture.get_height());\n"
			@"    float2 center = floor(texel) + 0.5;\n"
			@"    return picture.sample(bilinear, all(abs(texel - center) < 0.01) ? center : texel);\n"
			@"}\n", @"fxGripShaderFit"));
	});
	return pipeline;
}

#pragma mark Mask

/*! The tile of the mask image; nil when the metadata names none, or the image well is empty. */
static FxImageTile *FxGripShaderMaskTile(FxGripShaderGeometry geometry)
{
	NSString *image = geometry.metadata.properties[kFxGripShaderProperty_Mask][kFxGripShaderProperty_Image];
	id tile = image != nil ? FxGripShaderTilesForKey(geometry.metadata, geometry.values, image, geometry.sourceImages).firstObject : nil;
	return tile == NSNull.null || FxGripRectIsEmpty([(FxImageTile *)tile imagePixelBounds]) ? nil : tile;
}

static double FxGripShaderMaskMix(FxGripShaderGeometry geometry)
{
	NSString *key = geometry.metadata.properties[kFxGripShaderProperty_Mask][kFxGripShaderProperty_Mix];
	NSNumber *mix = key != nil ? [geometry.values componentsForKey:key].firstObject : nil;
	return mix != nil ? MIN(MAX(mix.doubleValue, 0.0), 1.0) : 1.0;
}

BOOL FxGripShaderMaskApplies(FxGripShaderGeometry geometry)
{
	if (geometry.metadata.properties[kFxGripShaderProperty_Mask] == nil) {
		return NO;
	}
	return FxGripShaderMaskTile(geometry) != nil || FxGripShaderMaskMix(geometry) < 1.0;
}

/*! The texture of a tile, or transparent black for a tile the host delivers no surface for. */
static id<MTLTexture> FxGripShaderTextureOfTile(FxImageTile *tile, id<MTLDevice> device)
{
	id<MTLTexture> texture = tile.ioSurface != nil ? [tile metalTextureForDevice:device] : nil;
	return texture ?: FxGripShaderEmptyTexture(device);
}

BOOL FxGripShaderEncodeMask(FxGripShaderGeometry geometry,
							id<MTLTexture> result,
							id<MTLTexture> output,
							id<MTLCommandBuffer> commandBuffer,
							NSError **error)
{
	id<MTLDevice> device = commandBuffer.device;
	FxGripShaderPipeline *pipeline = FxGripShaderMaskPipeline();
	FxGripShaderPipelineState *state = [pipeline stateForDevice:device pixelFormat:output.pixelFormat
														 values:NARC_AUTORELEASE([FxGripShaderValues new]) error:error];
	if (state == nil) {
		return NO;
	}
	FxImageTile *mask = FxGripShaderMaskTile(geometry);
	FxImageTile *source = geometry.sourceImages.firstObject;
	if (source.parameterID != 0 || source.ioSurface == nil) {
		source = nil;
	}
	FxGripShaderMaskAmount amount = {
		.mix = (float)FxGripShaderMaskMix(geometry),
		.hasMask = mask != nil ? 1u : 0u,
	};
	NSString *invertKey = geometry.metadata.properties[kFxGripShaderProperty_Mask][kFxGripShaderProperty_Invert];
	amount.invert = invertKey != nil && [geometry.values componentsForKey:invertKey].firstObject.boolValue ? 1u : 0u;

	simd_float2 pixelScale = FxGripShaderPixelScale(geometry.destinationImage.pixelTransform);
	NSMutableDictionary<NSNumber *, FxImageTile *> *tiles = [NSMutableDictionary dictionary];
	tiles[@0] = source;
	// The pass has no placements in its metadata, so the source shows in its own place.
	FxGripShaderGeometry unplaced = { pipeline.metadata, geometry.values, geometry.sourceImages, geometry.destinationImage };
	FxGripShaderTile tile = FxGripShaderMakeTile(unplaced, tiles, 3, pixelScale);
	if (mask != nil) {
		tile.textures[2] = FxGripShaderMakeTile(geometry, @{ @2: mask }, 3, pixelScale).textures[2];
	}

	id<MTLRenderCommandEncoder> encoder = FxGripShaderRenderEncoder(output, commandBuffer);
	encoder.label = pipeline.fragmentFunctionName;
	[encoder setRenderPipelineState:state.renderPipelineState];
	[encoder setVertexBytes:&tile length:sizeof(tile) atIndex:0];
	[encoder setFragmentBytes:&amount length:sizeof(amount) atIndex:kFxGripShaderUniformBufferIndex];
	[encoder setFragmentBytes:&tile length:sizeof(tile) atIndex:kFxGripShaderTileBufferIndex];
	[encoder setFragmentTexture:FxGripShaderTextureOfTile(source, device) atIndex:0];
	[encoder setFragmentTexture:result atIndex:1];
	[encoder setFragmentTexture:FxGripShaderTextureOfTile(mask, device) atIndex:2];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	return YES;
}

#pragma mark Fit

BOOL FxGripShaderDrawTexture(id<MTLTexture> texture, FxImageTile *regionTile, FxImageTile *destinationTile, NSError **error)
{
	id<MTLDevice> device = [FxGripMTLDeviceCache metalDeviceFromID:destinationTile.deviceRegistryID];
	id<MTLTexture> output = device != nil ? [destinationTile metalTextureForDevice:device] : nil;
	if (output == nil) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The destination tile has no Metal texture.", nil);
	}
	FxGripShaderPipeline *pipeline = FxGripShaderFitPipeline();
	FxGripShaderPipelineState *state = [pipeline stateForDevice:device pixelFormat:output.pixelFormat
														 values:NARC_AUTORELEASE([FxGripShaderValues new]) error:error];
	if (state == nil) {
		return NO;
	}
	id<MTLCommandBuffer> commandBuffer = [[FxGripMTLDeviceCache scopedCommandQueueForImageTile:destinationTile] commandBuffer];
	if (commandBuffer == nil) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"No Metal command queue is available for the destination tile.", nil);
	}
	commandBuffer.label = pipeline.fragmentFunctionName;

	FxGripShaderTile tile = FxGripShaderMakeRegionTile(destinationTile, regionTile ?: destinationTile,
													   regionTile != nil ? regionTile.tilePixelBounds : destinationTile.imagePixelBounds);
	id<MTLRenderCommandEncoder> encoder = FxGripShaderRenderEncoder(output, commandBuffer);
	[encoder setRenderPipelineState:state.renderPipelineState];
	[encoder setVertexBytes:&tile length:sizeof(tile) atIndex:0];
	[encoder setFragmentTexture:texture atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	if (commandBuffer.status == MTLCommandBufferStatusError) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, [NSString stringWithFormat:
			@"The picture fails to draw: %@", commandBuffer.error.localizedDescription], commandBuffer.error);
	}
	return YES;
}
