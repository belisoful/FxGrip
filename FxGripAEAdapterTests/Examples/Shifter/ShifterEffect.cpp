// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Shifter: what the After Effects SDK's Shifter sample does. It moves a copy of the layer and blends it with
// the layer.
//
// Shows a point parameter, reading between pixels (`FrameImage::sample`), and a message from another plug-in
// (`messageReceived`), which a general plug-in of After Effects sends.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>

#include <cmath>

using namespace aegrip;

namespace {

class Shifter final : public Effect {
	struct Shift {
		Point2D offset;
	};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Shifter (AEGrip)";
		descriptor.matchName = "BELI Shifter";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.readsTransparentPixels = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		offset_ = params.point(1, "Offset").defaultValue(Point2D{10, 10});
		opacity_ = params.floatSlider(2, "Opacity").range(0, 100).defaultValue(50).display(SliderDisplay::Percent);
	}
	Error messageReceived(Instance&, void* message) const override
	{
		// The sender and the effect agree on what the pointer means. Here only its arrival counts.
		return message != nullptr ? Error::none() : Error::make(ErrorCode::Value, "The message is empty");
	}
	Error preRender(PreRender& pre) const override
	{
		// The point is where the layer's center goes.
		const RenderInfo& info = pre.info();
		const Point2D to = pre.value(offset_);
		const Shift shift{{to.x - info.layerWidth / 2.0, to.y - info.layerHeight / 2.0}};
		const PixelRect& area = pre.requested();
		const int dx = static_cast<int>(std::floor(shift.offset.x));
		const int dy = static_cast<int>(std::floor(shift.offset.y));
		pre.request(kInput, area.unite({area.left - dx - 2, area.top - dy - 2, area.right - dx + 1, area.bottom - dy + 1}));
		pre.setResult(area.intersect(info.layerRect()), info.layerRect());
		pre.keep(shift);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const Point2D offset = frame.kept<Shift>().offset;
		const auto opacity = static_cast<float>(frame.value(opacity_) / 100);
		const FrameImage& input = frame.layer(kInput);
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const PixelF moved = input.sample(x + 0.5 - offset.x, y + 0.5 - offset.y).premultiplied();
			const PixelF still = in.premultiplied();
			const auto mix = [opacity](float a, float b) { return a + (b - a) * opacity; };
			return PixelF{mix(still.r, moved.r), mix(still.g, moved.g), mix(still.b, moved.b), mix(still.a, moved.a)}.straight();
		});
	}

private:
	PointParam offset_;
	FloatSliderParam opacity_;
};

}  // namespace

AEGRIP_EFFECT(Shifter)
