// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Invert ProcAmp: what the After Effects SDK's SDK_Invert_ProcAmp sample does. It inverts the colors and changes
// their brightness, contrast, hue, and saturation.
//
// Shows a render on the graphics card. The sample has a kernel for each graphics interface, two passes, and a
// version for the processor. Here one kernel does the work of both passes on every device.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/effect/FrameKernel.hpp>

#include <cmath>
#include <numbers>

AEGRIP_DECLARE_KERNEL(ProcAmpKernel);

using namespace aegrip;

namespace {

class InvertProcAmp final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Invert ProcAmp (AEGrip)";
		descriptor.matchName = "BELI InvertProcAmp";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
		descriptor.rendersOnGpu = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		brightness_ = params.floatSlider(1, "Brightness").range(-100, 100);
		contrast_ = params.floatSlider(2, "Contrast").range(0, 200).defaultValue(100);
		hue_ = params.angle(3, "Hue");
		saturation_ = params.floatSlider(4, "Saturation").range(0, 200).defaultValue(100);
	}
	Error render(const RenderFrame& frame) const override
	{
		const double hue = frame.value(hue_) * std::numbers::pi / 180;
		const double saturation = frame.value(saturation_) / 100;
		return kernel_.run(frame, {{"brightness", Value(frame.value(brightness_) / 100)}, {"contrast", Value(frame.value(contrast_) / 100)}, {"hueCosine", Value(std::cos(hue) * saturation)}, {"hueSine", Value(std::sin(hue) * saturation)}});
	}

private:
	FrameKernel kernel_{AEGRIP_KERNEL(ProcAmpKernel)};
	FloatSliderParam brightness_;
	FloatSliderParam contrast_;
	AngleParam hue_;
	FloatSliderParam saturation_;
};

}  // namespace

AEGRIP_EFFECT(InvertProcAmp)
