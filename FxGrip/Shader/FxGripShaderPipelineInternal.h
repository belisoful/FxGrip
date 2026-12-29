/*!
	@file       FxGripShaderPipelineInternal.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-14
	@header     FxGripShaderPipelineInternal
	@abstract   The tile struct, value conversion, build cache, and primaries converter the shader and kernel pipelines share.
	@discussion Introduced in FxGrip 0.1.0. FxGripShaderPipeline renders a Metal fragment function and
	            FxGripKernelPipeline dispatches a Slang compute kernel. Both bind the same tile
	            struct, pack values with the same conversion rules, key their caches by the same
	            constant signature, and convert primaries with the same render passes. This header
	            is private to the framework.
*/

#ifndef FxGripShaderPipelineInternal_h
#define FxGripShaderPipelineInternal_h

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <FxPlug/FxPlugSDK.h>
#import "FxGripShaderPipeline.h"
#import "FxGripShaderGeometry.h"

NS_ASSUME_NONNULL_BEGIN

/*! The largest uniform struct bound with setBytes; a larger one goes in a buffer. */
#define kFxGripShaderInlineUniformLimit		(4096)

/*! The affine map from a destination pixel to a normalized texture coordinate; matches FxGripShaderTextureMap in the prelude and GripTileMap in GripKernel.slang. */
typedef struct {
	simd_float4 u;
	simd_float4 v;
} FxGripShaderTextureMap;

/*! The flag in FxGripShaderTile.reserved that says row 0 of the destination texture is its bottom row; matches kGripTileRowsAscend in GripKernel.slang. */
#define kFxGripShaderTileRowsAscend			(1u)

/*! The tile description bound to every render; matches FxGripShaderTile in the prelude and GripTile in
	GripKernel.slang. A kernel built before GripTile gained imageBounds receives the members before it.
	reserved holds flags. */
typedef struct {
	simd_float4 destinationBounds;
	simd_float2 pixelScale;
	uint32_t textureCount;
	uint32_t reserved;
	FxGripShaderTextureMap textures[kFxGripShaderTextureMapLimit];
	simd_float4 imageBounds;
} FxGripShaderTile;

/*! An error in the FxGrip domain with the reason as its description and failure reason. */
NSError *FxGripShaderPipelineError(NSInteger code, NSString *reason, NSError *_Nullable underlying);

/*! Fills error with FxGripShaderPipelineError and returns NO. */
BOOL FxGripShaderFail(NSError *_Nullable *_Nullable error, NSInteger code, NSString *reason, NSError *_Nullable underlying);

/*! Resolves a Metal scalar or vector type to its scalar type and component count; NO for any other type. */
BOOL FxGripShaderScalarType(MTLDataType type, MTLDataType *scalar, NSUInteger *count);

/*! Writes up to count components of a Metal scalar or vector type; components with no value stay as they are. */
void FxGripShaderWriteComponents(MTLDataType scalar, NSUInteger count, NSArray<NSNumber *> *_Nullable components, uint8_t *destination);

/*! The FxPlug primaries a declared rec709 or rec2020 maps to; NO for host primaries. */
BOOL FxGripShaderFxColorPrimaries(FxGripShaderPrimaries primaries, FxColorPrimaries *colorPrimaries);

/*! True when the pixel y of the tile increases downward, as in the image of an image well. */
BOOL FxGripShaderIsLeftHanded(FxImageTile *tile);

/*! True when row 0 of the tile's texture holds the lowest y of its pixel space. */
BOOL FxGripShaderRowsAscend(FxImageTile *tile);

/*! The destination pixels per image-space unit along x and y. */
simd_float2 FxGripShaderPixelScale(FxMatrix44 *_Nullable pixelTransform);

/*!
	The tile for a destination image. boundTiles maps each texture index with a source tile to that
	tile; every other index below kFxGripShaderTextureMapLimit maps the destination onto 0 through 1.
	The row order of each texture comes from its tile's imageOrigin. The map of an image the metadata
	places leads from the destination to where the output shows that image.
*/
FxGripShaderTile FxGripShaderMakeTile(FxGripShaderGeometry geometry,
									  NSDictionary<NSNumber *, FxImageTile *> *boundTiles,
									  NSUInteger textureCount,
									  simd_float2 pixelScale);

/*! The tile for a destination whose texture 0 covers a region of another tile's image, in the pixels of that tile. */
FxGripShaderTile FxGripShaderMakeRegionTile(FxImageTile *destinationImage, FxImageTile *regionTile, FxRect region);

/*! The bounds of an image-space rectangle in the shader's destination pixels, with y up. */
CGRect FxGripShaderPixelRectForImageRect(CGRect rect, FxImageTile *destinationImage);

/*! The number of components a key binds to a uniform member, or to each element of an array: 4 for a histogram, and
	FxGripShaderComponentCountForType otherwise. */
NSUInteger FxGripShaderBoundComponentCount(FxGripShaderMetadata *metadata, NSString *key);

/*! Writes the value of a key into a uniform member: arrayLength elements, stride bytes apart, or one value for an arrayLength of 0. */
void FxGripShaderWriteValue(FxGripShaderValues *values, NSString *key, MTLDataType scalar, NSUInteger count, NSUInteger arrayLength, NSUInteger stride, uint8_t *destination);

/*! The buffer of a key: its data, padded with zeros to at least minimumLength bytes. */
id<MTLBuffer> _Nullable FxGripShaderDataBuffer(FxGripShaderValues *values, NSString *key, NSUInteger minimumLength, id<MTLDevice> device);

/*! Names a bound record in an error: `parameter 3`, `frame "previous"`, or `value "color"`. */
NSString *FxGripShaderBindingLabel(NSDictionary *record);

/*! Says how many elements a binding has: `one value` for 0, or `an array of 9`. */
NSString *FxGripShaderElementLabel(NSUInteger elements);

/*! YES when the metadata names a texture: a frame, a parameter or value, or a texture the effect makes. */
BOOL FxGripShaderBindsTexture(FxGripShaderMetadata *metadata, NSString *name);

/*! Why a texture argument of the name and number of elements cannot bind; nil when it can, or when the metadata does not name it. */
NSString *_Nullable FxGripShaderTextureBindingProblem(FxGripShaderMetadata *metadata, NSString *name, NSUInteger arrayLength);

/*! The keys of the metadata's constant parameters and values, sorted. */
NSArray<NSString *> *FxGripShaderConstantKeys(FxGripShaderMetadata *metadata);

/*! The keys of the metadata's parameters and values that set pixelUnits. */
NSSet<NSString *> *FxGripShaderPixelUnitKeys(FxGripShaderMetadata *metadata);

/*! The canonical text of the constant keys' values, which keys a pipeline cache. */
NSString *FxGripShaderConstantSignature(NSArray<NSString *> *constantKeys, FxGripShaderValues *values);

/*!
	A copy of the geometry's values with each pixel-unit length multiplied by pixelScale and each pixel-unit
	point moved to the destination pixel it names; the values themselves when no key sets pixelUnits.
*/
FxGripShaderValues *FxGripShaderValuesInPixels(FxGripShaderGeometry geometry, NSSet<NSString *> *pixelUnitKeys, float pixelScale);

/*! A transparent black 1×1 texture, for a texture argument whose parameter supplies no image. */
id<MTLTexture> _Nullable FxGripShaderEmptyTexture(id<MTLDevice> device);

/*! A private texture of the same format and size, with the usage. */
id<MTLTexture> _Nullable FxGripShaderIntermediateTexture(id<MTLTexture> texture, MTLTextureUsage usage, id<MTLDevice> device);

/*! A render encoder that clears target to transparent black and draws into its full extent. */
id<MTLRenderCommandEncoder> FxGripShaderRenderEncoder(id<MTLTexture> target, id<MTLCommandBuffer> commandBuffer);

/*! The entry unless it is an error, which goes to error. */
id _Nullable FxGripShaderEntryOrError(id entry, NSError *_Nullable *_Nullable error);

/*!
	@class		FxGripShaderBuildCache
	@abstract	A cache whose entries build outside its lock, with one build per key.
	@discussion	Introduced in FxGrip 0.1.0. A caller that asks for a key under construction waits
				for that build and shares its result. A caller that asks for any other key proceeds.
				An entry may be an NSError, so a failed build is cached with the key it belongs to. A
				cache with a limit keeps that many entries and evicts the least recently built.
*/
@interface FxGripShaderBuildCache : NSObject

/*! A cache that keeps limit entries; 0 keeps every entry. */
- (instancetype)initWithLimit:(NSUInteger)limit NS_DESIGNATED_INITIALIZER;

/*! The cached entry for a key, building it on a miss. */
- (id)entryForKey:(NSString *)key build:(id (^)(void))build;

@end

/*!
	@class		FxGripShaderConverter
	@abstract	The primaries conversion passes, built from the prelude alone.
	@discussion	Introduced in FxGrip 0.1.0. One converter serves the process. It compiles the prelude
				once per device and keeps one conversion pipeline per device and pixel format.
*/
@interface FxGripShaderConverter : NSObject

/*! The process-wide converter. */
+ (instancetype)sharedConverter;

/*!
	Encodes a pass that converts source into destination through matrix. A gamma image is
	unpremultiplied, decoded with the sRGB transfer, converted, encoded, and premultiplied again.
	A failure to build the pass returns NO with kFxGripError_ShaderCompileFailed.
*/
- (BOOL)encodeConversionFrom:(id<MTLTexture>)source
						  to:(id<MTLTexture>)destination
					  matrix:(simd_float3x3)matrix
					   gamma:(BOOL)gamma
			   commandBuffer:(id<MTLCommandBuffer>)commandBuffer
					   error:(NSError *_Nullable *_Nullable)error;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderPipelineInternal_h */
