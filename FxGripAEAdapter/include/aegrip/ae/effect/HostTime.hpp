// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  HostTime.hpp
	@brief An exact time as Adobe states it: a value over a scale.

	Introduced in AEGrip 0.1.0. After Effects gives a time as a value and a scale per second. Premiere
	Pro's GPU filter counts ticks, which is the same form with a large scale. No conversion here passes
	through a floating-point number except the two that return one.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <compare>
#include <cstdint>
#include <optional>

AEGRIP_NAMESPACE_BEGIN

/*! A time in seconds, held as `value / scale`. The scale is positive. */
class HostTime {
public:
	constexpr HostTime() = default;
	/*! A scale of 0 or less counts as 1. */
	constexpr HostTime(std::int64_t value, std::int64_t scale) noexcept : value_(value), scale_(scale > 0 ? scale : 1) {}

	/*! The time at which a frame starts. The rate is in frames per second. Nothing when the rate is not
	    positive or the time does not fit. */
	static std::optional<HostTime> ofFrame(std::int64_t frame, Rational rate) noexcept;

	constexpr std::int64_t value() const noexcept { return value_; }
	constexpr std::int64_t scale() const noexcept { return scale_; }
	double seconds() const noexcept { return static_cast<double>(value_) / static_cast<double>(scale_); }

	/*! The frame that contains this time: the last one that starts at or before it. Exact up to
	    2^50 frames. */
	std::int64_t frameIndex(Rational rate) const noexcept;
	/*! The time in frames, with a fraction for a time between two frame starts. */
	Time frames(Rational rate) const noexcept;
	/*! The same time over another scale, when that scale holds it exactly. */
	std::optional<HostTime> atScale(std::int64_t scale) const noexcept;

	/*! Compares the times, so 1/2 equals 2/4. */
	friend std::strong_ordering operator<=>(const HostTime& a, const HostTime& b) noexcept;
	friend bool operator==(const HostTime& a, const HostTime& b) noexcept { return (a <=> b) == std::strong_ordering::equal; }

private:
	std::int64_t value_{0};
	std::int64_t scale_{1};
};

AEGRIP_NAMESPACE_END
