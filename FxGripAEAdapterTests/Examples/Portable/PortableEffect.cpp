// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Portable: what the After Effects SDK's Portable sample does. It moves the colors toward their average and
// says which application runs it.
//
// The sample finds the application by its version number. AEGrip's `HostProfile` names it. An effect should ask
// the profile for an ability (`supports`), because the name of a host says little about what it can do. The
// sample tells the user as soon as it is applied. This one waits for a click.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <string>

using namespace aegrip;

namespace {

class Portable final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Portable (AEGrip)";
		descriptor.matchName = "BELI Portable";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		mix_ = params.floatSlider(1, "Mix Channels").range(0, 200).defaultValue(10);
		where_ = params.button(2, "").label("Which Application?");
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (change.is(where_)) {
			change.showMessage("This is " + std::string(toString(change.profile().app())) + ".");
		}
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const auto mix = static_cast<float>(frame.value(mix_) / 100);
		const bool clips = frame.info().depth != BitDepth::Float;
		return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) {
			const float average = (in.r + in.g + in.b) / 3;
			const auto move = [&](float c) {
				const float out = average * mix + c * (1 - mix);
				return clips ? std::clamp(out, 0.0f, 1.0f) : out;
			};
			return PixelF{move(in.r), move(in.g), move(in.b), in.a};
		});
	}

private:
	FloatSliderParam mix_;
	ButtonParam where_;
};

}  // namespace

AEGRIP_EFFECT(Portable)
