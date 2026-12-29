// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ClipInfo.hpp
	@brief The clip of a sequence that an effect is on, and the sequence's time.

	Introduced in AEGrip 0.1.0. Premiere Pro gives it to an effect whose descriptor states `readsClip`
	(`Capability::ClipInfo`). After Effects has no clips. Premiere Pro's GPU filter has no function for these
	values, so such an effect renders there in software.
*/
#pragma once

#include <aegrip/ae/effect/HostTime.hpp>
#include <aegrip/core/Types.hpp>

#include <cstdint>
#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! The clip, at the time of the command. The host counts frames. */
struct ClipInfo {
	std::string name;               /*!< The clip's name in the timeline. */
	std::string fileName;           /*!< The media file's name. Empty for a clip without a file. */
	double speed{1};                /*!< 2 at double speed. */
	std::int64_t start{0};          /*!< The clip's first frame. */
	std::int64_t duration{0};       /*!< The clip's length. */
	std::int64_t trackStart{0};     /*!< The frame of the sequence at which the clip starts. */
	std::int64_t mediaFrame{0};     /*!< The media's frame, counted as its timecode counts. */
	Rational mediaFrameRate{0, 1};  /*!< The media's frames per second. 0 where the host does not tell. */
	bool dropFrame{false};          /*!< The media's timecode drops frame numbers. */
	HostTime sequenceTime;          /*!< The time in the sequence. */
};

AEGRIP_NAMESPACE_END
