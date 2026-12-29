// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FrameImages.hpp
	@brief The images of one render, as FxPlug delivered them.
	@discussion The FxPlug form of OfxGrip's header. FxPlug delivers every image before the render,
	so nothing is fetched here. `bridge/src/FxPlugImages.mm` fills the lists from tiles.
*/
#pragma once

#include <ofxgrip/core/Error.hpp>
#include <ofxgrip/ofx/effect/Answers.hpp>
#include <ofxgrip/ofx/effect/RenderFrame.hpp>

#include <memory>
#include <string>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

/*! An image and what keeps its pixels. */
struct FrameImage {
	std::string clip;
	Time time{0};
	ImageView view;
	GpuImage gpu;
	std::shared_ptr<void> owner;
};

class FrameImages {
public:
	FrameImage output;
	std::vector<FrameImage> inputs;
	/*! Set in a trial render: every time of a clip gets the clip's one image, and is kept here. */
	ClipFrames* read{nullptr};

	/*! Gives a frame the output, each clip's image, and the images at other times. `sourceTime` is the
	    frame a retimer shows. */
	void fill(RenderFrame& frame, const std::vector<std::string>& clips, LogService& log) const;
	const FrameImage* find(std::string_view clip, Time time) const noexcept;
};

OFXGRIP_NAMESPACE_END
