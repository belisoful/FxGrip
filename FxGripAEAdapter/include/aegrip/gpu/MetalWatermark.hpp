// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  MetalWatermark.hpp
	@brief Composites a watermark over a Metal output frame.

	Introduced in AEGrip 0.1.0. The coverage mask is computed on the CPU for the window and
	uploaded once; a small blend kernel applies it to the colour components in place, at the
	frame's depth. The command buffer commits without waiting, as `ofxGPURender.h` asks.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Image.hpp>
#include <aegrip/core/Types.hpp>
#include <aegrip/core/Watermark.hpp>

AEGRIP_NAMESPACE_BEGIN

namespace metal {

/*! Blends `mark` over `window` of a Metal `MTLBuffer` frame. `frameSize` and `frameOrigin`
    place the mark on the whole frame the window belongs to. `rowsAscend` states whether the first row
    in memory is the bottom one. An RGBA frame may have the BGRA order. */
Error metalWatermark(const GpuImage& image, const RectI& window, Point2D frameSize, Point2D frameOrigin, const Watermark& mark, bool rowsAscend = true);

}  // namespace metal

AEGRIP_NAMESPACE_END
