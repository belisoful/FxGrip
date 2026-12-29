// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Brighten.cpp
	@brief A CPU filter for the tests: straight color times a power of two, with a mask and a mix.
*/
#include <ofxgrip/ofx/archetypes/FilterEffect.hpp>
#include <ofxgrip/ofx/components/MaskMix.hpp>
#include <ofxgrip/ofx/components/Unpremultiply.hpp>
#include <ofxgrip/ofx/effect/Registration.hpp>

#include <cmath>

using namespace ofxgrip;

namespace {

class Brighten final : public FilterEffect {
protected:
	void configure(EffectDescriptor& effect) override
	{
		effect.label = "Fixture brighten";
		effect.grouping = "Fixtures";
	}

	void declare(ContextDescriptor& context) override
	{
		context.add<Unpremultiply>();
		context.add<MaskMix>();
		power_ = context.params().addDouble("power").label("Power").range(-20, 20).displayRange(-5, 5);
	}

	Error filter(RenderFrame& frame, const InputImage& source) override
	{
		const double factor = std::pow(2.0, power_.in(frame.snapshot));
		const RectI inside = source.view.desc.bounds;
		return frame.forEachBand([&](const RectI& band) {
			for (int y = band.y1; y < band.y2; ++y) {
				for (int x = band.x1; x < band.x2; ++x) {
					const bool hasSource = x >= inside.x1 && x < inside.x2 && y >= inside.y1 && y < inside.y2;
					for (int channel = 0; channel < 4; ++channel) {
						const float in = hasSource ? readComponent(source.view.pixel(x, y), source.view.desc.depth, channel) : 0.0f;
						const float out = channel == 3 ? in : static_cast<float>(in * factor);
						writeComponent(frame.output.pixel(x, y), frame.output.desc.depth, channel, out);
					}
				}
			}
		});
	}

private:
	DoubleParam power_;
};

void registerEffects()
{
	registerEffect<Brighten>({.identifier = "com.belisoful.fixture.brighten"});
}

}  // namespace

OFXGRIP_BUNDLE(registerEffects)
