// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Sharpens a layer with the four neighbors of a pixel. Convolutrix and Paramarama share it.
#pragma once

#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>

namespace sharpen {

/*! Requests one pixel around the frame. */
inline void request(aegrip::PreRender& pre)
{
	const aegrip::PixelRect& area = pre.requested();
	pre.request(aegrip::Effect::kInput, {area.left - 1, area.top - 1, area.right + 1, area.bottom + 1});
	pre.resultFrom(aegrip::Effect::kInput);
}

/*! The color of a pixel with the weight `center`, and the rest of 1 split over its neighbors. An edge pixel
    stands for its missing neighbor. The alpha stays: a sharpened alpha would leave the range from 0 to 1. */
inline aegrip::PixelF at(const aegrip::RenderFrame& frame, int x, int y, float center)
{
	using aegrip::PixelF;
	const aegrip::FrameImage& image = frame.layer(aegrip::Effect::kInput);
	const aegrip::PixelRect& bounds = image.bounds();
	const auto read = [&](int px, int py) { return image.at(std::clamp(px, bounds.left, bounds.right - 1), std::clamp(py, bounds.top, bounds.bottom - 1)); };
	const PixelF middle = image.at(x, y);
	const PixelF around[] = {read(x - 1, y), read(x + 1, y), read(x, y - 1), read(x, y + 1)};
	const float side = (1 - center) / 4;
	PixelF out{middle.r * center, middle.g * center, middle.b * center, middle.a};
	for (const PixelF& color : around) {
		out.r += color.r * side;
		out.g += color.g * side;
		out.b += color.b * side;
	}
	if (frame.info().depth != aegrip::BitDepth::Float) {
		out.r = std::clamp(out.r, 0.0f, 1.0f);
		out.g = std::clamp(out.g, 0.0f, 1.0f);
		out.b = std::clamp(out.b, 0.0f, 1.0f);
	}
	return out;
}

}  // namespace sharpen
