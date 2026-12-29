// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PixelFormat.hpp
	@brief The layouts Adobe hosts hand pixels over in, and the float color an author works with.

	Introduced in AEGrip 0.1.0.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <cstdint>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The channel order and the depth of a frame. */
enum class PixelFormat : std::uint8_t {
	Argb8 = 0,   /*!< After Effects at 8 bits. */
	Argb16,      /*!< After Effects at 16 bits. White is 32768. */
	Argb32f,     /*!< After Effects at 32 bits. */
	Bgra8,       /*!< Premiere Pro software at 8 bits. */
	Bgra16f,     /*!< Premiere Pro GPU at 16 bits. */
	Bgra32f,     /*!< The After Effects GPU, and Premiere Pro software and GPU at 32 bits. */
};

/*! The name of a pixel format. */
std::string_view toString(PixelFormat format) noexcept;

/*! The order of a format's channels. */
constexpr ChannelOrder channelOrderOf(PixelFormat format) noexcept
{
	return format <= PixelFormat::Argb32f ? ChannelOrder::ARGB : ChannelOrder::BGRA;
}

/*! How a format stores a channel. */
constexpr BitDepth depthOf(PixelFormat format) noexcept
{
	switch (format) {
	case PixelFormat::Argb8:
	case PixelFormat::Bgra8:
		return BitDepth::UInt8;
	case PixelFormat::Argb16:
		return BitDepth::UInt15;
	case PixelFormat::Bgra16f:
		return BitDepth::Half;
	case PixelFormat::Argb32f:
	case PixelFormat::Bgra32f:
		return BitDepth::Float;
	}
	return BitDepth::None;
}

/*! The bytes of one pixel. */
constexpr std::size_t pixelBytesOf(PixelFormat format) noexcept { return 4 * bytesPerComponent(depthOf(format)); }

/*! A pixel as floats. White is 1, and a 32-bit frame holds values outside 0 through 1. */
struct PixelF {
	float r{0};
	float g{0};
	float b{0};
	float a{0};

	/*! The color multiplied by alpha. Weighted sums, such as a blur, need this form. */
	constexpr PixelF premultiplied() const noexcept { return {r * a, g * a, b * a, a}; }
	/*! The reverse of `premultiplied`. A pixel with no alpha gives transparent black. */
	constexpr PixelF straight() const noexcept { return a > 0 ? PixelF{r / a, g / a, b / a, a} : PixelF{}; }
	constexpr bool operator==(const PixelF&) const noexcept = default;
};

AEGRIP_NAMESPACE_END
