/*!
	@file       FxGripTilePixels.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTilePixels
	@abstract   The pixels of an image tile in memory that the CPU and the GPU both address.
	@discussion Introduced in FxGrip 0.1.0. An effect whose picture is computed on the CPU reads its
	            source tiles and writes its destination tile through this class.
*/

#ifndef FxGripTilePixels_h
#define FxGripTilePixels_h

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <FxPlug/FxPlugSDK.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class		FxGripTilePixels
	@abstract	A tile's pixels as 32-bit float RGBA, premultiplied, in a shared Metal buffer.
	@discussion	Introduced in FxGrip 0.1.0. The layout is the same for every tile:

	- The first row is the bottom row of the picture, whichever row the tile stores first.
	- The channels are red, green, blue, and alpha, whatever the tile's pixel format is.
	- Values keep the tile's color space and are not clamped. A tile of an integer format clamps
	  them when it is written.

	The rows of a tile whose firstRowIsTop is YES, such as an image well or a frame of an analysis,
	are mirrored within its tilePixelBounds, and the tile's pixelTransform describes the unmirrored ones. Row y of this
	object is the tile's pixel row bottom + top - 1 - y, and an edge at y is the edge
	bottom + top - y. Convert with that before the tile's transform is applied.

	The methods wait for the GPU, so the bytes are valid when a method returns. An instance holds
	a copy: a change reaches a tile when writeToTile:error: runs. Different instances work on
	different threads at once.

	@code
	FxGripTilePixels *source = [FxGripTilePixels pixelsOfTile:sourceImages[0] error:error];
	FxGripTilePixels *output = [FxGripTilePixels pixelsForTile:destinationImage error:error];
	[output forEachRow:^(simd_float4 *row, NSInteger left, NSInteger y, NSUInteger width) {
	    for (NSUInteger i = 0; i < width; i++) {
	        row[i] = [source pixelAtX:left + (NSInteger)i y:y] * gain;
	    }
	}];
	return [output writeToTile:destinationImage error:error];
	@endcode
*/
@interface FxGripTilePixels : NSObject

/*! A copy of the tile's pixels. Nil when the tile has no surface or the GPU copy fails. */
+ (nullable instancetype)pixelsOfTile:(FxImageTile *)tile error:(NSError * _Nullable * _Nullable)error;

/*! Transparent black pixels over the tile's bounds, on the tile's GPU. */
+ (nullable instancetype)pixelsForTile:(FxImageTile *)tile error:(NSError * _Nullable * _Nullable)error;

- (instancetype)init NS_UNAVAILABLE;

/*! The pixels the memory holds: the tile's tilePixelBounds. */
@property (readonly) FxRect bounds;
@property (readonly) NSUInteger width;
@property (readonly) NSUInteger height;
/*! The bytes from one row to the next. */
@property (readonly) NSUInteger rowBytes;
/*! The bottom row's first pixel. */
@property (readonly) simd_float4 *pixels;
/*! The memory, for a compute pass that reads or writes it. */
@property (readonly) id<MTLBuffer> buffer;

/*! The pixel at a position in the tile's pixel space. Transparent black outside the bounds. */
- (simd_float4)pixelAtX:(NSInteger)x y:(NSInteger)y;

/*! Runs a block once for each row, on several threads at once. `left` and `y` are the position of
	the row's first pixel. Returns when every row is done. */
- (void)forEachRow:(void (NS_NOESCAPE ^)(simd_float4 *row, NSInteger left, NSInteger y, NSUInteger width))block;

/*! Copies the pixels into a tile, matching positions. Pixels of the tile outside the bounds stay.
	Returns NO when the tile has no surface or the GPU copy fails. */
- (BOOL)writeToTile:(FxImageTile *)tile error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripTilePixels_h */
