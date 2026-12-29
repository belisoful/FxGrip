// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Checkout: what the After Effects SDK's Checkout sample does. The upper half of the frame shows a layer of
// the user's choice at another time.
//
// Shows a layer parameter that is read at a time other than the frame's, the options dialog of the Effect
// Controls panel, and its text. The sample also asks for a layer's depth channel and does nothing with it.
// AEGrip offers no such channels.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <string>

using namespace aegrip;

namespace {

class Checkout final : public Effect {
	static constexpr LayerRequest kOther{2};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Checkout (AEGrip)";
		descriptor.matchName = "BELI Checkout";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.readsOtherTimes = true;
		descriptor.readsTransparentPixels = true;
		descriptor.optionsDialog = true;
		descriptor.optionsName = "More...";
	}
	void declareParams(ParamDeclarations& params) override
	{
		offset_ = params.integerSlider(1, "Frame Offset").range(-100, 100);
		layer_ = params.layer(2, "Layer").defaultLayer(LayerDefault::Self);
	}
	Error options(Instance&, std::string& message) const override
	{
		message = "An effect can open a window of its own here.";
		return Error::none();
	}
	Error preRender(PreRender& pre) const override
	{
		const RenderInfo& info = pre.info();
		pre.request(kInput, pre.requested());
		const HostTime time = HostTime::ofFrame(info.frame() + pre.value(offset_), info.frameRate).value_or(info.time);
		pre.request(kOther, layer_, pre.requested(), time);
		pre.resultFrom(kInput);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		// A layer that is set to None reads as transparent black.
		const int middle = frame.info().layerHeight / 2;
		const FrameImage& input = frame.layer(kInput);
		const FrameImage& other = frame.layer(kOther);
		return frame.forEachRow([&](int left, int y, std::span<PixelF> row) { (y < middle ? other : input).readRow(left, y, row); });
	}

private:
	IntegerSliderParam offset_;
	LayerParam layer_;
};

}  // namespace

AEGRIP_EFFECT(Checkout)
