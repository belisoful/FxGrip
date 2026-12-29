// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Tiles.hpp
	@brief The pixels of an FxPlug tile as the layer AEGrip works on.

	AEGrip counts the pixels of a layer from its top left corner, with y down, and the color of a pixel is
	straight. An FxPlug tile lies in a pixel space of the host's, with y up, and its color is multiplied by
	the alpha. A render makes one step in the scale of the destination, so a source of another scale is
	resampled to it.

	Zero alpha: a tile that holds light without cover, such as a glow, keeps that light as the straight color
	of the pixel. An effect that raises the alpha then shows it. On the way out the color of a pixel without
	cover becomes black, because a multiplied color cannot hold it.
*/
#pragma once

#include "HostFramework.hpp"

#include <aegrip/ae/effect/RenderFrame.hpp>
#include <aegrip/core/Services.hpp>

#include <cstdint>
#include <optional>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! Where a tile's pixels lie in the space of the image, whose unit is a full-size pixel and whose y goes up. */
struct Placement {
	double scaleX{1};
	/*! Negative for an image whose pixels the host counts downward. Both hosts send the picture of an image
	    well this way. */
	double scaleY{1};
	double moveX{0};
	double moveY{0};
	/*! Nothing for an image that is turned, skewed or mirrored. The host does not send one to a plug-in that
	    supports scale and translation only. */
	static std::optional<Placement> of(FxImageTile* _Nonnull tile);
	/*! The placement of the rows of `FxGripTilePixels`, which counts every tile's rows upward. */
	Placement ofRows(FxImageTile* _Nonnull tile) const noexcept;
};

/*! The pixels of a layer in this render. */
struct LayerGrid {
	/*! The layer's top left corner in the space of the image. */
	double left{0};
	double top{0};
	/*! The pixels of the render for each unit of the image. */
	double scaleX{1};
	double scaleY{1};
	int width{0};
	int height{0};

	PixelRect rect() const noexcept { return {0, 0, width, height}; }
};

/*! The layer the effect is on. Its pixels are the destination's own. */
LayerGrid gridOfInput(FxImageTile* _Nonnull input, const Placement& inputPlace, const Placement& destination) noexcept;
/*! The layer of an image well, which has a corner of its own. */
LayerGrid gridOfWell(FxImageTile* _Nonnull well, const Placement& wellPlace, const Placement& destination) noexcept;

/*! An area of a layer as pixels of a tile, and the reverse. The reverse is for the destination, whose pixels
    the grid shares. */
FxRect toTileRect(const PixelRect& area, const LayerGrid& grid, const Placement& place) noexcept;
PixelRect fromTileRect(FxRect rect, const LayerGrid& grid, const Placement& place) noexcept;

/*! A frame in memory that the processor and the graphics card share, with the top row first. */
struct SharedFrame {
	id<MTLBuffer> _Nullable buffer{nil};
	PixelRect bounds;
	std::ptrdiff_t rowBytes{0};

	static Result<SharedFrame> make(id<MTLDevice> _Nullable device, const PixelRect& bounds);
	HostPixels pixels(id<MTLCommandQueue> _Nullable queue) const noexcept;
};

/*! The straight pixels of an area of a layer. A pixel the tile does not hold is transparent. */
Result<SharedFrame> readTile(FxImageTile* _Nonnull tile, const LayerGrid& grid, const Placement& place, const PixelRect& area, id<MTLDevice> _Nullable device);
/*! Fills the destination tile. A pixel outside the frame becomes transparent. */
Error writeTile(FxImageTile* _Nonnull tile, const LayerGrid& grid, const Placement& place, const SharedFrame* _Nullable frame);

/*! Threads of the system for a render. */
class SystemThreads final : public ThreadingService {
public:
	unsigned cpuCount() override;
	Error parallelFor(unsigned count, const std::function<void(unsigned index, unsigned count)>& work) override;
	bool isSpawnedThread() override;
};

}  // namespace fxplug

AEGRIP_NAMESPACE_END
