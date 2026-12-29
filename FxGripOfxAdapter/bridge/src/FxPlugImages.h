// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxPlugImages.h
	@brief FxPlug's tiles as OfxGrip's images.
*/
#pragma once

#import "FxPlugHost.h"

#include <ofxgrip/ofx/effect/FrameImages.hpp>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! A tile's pixels: premultiplied float RGBA, the bottom row first, in memory both processors share. */
struct TileImage {
	FxGripTilePixels *pixels;
	RectI bounds;
	RectI extent;  /*!< The whole image, of which the tile can be a part. */
};

/*! Reads a tile. Returns nil pixels and an error where the tile has none. */
TileImage readTile(FxImageTile *tile, const FrameGeometry& geometry, NSError **error);
/*! Cleared pixels for a destination tile. */
TileImage makeTile(FxImageTile *tile, const FrameGeometry& geometry, NSError **error);

/*! The image an effect sees. A clip that takes no RGBA gets a copy in the components it takes. A null
    queue makes a CPU image. */
FrameImage frameImage(const TileImage& tile, const std::vector<Components>& components, const FrameGeometry& geometry, id<MTLCommandQueue> queue);

/*! A CPU image in full resolution. A smaller tile's pixels are repeated, so that places in the image are
    places in the project. */
FrameImage fullSizeImage(const TileImage& tile, const FrameGeometry& geometry);

/*! Copies the pixels both images hold, and leaves the others. */
void copyPixels(const TileImage& from, const TileImage& to);

}  // namespace bridge
OFXGRIP_NAMESPACE_END
