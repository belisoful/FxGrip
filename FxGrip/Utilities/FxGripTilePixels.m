/*!
	@file       FxGripTilePixels.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTilePixels
	@abstract   Implements the copy of a tile's pixels to and from shared memory.
	@discussion Introduced in FxGrip 0.1.0. A compute pass converts the pixel format and the row order,
	            so one path serves every format the host uses.
*/

#import "FxGripTilePixels.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripErrors.h"
#import "FxGripRect.h"
#import "FxTileImage+FxGrip.h"
#import "FxGrip_ARC.h"

/*! Matches the struct in FxGripTilePixels.metal. */
typedef struct {
	simd_int2 textureOrigin;
	simd_uint2 bufferSize;
	uint32_t topFirst;
} FxGripTilePixelsCopy;

static BOOL FxGripTilePixelsFail(NSError **error, NSString *reason, NSError *underlying)
{
	if (error) {
		NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:reason forKey:NSLocalizedDescriptionKey];
		info[NSUnderlyingErrorKey] = underlying;
		*error = [NSError errorWithDomain:FxGripPlugErrorDomain code:kFxError_InvalidParameter userInfo:info];
	}
	return NO;
}

/*! One pipeline for each function and device. */
static id<MTLComputePipelineState> FxGripTilePixelsPipeline(id<MTLDevice> device, NSString *name, NSError **error)
{
	static NSMutableDictionary<NSString *, id<MTLComputePipelineState>> *pipelines = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		pipelines = NARC_RETAIN(NSMutableDictionary.new);
	});
	NSString *key = [NSString stringWithFormat:@"%@.%llu", name, device.registryID];
	@synchronized (pipelines) {
		id<MTLComputePipelineState> pipeline = pipelines[key];
		if (pipeline == nil) {
			id<MTLFunction> function = NARC_AUTORELEASE([[FxGripMTLDeviceCache frameworkLibraryForDevice:device] newFunctionWithName:name]);
			if (function == nil) {
				FxGripTilePixelsFail(error, @"The tile copy function is missing from the FxGrip shader library", nil);
				return nil;
			}
			pipeline = NARC_AUTORELEASE([device newComputePipelineStateWithFunction:function error:error]);
			if (pipeline != nil) {
				pipelines[key] = pipeline;
			}
		}
		return pipeline;
	}
}

@interface FxGripTilePixels ()
@property (readwrite) FxRect bounds;
@property (readwrite, strong) id<MTLBuffer> buffer;
@end

@implementation FxGripTilePixels

- (nullable instancetype)initWithTile:(FxImageTile *)tile error:(NSError **)error
{
	self = [super init];
	if (self == nil) {
		return nil;
	}
	FxRect bounds = tile.tilePixelBounds;
	if (tile.ioSurface == nil || FxGripRectIsEmpty(bounds)) {
		FxGripTilePixelsFail(error, @"The tile has no pixels", nil);
		NARC_RELEASE(self);
		return nil;
	}
	// The frame of an analysis on the CPU names no GPU. Any GPU reads its surface.
	id<MTLDevice> device = [FxGripMTLDeviceCache metalDeviceFromID:tile.deviceRegistryID] ?: NARC_AUTORELEASE(MTLCreateSystemDefaultDevice());
	NSUInteger length = (NSUInteger)(bounds.right - bounds.left) * (NSUInteger)(bounds.top - bounds.bottom) * sizeof(simd_float4);
	_bounds = bounds;
	_buffer = [device newBufferWithLength:length options:MTLResourceStorageModeShared];
	if (_buffer == nil) {
		FxGripTilePixelsFail(error, @"The tile's GPU has no memory for its pixels", nil);
		NARC_RELEASE(self);
		return nil;
	}
	return self;
}

#if !__has_feature(objc_arc)
- (void)dealloc
{
	[_buffer release];
	[super dealloc];
}
#endif

+ (nullable instancetype)pixelsForTile:(FxImageTile *)tile error:(NSError **)error
{
	FxGripTilePixels *pixels = NARC_AUTORELEASE([[self alloc] initWithTile:tile error:error]);
	if (pixels != nil) {
		memset(pixels.buffer.contents, 0, pixels.buffer.length);
	}
	return pixels;
}

+ (nullable instancetype)pixelsOfTile:(FxImageTile *)tile error:(NSError **)error
{
	FxGripTilePixels *pixels = [self pixelsForTile:tile error:error];
	return [pixels copyWithTile:tile writes:NO error:error] ? pixels : nil;
}

- (NSUInteger)width
{
	return (NSUInteger)(self.bounds.right - self.bounds.left);
}

- (NSUInteger)height
{
	return (NSUInteger)(self.bounds.top - self.bounds.bottom);
}

- (NSUInteger)rowBytes
{
	return self.width * sizeof(simd_float4);
}

- (simd_float4 *)pixels
{
	return (simd_float4 *)self.buffer.contents;
}

- (simd_float4)pixelAtX:(NSInteger)x y:(NSInteger)y
{
	FxRect bounds = _bounds;
	if (x < bounds.left || x >= bounds.right || y < bounds.bottom || y >= bounds.top) {
		return simd_make_float4(0, 0, 0, 0);
	}
	const simd_float4 *pixels = (const simd_float4 *)_buffer.contents;
	return pixels[(y - bounds.bottom) * (bounds.right - bounds.left) + (x - bounds.left)];
}

- (void)forEachRow:(void (NS_NOESCAPE ^)(simd_float4 *row, NSInteger left, NSInteger y, NSUInteger width))block
{
	FxRect bounds = self.bounds;
	NSUInteger width = self.width;
	simd_float4 *pixels = self.pixels;
	dispatch_apply(self.height, DISPATCH_APPLY_AUTO, ^(size_t row) {
		block(pixels + row * width, bounds.left, bounds.bottom + (NSInteger)row, width);
	});
}

- (BOOL)writeToTile:(FxImageTile *)tile error:(NSError **)error
{
	return [self copyWithTile:tile writes:YES error:error];
}

- (BOOL)copyWithTile:(FxImageTile *)tile writes:(BOOL)writes error:(NSError **)error
{
	if (tile.ioSurface == nil) {
		return FxGripTilePixelsFail(error, @"The tile has no pixels", nil);
	}
	id<MTLDevice> device = self.buffer.device;
	if (tile.deviceRegistryID != device.registryID && [FxGripMTLDeviceCache metalDeviceFromID:tile.deviceRegistryID] != nil) {
		return FxGripTilePixelsFail(error, @"The tile and the pixels are on different GPUs", nil);
	}
	id<MTLTexture> texture = [tile metalTextureForDevice:device];
	id<MTLComputePipelineState> pipeline = FxGripTilePixelsPipeline(device, writes ? @"fxg_tilePixelsWrite" : @"fxg_tilePixelsRead", error);
	if (texture == nil || pipeline == nil) {
		return texture == nil ? FxGripTilePixelsFail(error, @"The tile has no Metal texture", nil) : NO;
	}
	id<MTLCommandQueue> queue = [[FxGripMTLDeviceCache.deviceCache deviceWithRegistryID:device.registryID pixelFormat:[FxGripMTLDeviceCache MTLPixelFormatForImageTile:tile]] getNextFreeCommandQueue];
	id<MTLCommandBuffer> commands = [queue commandBuffer];
	if (commands == nil) {
		[FxGripMTLDeviceCache returnCommandQueue:queue];
		return FxGripTilePixelsFail(error, @"No Metal command queue is free", nil);
	}
	commands.label = @"FxGripTilePixels Copy";

	// A texture that no compute pass can write gets the pixels through a second one. That one starts with
	// the tile's own pixels, because the copy leaves those outside the bounds alone.
	id<MTLTexture> target = texture;
	if (writes && (texture.usage & MTLTextureUsageShaderWrite) == 0) {
		MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:texture.pixelFormat width:texture.width height:texture.height mipmapped:NO];
		descriptor.usage = MTLTextureUsageShaderWrite;
		descriptor.storageMode = MTLStorageModePrivate;
		target = NARC_AUTORELEASE([device newTextureWithDescriptor:descriptor]);
		[self encodeCopyFrom:texture to:target into:commands];
	}

	FxRect tileBounds = tile.tilePixelBounds;
	FxGripTilePixelsCopy copy = {
		.textureOrigin = simd_make_int2(tileBounds.left - self.bounds.left, tileBounds.bottom - self.bounds.bottom),
		.bufferSize = simd_make_uint2((uint32_t)self.width, (uint32_t)self.height),
		.topFirst = tile.firstRowIsTop,
	};
	id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
	[encoder setComputePipelineState:pipeline];
	[encoder setTexture:target atIndex:0];
	[encoder setBuffer:self.buffer offset:0 atIndex:0];
	[encoder setBytes:&copy length:sizeof(copy) atIndex:1];
	NSUInteger wide = pipeline.threadExecutionWidth;
	[encoder dispatchThreads:MTLSizeMake(texture.width, texture.height, 1)
	   threadsPerThreadgroup:MTLSizeMake(wide, MAX(pipeline.maxTotalThreadsPerThreadgroup / wide, 1), 1)];
	[encoder endEncoding];
	if (target != texture) {
		[self encodeCopyFrom:target to:texture into:commands];
	}
	[commands commit];
	[commands waitUntilCompleted];
	NSError *failure = commands.error;
	[FxGripMTLDeviceCache returnCommandQueue:queue];
	return failure == nil ? YES : FxGripTilePixelsFail(error, @"The GPU could not copy the tile", failure);
}

- (void)encodeCopyFrom:(id<MTLTexture>)from to:(id<MTLTexture>)to into:(id<MTLCommandBuffer>)commands
{
	id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
	[blit copyFromTexture:from toTexture:to];
	[blit endEncoding];
}

@end
