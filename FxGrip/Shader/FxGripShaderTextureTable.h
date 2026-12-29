/*!
	@file       FxGripShaderTextureTable.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderTextureTable
	@abstract   The textures one render binds, by texture index, with the source tile behind each.
	@discussion Introduced in FxGrip 0.1.0. The fragment and kernel pipelines fill the table with the same
	            rules. This header is private to the framework.
*/

#ifndef FxGripShaderTextureTable_h
#define FxGripShaderTextureTable_h

#import "FxGripShaderPipelineInternal.h"

NS_ASSUME_NONNULL_BEGIN

/*!
	@class		FxGripShaderTextureTable
	@abstract	The textures one render binds, by texture index, with the source tile behind each.
	@discussion	Introduced in FxGrip 0.1.0. The host delivers a scheduled input with no surface when the
				input is empty: an unset image well, or a time outside the clip. An empty source, and a
				key with no image, bind transparent black and have no tile.
*/
@interface FxGripShaderTextureTable : NSObject

/*! A table over the source images of the geometry; nil with an error when a source has no texture. keyedTextures holds
	the gradients by key. */
+ (nullable instancetype)tableWithGeometry:(FxGripShaderGeometry)geometry
							 keyedTextures:(nullable NSDictionary<NSString *, id<MTLTexture>> *)keyedTextures
									device:(id<MTLDevice>)device
									 error:(NSError *_Nullable *_Nullable)error;

- (instancetype)init NS_UNAVAILABLE;

/*! The bound textures by index. */
@property (readonly) NSDictionary<NSNumber *, id<MTLTexture>> *textures;

/*! The tile behind each bound texture that has one, by index. */
@property (readonly) NSDictionary<NSNumber *, FxImageTile *> *tiles;

/*! One more than the highest bound index. */
@property (readonly) NSUInteger textureCount;

/*! The texture of a source image; nil when the image is empty or there is none at the position. */
- (nullable id<MTLTexture>)sourceTextureAtPosition:(NSUInteger)position;

/*! Binds the source image at a position, or transparent black when there is none. */
- (void)bindSourceAtPosition:(NSUInteger)position toIndex:(NSUInteger)index;

/*! Binds what a key names to count indexes from index on: the image of a parameter, frames, a gradient, or a texture
	of the values. */
- (void)bindKey:(NSString *)key toIndex:(NSUInteger)index count:(NSUInteger)count;

/*! Binds a texture that takes no part in the primaries conversion. */
- (void)setTexture:(id<MTLTexture>)texture atIndex:(NSUInteger)index;

/*! The texture converted through the matrix, once per render. */
- (nullable id<MTLTexture>)convertedTexture:(id<MTLTexture>)texture
									 matrix:(simd_float3x3)matrix
									  gamma:(BOOL)gamma
							  commandBuffer:(id<MTLCommandBuffer>)commandBuffer
									  error:(NSError *_Nullable *_Nullable)error;

/*! Replaces every bound image and gradient by its conversion. A texture the effect made stays as it is. */
- (BOOL)convertTexturesWithMatrix:(simd_float3x3)matrix
							gamma:(BOOL)gamma
					commandBuffer:(id<MTLCommandBuffer>)commandBuffer
							error:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderTextureTable_h */
