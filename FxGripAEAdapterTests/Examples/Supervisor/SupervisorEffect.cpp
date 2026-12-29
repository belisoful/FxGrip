// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Supervisor: what the After Effects SDK's Supervisor sample does. A menu sets a color, a checkbox sets a slider,
// and a mode hides the controls that only an advanced user needs.
//
// Shows changes that follow a change (`paramChanged`), controls that come and go (`Visibility`), and a menu whose
// rows depend on another one (`setEntries`). A project keeps the row, so the declaration has as many as the longer
// list. Premiere Pro keeps the declared labels.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/features/Visibility.hpp>

#include <array>
#include <string>
#include <vector>

using namespace aegrip;

namespace {

class Supervisor final : public Effect {
	static constexpr ParameterId kMode = 1;
	static constexpr ParameterId kFlavor = 2;
	static constexpr ParameterId kColor = 3;
	static constexpr ParameterId kAmount = 4;
	static constexpr ParameterId kSetsAmount = 5;

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Supervisor (AEGrip)";
		descriptor.matchName = "BELI Supervisor";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
		descriptor.updatesParameterUI = true;
		const std::string advanced = "mode == \"advanced\"";
		descriptor.add<Visibility>(std::vector<VisibilityRule>{
			{kColor, advanced, ""},
			{kAmount, advanced, ""},
			{kSetsAmount, advanced, ""},
		});
	}
	void declareParams(ParamDeclarations& params) override
	{
		mode_ = params.popup(kMode, "Mode", {{"basic", "Basic"}, {"advanced", "Advanced"}}).key("mode").notAnimated().notifies();
		flavor_ = params.popup(kFlavor, "Flavor", {{"first", "Flavor 1"}, {"second", "Flavor 2"}, {"third", "Flavor 3"}, {"fourth", "Flavor 4"}}).notAnimated().notifies();
		color_ = params.color(kColor, "Color").defaultValue(kBasic.front().color);
		params.floatSlider(kAmount, "Amount").range(0, 100).defaultValue(28);
		setsAmount_ = params.checkbox(kSetsAmount, "").label("Set the Amount to 50%").notAnimated().notifies();
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (change.is(setsAmount_)) {
			if (!change.value(setsAmount_)) {
				return Error::none();
			}
			// The checkbox works as a button and springs back.
			if (Error error = change.write(kAmount, {Value(50.0), nullptr})) {
				return error;
			}
			return change.set(setsAmount_, false);
		}
		if (change.is(mode_)) {
			if (Error error = change.set(flavor_, 1)) {
				return error;
			}
			return change.set(color_, flavors(change).front().color);
		}
		return change.is(flavor_) ? change.set(color_, flavors(change)[static_cast<std::size_t>(change.value(flavor_) - 1)].color) : Error::none();
	}
	Error updateParamsUI(ParamAppearance& appearance, const Instance&) const override
	{
		if (!appearance.profile().supports(Capability::ParameterEnabledState)) {
			return Error::none();
		}
		std::vector<PopupEntry> entries;
		for (const Flavor& flavor : flavors(appearance)) {
			if (flavor.name != nullptr) {
				entries.push_back({flavor.name, flavor.name});
			}
		}
		return appearance.setEntries(flavor_, entries);
	}
	Error render(const RenderFrame& frame) const override
	{
		const RGB color = frame.value(color_);
		return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) {
			return PixelF{(in.r + static_cast<float>(color.r)) / 2, (in.g + static_cast<float>(color.g)) / 2, (in.b + static_cast<float>(color.b)) / 2, 1};
		});
	}

private:
	struct Flavor {
		const char* name;
		RGB color;
	};
	using Flavors = std::array<Flavor, 4>;
	/*! The basic mode has three. */
	static constexpr Flavors kBasic{{{"Chocolate", {0.35, 0.2, 0.1}}, {"Strawberry", {0.9, 0.35, 0.45}}, {"Sherbet", {1, 0.65, 0.3}}, {nullptr, {0.35, 0.2, 0.1}}}};
	static constexpr Flavors kAdvanced{{{"Pistachio", {0.6, 0.8, 0.45}}, {"Blueberry", {0.3, 0.35, 0.7}}, {"Licorice", {0.1, 0.08, 0.1}}, {"Lemon", {1, 0.95, 0.4}}}};
	const Flavors& flavors(const ParamReader& params) const { return params.entry(mode_) == "advanced" ? kAdvanced : kBasic; }

	PopupParam mode_;
	PopupParam flavor_;
	ColorParam color_;
	CheckboxParam setsAmount_;
};

}  // namespace

AEGRIP_EFFECT(Supervisor)
