/*!
	@file       FxGripTilePixels.metal
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTilePixels
	@abstract   Copies between a tile's texture and a buffer of 32-bit float RGBA pixels.
	@discussion Introduced in FxGrip 0.1.0. Row 0 of the buffer is the bottom row.
*/
#include <metal_stdlib>
using namespace metal;

/*! Matches FxGripTilePixelsCopy in FxGripTilePixels.m. */
struct FxGripTilePixelsCopy {
	int2 textureOrigin;   // the texture's lower left pixel, in the buffer's pixels
	uint2 bufferSize;
	uint topFirst;        // the texture's first row is the top one
};

static uint2 fxg_texturePosition(uint2 position, uint height, uint topFirst)
{
	return uint2(position.x, topFirst != 0 ? height - 1 - position.y : position.y);
}

kernel void fxg_tilePixelsRead(texture2d<float, access::read> tile [[texture(0)]],
							   device float4 *pixels [[buffer(0)]],
							   constant FxGripTilePixelsCopy &copy [[buffer(1)]],
							   uint2 position [[thread_position_in_grid]])
{
	const uint2 size = uint2(tile.get_width(), tile.get_height());
	const int2 at = int2(position) + copy.textureOrigin;
	if (all(position < size) && all(at >= 0) && all(uint2(at) < copy.bufferSize)) {
		pixels[uint(at.y) * copy.bufferSize.x + uint(at.x)] = tile.read(fxg_texturePosition(position, size.y, copy.topFirst));
	}
}

kernel void fxg_tilePixelsWrite(texture2d<float, access::write> tile [[texture(0)]],
								const device float4 *pixels [[buffer(0)]],
								constant FxGripTilePixelsCopy &copy [[buffer(1)]],
								uint2 position [[thread_position_in_grid]])
{
	const uint2 size = uint2(tile.get_width(), tile.get_height());
	const int2 at = int2(position) + copy.textureOrigin;
	if (all(position < size) && all(at >= 0) && all(uint2(at) < copy.bufferSize)) {
		tile.write(pixels[uint(at.y) * copy.bufferSize.x + uint(at.x)], fxg_texturePosition(position, size.y, copy.topFirst));
	}
}
