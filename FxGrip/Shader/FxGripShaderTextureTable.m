/*!
	@file       FxGripShaderTextureTable.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderTextureTable
	@abstract   Implements the texture table of one render.
	@discussion Introduced in FxGrip 0.1.0.
*/

#import "FxGripShaderTextureTable.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	The textures one render binds, by texture index, with the source tile behind each.
	@discussion	Introduced in FxGrip 0.1.0. A table serves one render on one thread.
*/
@implementation FxGripShaderTextureTable
{
	FxGripShaderMetadata *_metadata;
	FxGripShaderValues *_values;
	NSArray<FxImageTile *> *_sourceImages;
	NSArray<id<MTLTexture>> *_sourceTextures;
	NSDictionary<NSString *, id<MTLTexture>> *_keyedTextures;
	id<MTLDevice> _device;
	id<MTLTexture> _emptyTexture;
	NSMutableDictionary<NSNumber *, id<MTLTexture>> *_boundTextures;
	NSMutableDictionary<NSNumber *, FxImageTile *> *_boundTiles;
	NSMutableSet<NSNumber *> *_unconvertedIndexes;
	NSMapTable<id<MTLTexture>, id<MTLTexture>> *_converted;
}

+ (nullable instancetype)tableWithGeometry:(FxGripShaderGeometry)geometry
							 keyedTextures:(nullable NSDictionary<NSString *, id<MTLTexture>> *)keyedTextures
									device:(id<MTLDevice>)device
									 error:(NSError **)error
{
	FxGripShaderTextureTable *table = NARC_AUTORELEASE([[self alloc] initWithGeometry:geometry keyedTextures:keyedTextures device:device]);
	return [table loadSourceTexturesWithError:error] ? table : nil;
}

- (instancetype)initWithGeometry:(FxGripShaderGeometry)geometry
				   keyedTextures:(nullable NSDictionary<NSString *, id<MTLTexture>> *)keyedTextures
						  device:(id<MTLDevice>)device
{
	self = [super init];
	if (self != nil) {
		_metadata = NARC_RETAIN(geometry.metadata);
		_values = NARC_RETAIN(geometry.values);
		_sourceImages = [geometry.sourceImages copy];
		_keyedTextures = [keyedTextures copy];
		_device = NARC_RETAIN(device);
		_boundTextures = [NSMutableDictionary new];
		_boundTiles = [NSMutableDictionary new];
		_unconvertedIndexes = [NSMutableSet new];
		_converted = NARC_RETAIN([NSMapTable strongToStrongObjectsMapTable]);
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_metadata);
	NARC_RELEASE(_values);
	NARC_RELEASE(_sourceImages);
	NARC_RELEASE(_sourceTextures);
	NARC_RELEASE(_keyedTextures);
	NARC_RELEASE(_device);
	NARC_RELEASE(_emptyTexture);
	NARC_RELEASE(_boundTextures);
	NARC_RELEASE(_boundTiles);
	NARC_RELEASE(_unconvertedIndexes);
	NARC_RELEASE(_converted);
	SUPER_DEALLOC();
}

- (nullable id<MTLTexture>)emptyTexture
{
	if (_emptyTexture == nil) {
		_emptyTexture = NARC_RETAIN(FxGripShaderEmptyTexture(_device));
	}
	return _emptyTexture;
}

- (BOOL)loadSourceTexturesWithError:(NSError **)error
{
	NSMutableArray<id<MTLTexture>> *textures = [NSMutableArray arrayWithCapacity:_sourceImages.count];
	for (FxImageTile *sourceImage in _sourceImages) {
		id<MTLTexture> texture = sourceImage.ioSurface == nil ? [self emptyTexture] : [sourceImage metalTextureForDevice:_device];
		if (texture == nil) {
			return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, [NSString stringWithFormat:
				@"Source image %lu has no Metal texture.", (unsigned long)textures.count], nil);
		}
		[textures addObject:texture];
	}
	_sourceTextures = [textures copy];
	return YES;
}

- (NSDictionary<NSNumber *, id<MTLTexture>> *)textures
{
	return _boundTextures;
}

- (NSDictionary<NSNumber *, FxImageTile *> *)tiles
{
	return _boundTiles;
}

- (NSUInteger)textureCount
{
	NSUInteger count = 0;
	for (NSNumber *index in _boundTextures) {
		count = MAX(count, index.unsignedIntegerValue + 1);
	}
	return count;
}

- (nullable id<MTLTexture>)sourceTextureAtPosition:(NSUInteger)position
{
	id<MTLTexture> texture = position < _sourceTextures.count ? _sourceTextures[position] : nil;
	return texture == _emptyTexture ? nil : texture;
}

#pragma mark Binding

/*! Binds a texture with the tile behind it, or transparent black with no tile. */
- (void)bindTexture:(nullable id<MTLTexture>)texture tile:(nullable FxImageTile *)tile toIndex:(NSUInteger)index
{
	_boundTextures[@(index)] = texture ?: [self emptyTexture];
	_boundTiles[@(index)] = texture != nil ? tile : nil;
	[_unconvertedIndexes removeObject:@(index)];
}

- (void)bindSourceAtPosition:(NSUInteger)position toIndex:(NSUInteger)index
{
	id<MTLTexture> texture = [self sourceTextureAtPosition:position];
	[self bindTexture:texture tile:texture != nil ? _sourceImages[position] : nil toIndex:index];
}

- (void)bindKey:(NSString *)key toIndex:(NSUInteger)index count:(NSUInteger)count
{
	if ([_metadata.textureKeys containsObject:key]) {
		id<MTLTexture> made = [_values textureForKey:key];
		[self bindTexture:made tile:nil toIndex:index];
		[_unconvertedIndexes addObject:@(index)];
		return;
	}
	NSArray *tiles = FxGripShaderTilesForKey(_metadata, _values, key, _sourceImages);
	if (tiles == nil) {
		[self bindTexture:_keyedTextures[key] tile:nil toIndex:index];
		return;
	}
	for (NSUInteger element = 0; element < count; element++) {
		id tile = element < tiles.count ? tiles[element] : NSNull.null;
		NSUInteger position = [_sourceImages indexOfObjectIdenticalTo:tile];
		if (position == NSNotFound) {
			// A caller of the pipeline can supply the image of a key without a tile.
			[self bindTexture:count == 1 ? _keyedTextures[key] : nil tile:nil toIndex:index + element];
			continue;
		}
		[self bindSourceAtPosition:position toIndex:index + element];
	}
}

- (void)setTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index
{
	[self bindTexture:texture tile:nil toIndex:index];
	[_unconvertedIndexes addObject:@(index)];
}

#pragma mark Conversion

- (nullable id<MTLTexture>)convertedTexture:(id<MTLTexture>)texture
									 matrix:(simd_float3x3)matrix
									  gamma:(BOOL)gamma
							  commandBuffer:(id<MTLCommandBuffer>)commandBuffer
									  error:(NSError **)error
{
	id<MTLTexture> conversion = [_converted objectForKey:texture];
	if (conversion != nil) {
		return conversion;
	}
	conversion = FxGripShaderIntermediateTexture(texture, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, commandBuffer.device);
	if (conversion == nil) {
		FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The primaries conversion texture fails to allocate.", nil);
		return nil;
	}
	if (![FxGripShaderConverter.sharedConverter encodeConversionFrom:texture to:conversion matrix:matrix gamma:gamma commandBuffer:commandBuffer error:error]) {
		return nil;
	}
	[_converted setObject:conversion forKey:texture];
	return conversion;
}

- (BOOL)convertTexturesWithMatrix:(simd_float3x3)matrix
							gamma:(BOOL)gamma
					commandBuffer:(id<MTLCommandBuffer>)commandBuffer
							error:(NSError **)error
{
	for (NSNumber *index in _boundTextures.allKeys) {
		id<MTLTexture> texture = _boundTextures[index];
		if (texture == _emptyTexture || [_unconvertedIndexes containsObject:index]) {
			continue;
		}
		id<MTLTexture> conversion = [self convertedTexture:texture matrix:matrix gamma:gamma commandBuffer:commandBuffer error:error];
		if (conversion == nil) {
			return NO;
		}
		_boundTextures[index] = conversion;
	}
	return YES;
}

@end
