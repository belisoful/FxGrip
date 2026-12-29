// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Resizer: what the After Effects SDK's Resizer sample does. It adds a border around the layer.
//
// Shows an output that is larger than the layer, a parameter that starts off in projects saved before it came,
// and the composition's camera and lights. The sample reads the camera and does nothing with it. Here the
// border takes the color of the first light once the user turns that on.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <optional>

using namespace aegrip;

namespace {

class Resizer final : public Effect {
	struct Border {
		int width{0};
		int height{0};
		std::optional<RGB> light;
	};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Resizer (AEGrip)";
		descriptor.matchName = "BELI Resizer";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.expandsOutput = true;
		descriptor.readsTransparentPixels = true;
		descriptor.readsLights = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		amount_ = params.integerSlider(1, "Border").range(0, 100).defaultValue(50);
		color_ = params.color(2, "Color").defaultValue(RGB{0.5, 1, 1});
		scales_ = params.checkbox(3, "Scale with Resolution").defaultValue(true).valueInOldProjects(false);
		lit_ = params.checkbox(4, "Color of the First Light");
	}
	Error preRender(PreRender& pre) const override
	{
		const RenderInfo& info = pre.info();
		const int amount = pre.value(amount_);
		const Point2D scale = pre.value(scales_) ? info.downsample : Point2D{1, 1};
		Border border{static_cast<int>(amount * scale.x), static_cast<int>(amount * scale.y), std::nullopt};
		if (pre.value(lit_)) {
			if (const auto lights = pre.lights(info.time); !lights.empty()) {
				border.light = lights.front().color;
			}
		}
		const PixelRect layer = pre.request(kInput, pre.requested()).largest;
		const PixelRect all{layer.left - border.width, layer.top - border.height, layer.right + border.width, layer.bottom + border.height};
		pre.setResult(all.intersect(pre.requested()), all);
		pre.keep(border);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const RGB color = frame.kept<Border>().light.value_or(frame.value(color_));
		const PixelF border{static_cast<float>(color.r), static_cast<float>(color.g), static_cast<float>(color.b), 1};
		const PixelRect layer = frame.layer(kInput).bounds();
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			return x >= layer.left && x < layer.right && y >= layer.top && y < layer.bottom ? in : border;
		});
	}

private:
	IntegerSliderParam amount_;
	ColorParam color_;
	CheckboxParam scales_;
	CheckboxParam lit_;
};

}  // namespace

AEGRIP_EFFECT(Resizer)
