// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Noise: what the After Effects SDK's SDK_Noise sample does. It adds a random brightness to each pixel.
//
// Shows a picture that changes from frame to frame with the same parameters. The sample takes the next number
// of a generator that all threads share, so a frame looks different each time it renders. Here a pixel's noise
// depends on its place and the frame alone.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <cstdint>

using namespace aegrip;

namespace {

class Noise final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Noise (AEGrip)";
		descriptor.matchName = "BELI Noise";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.variesOverTime = true;
	}
	void declareParams(ParamDeclarations& params) override { amount_ = params.floatSlider(1, "Noise").range(0, 1000).slider(0, 100).defaultValue(10).display(SliderDisplay::Percent); }
	Error render(const RenderFrame& frame) const override
	{
		const auto strength = static_cast<float>(frame.value(amount_) / 100);
		const auto seed = static_cast<std::uint32_t>(frame.info().frame());
		const bool clips = frame.info().depth != BitDepth::Float;
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const float light = random(static_cast<std::uint32_t>(x), static_cast<std::uint32_t>(y), seed) * strength;
			const auto add = [&](float c) { return clips ? std::min(c + light, 1.0f) : c + light; };
			return PixelF{add(in.r), add(in.g), add(in.b), in.a};
		});
	}

private:
	/*! A number from 0 to 1. */
	static float random(std::uint32_t x, std::uint32_t y, std::uint32_t seed) noexcept
	{
		std::uint32_t h = x * 0x9E3779B1u ^ y * 0x85EBCA77u ^ seed * 0xC2B2AE3Du;
		h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
		h = (h ^ (h >> 12)) * 0x297A2D39u;
		return static_cast<float>(h ^ (h >> 15)) / 4294967296.0f;
	}

	FloatSliderParam amount_;
};

}  // namespace

AEGRIP_EFFECT(Noise)
