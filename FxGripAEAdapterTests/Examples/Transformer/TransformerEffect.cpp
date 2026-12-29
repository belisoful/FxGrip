// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Transformer: what the After Effects SDK's Transformer sample does. It blends the layer with a color and lays
// a second layer over it in the mode Difference.
//
// Shows a layer parameter in a closed group, and a second layer of another size, which goes to the middle.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <cmath>

using namespace aegrip;

namespace {

class Transformer final : public Effect {
	static constexpr LayerRequest kOther{2};
	/*! Where the second layer's corner goes. */
	struct Placed {
		int x{0};
		int y{0};
	};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Transformer (AEGrip)";
		descriptor.matchName = "BELI Transformer";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.readsTransparentPixels = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		colorBlend_ = params.floatSlider(1, "Color Blend").range(0, 100).defaultValue(50).display(SliderDisplay::Percent);
		color_ = params.color(2, "Color").defaultValue(RGB{0.5, 1, 1});
		params.topic(3, 6, "Second Layer", [&] {
			layerBlend_ = params.floatSlider(4, "Layer Blend").range(0, 100).defaultValue(100).display(SliderDisplay::Percent);
			layer_ = params.layer(5, "Layer").defaultLayer(LayerDefault::Self);
		}, true);
	}
	Error preRender(PreRender& pre) const override
	{
		const RenderInfo& info = pre.info();
		pre.request(kInput, pre.requested());
		// The size of the second layer comes first, because its place depends on it.
		const PixelRect size = pre.request({3}, layer_, {}).largest;
		const Placed at{(info.layerWidth - size.width()) / 2, (info.layerHeight - size.height()) / 2};
		const PixelRect& area = pre.requested();
		pre.request(kOther, layer_, {area.left - at.x, area.top - at.y, area.right - at.x, area.bottom - at.y});
		pre.keep(at);
		pre.resultFrom(kInput);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const Placed at = frame.kept<Placed>();
		const RGB color = frame.value(color_);
		const auto colorBlend = static_cast<float>(frame.value(colorBlend_) / 100);
		const auto layerBlend = static_cast<float>(frame.value(layerBlend_) / 100);
		const FrameImage& other = frame.layer(kOther);
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const PixelF over = other.at(x - at.x, y - at.y);
			const auto blend = [&](float a, double c, float b) {
				const float mixed = a + (static_cast<float>(c) - a) * colorBlend;
				return mixed + (std::abs(mixed - b) - mixed) * layerBlend * over.a;
			};
			return PixelF{blend(in.r, color.r, over.r), blend(in.g, color.g, over.g), blend(in.b, color.b, over.b), in.a};
		});
	}

private:
	FloatSliderParam colorBlend_;
	ColorParam color_;
	FloatSliderParam layerBlend_;
	LayerParam layer_;
};

}  // namespace

AEGRIP_EFFECT(Transformer)
