// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Gradient.hpp
	@brief A color gradient as a value: stops along 0 to 1, sampling, blending, and a codec.

	Introduced in AEGrip 0.1.0. FxGrip's gradient parameter reads the ramp FxPlug's host edits
	and binds it to a shader as a texture. Adobe has no gradient parameter, so an
	arbitrary parameter holds the bytes of `GradientData::encode`, and a kernel
	reads its samples as a one-row texture.

	- A stop has a location, an RGBA color, and a midpoint. The midpoint is where, between this
	  stop and the next, the color is half of each.
	- Before the first stop and after the last, the color holds.
	- A gradient without stops is transparent black.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Image.hpp>
#include <aegrip/core/Types.hpp>
#include <aegrip/core/Value.hpp>

#include <cstddef>
#include <span>
#include <string>
#include <string_view>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! One stop. Introduced in AEGrip 0.1.0. */
struct GradientStop {
	double location{0};   /*!< 0 to 1. */
	RGBA color{0, 0, 0, 1};
	double midpoint{0.5}; /*!< 0 to 1, as a fraction of the way to the next stop. */
	bool operator==(const GradientStop&) const = default;
};

/*! An immutable gradient. Introduced in AEGrip 0.1.0. */
class GradientData {
public:
	/*! A gradient without stops. */
	GradientData() = default;
	/*! A gradient through the stops. Locations and midpoints clamp to 0 to 1, and the stops sort
	    by location, keeping the given order between equal locations. */
	explicit GradientData(std::vector<GradientStop> stops);
	/*! Opaque black at 0 to opaque white at 1: the value of an empty gradient parameter. */
	static GradientData blackToWhite();

	const std::vector<GradientStop>& stops() const noexcept { return stops_; }
	bool empty() const noexcept { return stops_.empty(); }

	/*! The color at a location. */
	RGBA colorAt(double location) const noexcept;
	/*! `count` colors at the centers of `count` equal cells across 0 to 1, as a linear texture
	    samples them. */
	std::vector<RGBA> sampled(std::size_t count) const;
	/*! The gradient blended toward `right`, for a value between two keyframes. Gradients with
	    the same stop count blend stop by stop. Others step at the half. */
	GradientData interpolated(const GradientData& right, double amount) const;

	/*! The binary form, magic `OGGR`. */
	Bytes encode() const;
	/*! Reads a gradient `encode` wrote. Other bytes leave `out` empty and return an error. */
	static Error decode(std::span<const std::uint8_t> bytes, GradientData& out);
	/*! Reads base64 of `encode`. Empty text reads as `blackToWhite`. */
	static Error fromText(std::string_view text, GradientData& out);
	/*! Base64 of `encode`. */
	std::string toText() const;

	bool operator==(const GradientData&) const = default;

private:
	std::vector<GradientStop> stops_;
};

/*! The texels a kernel's gradient texture has. Introduced in AEGrip 0.1.0. */
inline constexpr int kGradientTextureWidth = 256;

/*! The gradient as a one-row 32-bit float RGBA image of `width` samples over x 0 to `width`,
    y 0 to 1, with straight alpha. A kernel reads it as a texture. Introduced in AEGrip 0.1.0. */
ImageBuffer gradientImage(const GradientData& gradient, int width = kGradientTextureWidth);

AEGRIP_NAMESPACE_END
