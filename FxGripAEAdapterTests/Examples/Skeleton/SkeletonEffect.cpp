// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Skeleton: what the After Effects SDK's Skeleton sample does. It adds light to every channel.
//
// Shows the least an effect needs: a name, two parameters, and one function for a pixel. The color
// parameter does nothing, as in the sample. The sample cuts the added light to 8 bits also in a 16-bit
// frame. This one has the same strength at every depth.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>

using namespace aegrip;

namespace {

class Skeleton final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Skeleton (AEGrip)";
		descriptor.matchName = "BELI Skeleton";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		gain_ = params.floatSlider(1, "Gain").range(0, 100).defaultValue(10);
		params.color(2, "Color").defaultValue(RGB{0.5, 1, 1});
	}
	Error render(const RenderFrame& frame) const override
	{
		const auto light = static_cast<float>(frame.value(gain_) / 100);
		const bool clips = frame.info().depth != BitDepth::Float;
		return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) {
			const auto add = [&](float c) { return clips ? std::min(c + light, 1.0f) : c + light; };
			return PixelF{add(in.r), add(in.g), add(in.b), in.a};
		});
	}

private:
	FloatSliderParam gain_;
};

}  // namespace

AEGRIP_EFFECT(Skeleton)
