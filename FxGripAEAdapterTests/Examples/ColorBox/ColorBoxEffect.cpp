// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Color Box: what the After Effects SDK's Custom_ECW_UI sample does. A drag in a box picks a color, which tints the
// layer.
//
// Shows a control of the effect's own in the Effect Controls panel. The sample puts it on a color parameter.
// AEGrip draws a control for a parameter of the effect's own type, which holds the color here.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/ui/ContentControl.hpp>
#include <aegrip/core/Codec.hpp>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <functional>
#include <locale>
#include <memory>
#include <sstream>
#include <string>
#include <string_view>

using namespace aegrip;

namespace {

/*! The place of the pick in the box, from the top left. */
struct Pick {
	static constexpr std::uint16_t kVersion = 1;
	double x{0};
	double y{0};

	bool operator==(const Pick&) const = default;
	/*! Red grows to the right, blue downward, and green with both. */
	RGB color() const noexcept { return {x, std::fmod(x + y, 1.0), y}; }
	void encode(ByteWriter& writer) const
	{
		writer.f64(x);
		writer.f64(y);
	}
	static bool decode(ByteReader& reader, std::uint16_t, Pick& out) { return reader.f64(out.x) && reader.f64(out.y); }
	static Pick interpolate(const Pick& a, const Pick& b, double t) { return {std::lerp(a.x, b.x, t), std::lerp(a.y, b.y, t)}; }
	std::string toText() const
	{
		std::ostringstream text;
		text.imbue(std::locale::classic());
		text << x << ' ' << y;
		return text.str();
	}
	static bool fromText(std::string_view text, Pick& out)
	{
		std::istringstream stream{std::string(text)};
		stream.imbue(std::locale::classic());
		return static_cast<bool>(stream >> out.x >> out.y);
	}
};

/*! The box in the color it picks, with a mark at the place. */
class Box final : public ViewContent {
public:
	Pick pick;
	std::function<void(const Pick&)> onPick;
	void draw(DrawKit& kit) override
	{
		const RGB color = pick.color();
		kit.setColor({static_cast<float>(color.r), static_cast<float>(color.g), static_cast<float>(color.b), 1});
		kit.rectangle({0, 0}, {size().width, size().height});
		const Point2D at{pick.x * size().width, (1 - pick.y) * size().height};
		kit.setColor({1, 1, 1, 1});
		kit.setLineWidth(1);
		kit.ellipse({at.x - 4, at.y - 4}, {at.x + 4, at.y + 4});
	}
	void mouseDown(const ViewMouse& mouse) override { take(mouse); }
	void mouseDragged(const ViewMouse& mouse) override { take(mouse); }

private:
	void take(const ViewMouse& mouse) { onPick({std::clamp(mouse.position.x / size().width, 0.0, 1.0), std::clamp(1 - mouse.position.y / size().height, 0.0, 1.0)}); }
};

class ColorBox final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Color Box (AEGrip)";
		descriptor.matchName = "BELI ColorBox";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
	}
	void declareParams(ParamDeclarations& params) override { pick_ = params.arbitrary<Pick>(1, "Color").control(150, 150); }
	Error render(const RenderFrame& frame) const override
	{
		const RGB color = frame.value(pick_).color();
		return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) {
			return PixelF{(in.r + static_cast<float>(color.r)) / 2, (in.g + static_cast<float>(color.g)) / 2, (in.b + static_cast<float>(color.b)) / 2, in.a};
		});
	}
	std::unique_ptr<EffectControl> createControl(ParameterId id, UiParameters& params) const override
	{
		if (id != pick_.id) {
			return nullptr;
		}
		auto box = std::make_shared<Box>();
		Box* shown = box.get();
		box->onPick = [this, shown, &params](const Pick& pick) {
			shown->pick = pick;
			static_cast<void>(params.set(pick_, pick));
		};
		return std::make_unique<ContentControl>(params, box, [this, shown, &params] { shown->pick = params.value(pick_); });
	}

private:
	ArbitraryParam<Pick> pick_;
};

}  // namespace

AEGRIP_EFFECT(ColorBox)
