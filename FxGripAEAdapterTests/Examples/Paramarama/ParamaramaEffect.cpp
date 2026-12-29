// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Paramarama: what the After Effects SDK's Paramarama sample does. It has a control of every kind, and it
// sharpens by the first one.
//
// Shows the declarations of the controls and a button with a text for the user. Premiere Pro has no 3D point,
// which AEGrip then leaves out of the panel.
#include "../Common/Sharpen.hpp"

#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <cmath>

using namespace aegrip;

namespace {

class Paramarama final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Paramarama (AEGrip)";
		descriptor.matchName = "BELI Paramarama";
		descriptor.category = "AEGrip Examples/Adobe";
	}
	void declareParams(ParamDeclarations& params) override
	{
		amount_ = params.integerSlider(1, "An Integer Slider").range(0, 100).defaultValue(93);
		params.color(2, "A Color").defaultValue(RGB{0.4, 0.5, 0.6});
		params.floatSlider(3, "A Float Slider").range(2.387, 987.653).defaultValue(27.62).precision(2);
		params.checkbox(4, "A Checkbox").label("Pick me");
		params.angle(5, "An Angle");
		params.popup(6, "A Popup", {{"one", "One"}, {"two", "Two"}, {"three", "Three"}, {"four", "Four"}, {"five", "Five"}});
		params.point3D(7, "A 3D Point");
		button_ = params.button(8, "A Button").label("Press Me");
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (change.is(button_)) {
			change.showMessage("The button was pressed.");
		}
		return Error::none();
	}
	Error preRender(PreRender& pre) const override
	{
		sharpen::request(pre);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const int amount = frame.value(amount_);
		if (amount == 0) {
			return frame.copy(kInput);
		}
		// The strength has six steps above none.
		const auto center = static_cast<float>(1 + amount / 16);
		return frame.forEachPixel([&](int x, int y) { return sharpen::at(frame, x, y, center); });
	}

private:
	IntegerSliderParam amount_;
	ButtonParam button_;
};

}  // namespace

AEGRIP_EFFECT(Paramarama)
