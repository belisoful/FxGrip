// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  MetalLiveImage.hpp
	@brief Publishes Metal frames to a live image feed.

	Introduced in AEGrip 0.1.0. macOS only. A compute kernel scales the frame into a small shared
	buffer on the host's queue, with the pixels `LiveImageFeed::publish` picks on the CPU. The command
	buffer commits without waiting, as `ofxGPURender.h` asks. One thread of the publisher waits for
	the copies and hands them to the feed.
*/
#pragma once

#include <aegrip/core/Image.hpp>
#include <aegrip/core/LiveImage.hpp>

#include <cstddef>
#include <memory>

AEGRIP_NAMESPACE_BEGIN

namespace metal {

/*! The publisher. Hold it beside the feed, in the effect's instance. `publish` may run on any
    thread. The destructor waits for the copies under way, so none outlives the plug-in's binary.
    Introduced in AEGrip 0.1.0. */
class MetalLivePublisher {
public:
	explicit MetalLivePublisher(std::shared_ptr<LiveImageFeed> feed);
	~MetalLivePublisher();
	MetalLivePublisher(const MetalLivePublisher&) = delete;
	MetalLivePublisher& operator=(const MetalLivePublisher&) = delete;

	/*! Starts a copy of a frame into a slot. Call it after the commands that draw the frame are
	    committed. Returns whether a copy started: not while the feed is unwatched, while the slot's
	    last copy is under way, for a slot the feed lacks, or for an unusable frame. `rowsAscend` is
	    clear for a frame that starts at its top row. */
	bool publish(std::size_t slot, const GpuImage& image, bool rowsAscend = true);
	/*! Waits until every copy started so far is in the feed. For a test. */
	void waitIdle();

private:
	struct Impl;
	std::unique_ptr<Impl> impl_;
};

/*! Lets `LiveImagePublisher` copy Metal frames. Introduced in AEGrip 0.1.0. */
void registerMetalLivePublisher();

}  // namespace metal

AEGRIP_NAMESPACE_END
