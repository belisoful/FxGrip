// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Convolutrix: what the After Effects SDK's Convolutrix sample does. It sharpens and blends in a color.
//
// Shows a group of controls that starts closed, and the names of the files and fonts a project needs
// (`externalDependencies`). The effect needs none and says so. The sample's strength grows in large steps.
// This one follows the slider.
#include "../Common/Sharpen.hpp"

#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <string>

using namespace aegrip;

namespace {

class Convolutrix final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Convolutrix (AEGrip)";
		descriptor.matchName = "BELI Convolutrix";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.externalDependencies = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		amount_ = params.floatSlider(1, "Sharpness").range(0, 100).defaultValue(50).display(SliderDisplay::Percent);
		params.topic(2, 5, "Color Blend", [&] {
			blend_ = params.floatSlider(3, "Blend").range(0, 100).defaultValue(50).display(SliderDisplay::Percent);
			color_ = params.color(4, "Color").defaultValue(RGB{1, 0, 1});
		}, true);
	}
	std::string externalDependencies(const Instance&, bool missingOnly) const override
	{
		return missingOnly ? std::string() : "Convolutrix needs no file and no font.";
	}
	Error preRender(PreRender& pre) const override
	{
		sharpen::request(pre);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const auto amount = static_cast<float>(frame.value(amount_) / 100);
		if (amount == 0) {
			return frame.copy(kInput);
		}
		const auto blend = static_cast<float>(frame.value(blend_) / 100);
		const RGB color = frame.value(color_);
		return frame.forEachPixel([&](int x, int y) {
			const PixelF in = sharpen::at(frame, x, y, 1 + 4 * amount);
			const auto mix = [blend](float a, double b) { return a + (static_cast<float>(b) - a) * blend; };
			// The color is opaque, so the alpha moves toward 1 with it.
			return PixelF{mix(in.r, color.r), mix(in.g, color.g), mix(in.b, color.b), mix(in.a, 1)};
		});
	}

private:
	FloatSliderParam amount_;
	FloatSliderParam blend_;
	ColorParam color_;
};

}  // namespace

AEGRIP_EFFECT(Convolutrix)
