// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InputImage.hpp
	@brief The image a clip supplies to a render.
	@discussion The FxPlug form of OfxGrip's header. `FrameImages` fills it from a tile.
*/
#pragma once

#include <ofxgrip/core/Image.hpp>
#include <ofxgrip/ofx/api/Actions.hpp>

#include <string>

OFXGRIP_NAMESPACE_BEGIN

/*! An input clip's image for one render. `connected` is false when FxPlug supplied no tile. */
struct InputImage {
	std::string clip;
	/*! The frame the image holds: the render time, or the frame at or before
	    `RenderInfo::sourceTime` for a retimer's `Source`. */
	Time time{0};
	bool connected{false};
	ImageView view;
	GpuImage gpu;
	bool isGpu() const noexcept { return gpu.api != GpuApi::None; }
};

OFXGRIP_NAMESPACE_END
