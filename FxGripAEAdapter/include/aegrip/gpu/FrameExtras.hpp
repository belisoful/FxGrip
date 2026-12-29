// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FrameExtras.hpp
	@brief What a render does with its finished frame: a picture or a text over it, and a copy for a window.

	Introduced in AEGrip 0.1.0. A frame here is a `KernelImage` of premultiplied color, on the CPU or on the
	GPU. That is the form both adapters give a render. A GPU frame starts at its top
	row, as Adobe's do. Call the functions after the commands that draw the
	frame. Positions are pixels of the frame at the render's own scale, y up.
*/
#pragma once

#include <aegrip/core/Image.hpp>
#include <aegrip/core/LiveImage.hpp>
#include <aegrip/core/TextImage.hpp>
#include <aegrip/gpu/KernelEngine.hpp>

#include <cstddef>
#include <functional>
#include <memory>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The part of a frame to write, and the threads for it. */
struct FramePass {
	RectI window;
	ThreadingService* threading{nullptr};
	std::function<bool()> abort;
};

/*! Composites a picture over a frame with source-over. The picture holds premultiplied color, its bounds
    place it, and `opacity` from 0 to 1 scales it. A picture outside the window draws nothing. */
Error compositeOver(const KernelImage& frame, const FramePass& pass, const ImageView& picture, float opacity = 1.0f);

/*! Draws a text with the lower left corner of its image at (x, y). An error where the system draws no text,
    and for an empty text. */
Error drawText(const KernelImage& frame, const FramePass& pass, std::string_view utf8, const TextStyle& style, int x, int y);

/*! Copies the frames of one kind of device into a feed. */
class GpuLivePublisher {
public:
	virtual ~GpuLivePublisher() = default;
	/*! Starts a copy of a frame that starts at its top row, without waiting for it. The destructor waits for the copies under way. */
	virtual bool publish(std::size_t slot, const GpuImage& image) = 0;
};
/*! Registers what copies a device's frames. A library that drives a GPU calls it at its start, before any
    render. */
void registerGpuLivePublisher(GpuApi api, std::unique_ptr<GpuLivePublisher> (*make)(const std::shared_ptr<LiveImageFeed>& feed));

/*! Copies frames into a live image feed, from any thread. Keep it beside the feed, for as long as the
    applied effect lives. The destructor waits for the copies under way. */
class LiveImagePublisher {
public:
	/*! Null makes a feed without slots. */
	explicit LiveImagePublisher(std::shared_ptr<LiveImageFeed> feed);
	~LiveImagePublisher();
	LiveImagePublisher(const LiveImagePublisher&) = delete;
	LiveImagePublisher& operator=(const LiveImagePublisher&) = delete;

	const std::shared_ptr<LiveImageFeed>& feed() const noexcept { return feed_; }
	/*! Returns whether a copy was stored or started: not while no window shows the feed, for a slot it lacks,
	    or for an unconnected image. */
	bool publish(std::size_t slot, const KernelImage& image);

private:
	struct Impl;
	std::shared_ptr<LiveImageFeed> feed_;
	std::unique_ptr<Impl> impl_;
};

AEGRIP_NAMESPACE_END
