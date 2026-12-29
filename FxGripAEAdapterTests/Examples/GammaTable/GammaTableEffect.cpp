// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Gamma Table: what the After Effects SDK's Gamma_Table sample does. It corrects the gamma.
//
// The sample keeps a table of 256 values in the data of each applied effect and changes it in the render. A
// render here changes nothing that lives longer than the frame, so frames can render on several threads. The
// power is worked out for each pixel, which is also exact at 16 and 32 bits.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <cmath>

using namespace aegrip;

namespace {

class GammaTable final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Gamma Table (AEGrip)";
		descriptor.matchName = "BELI GammaTable";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
	}
	void declareParams(ParamDeclarations& params) override { gamma_ = params.floatSlider(1, "Gamma").range(0, 2).defaultValue(1); }
	Error render(const RenderFrame& frame) const override
	{
		const double gamma = frame.value(gamma_);
		if (gamma == 1) {
			return frame.copy(kInput);
		}
		// A gamma of 0 leaves white alone.
		const auto power = static_cast<float>(1 / std::max(gamma, 1e-6));
		return frame.forEachPixel(kInput, [power](const PixelF& in, int, int) {
			const auto correct = [power](float c) { return c > 0 ? std::pow(c, power) : 0.0f; };
			return PixelF{correct(in.r), correct(in.g), correct(in.b), in.a};
		});
	}

private:
	FloatSliderParam gamma_;
};

}  // namespace

AEGRIP_EFFECT(GammaTable)
