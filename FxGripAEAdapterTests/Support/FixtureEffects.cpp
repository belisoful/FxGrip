// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "FixtureEffects.hpp"

#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/FrameKernel.hpp>
#include <aegrip/ae/features/About.hpp>
#include <aegrip/ae/features/Debug.hpp>
#include <aegrip/ae/features/Licensing.hpp>
#include <aegrip/ae/features/Localization.hpp>
#include <aegrip/ae/features/Versioning.hpp>
#include <aegrip/ae/features/Visibility.hpp>

#include <cmath>
#include <mutex>

AEGRIP_DECLARE_KERNEL(ProcAmpKernel);

using namespace aegrip;

namespace fixtures {

std::function<Error(ParamChange&)> onClick;
std::function<Error(ParamAppearance&)> onUpdate;
std::atomic<LicenseStatus> license{LicenseStatus::Licensed};
std::string openedUrl;

namespace {

Licensing* licensingFeature = nullptr;

std::mutex seenLock;
Seen lastSeen;

struct PairValue {
	static constexpr std::uint16_t kVersion = 1;
	double a{1};
	double b{2};
	bool operator==(const PairValue&) const = default;
	void encode(ByteWriter& writer) const
	{
		writer.f64(a);
		writer.f64(b);
	}
	static bool decode(ByteReader& reader, std::uint16_t, PairValue& out) { return reader.f64(out.a) && reader.f64(out.b); }
	static PairValue interpolate(const PairValue& a, const PairValue& b, double t) { return {std::lerp(a.a, b.a, t), std::lerp(a.b, b.b, t)}; }
	std::string toText() const { return std::to_string(a) + " " + std::to_string(b); }
	static bool fromText(std::string_view, PairValue&) { return false; }
};

constexpr ArbitraryParam<PairValue> kPair{Kind::Pair};

class EveryKind final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Every Kind";
		descriptor.matchName = "TEST EveryKind";
		descriptor.category = "Tests";
		descriptor.updatesParameterUI = true;
		descriptor.readsOtherTimes = true;
		descriptor.sequenceData<Counter>();
	}
	void declareParams(ParamDeclarations& params) override
	{
		number_ = params.floatSlider(Kind::Number, "Number").range(-10, 10).defaultValue(1.5);
		whole_ = params.integerSlider(Kind::Whole, "Whole").range(0, 9).defaultValue(3);
		checked_ = params.checkbox(Kind::Checked, "Checked").defaultValue(true);
		angle_ = params.angle(Kind::Angle, "Angle").defaultValue(45.0);
		menu_ = params.popup(Kind::Menu, "Menu", {{"a", "A"}, {"b", "B"}, {"c", "C"}}).defaultEntry("b");
		color_ = params.color(Kind::Color, "Color").defaultValue(RGB{0.1, 0.2, 0.3});
		point_ = params.point(Kind::Point, "Point").defaultValue(Point2D{25, 75});
		point3D_ = params.point3D(Kind::Point3D, "Place");
		layer_ = params.layer(Kind::Layer, "Layer");
		path_ = params.path(Kind::Path, "Path");
		pair_ = params.arbitrary<PairValue>(Kind::Pair, "Pair");
		params.button(Kind::Button, "Button");
		params.topic(Kind::Topic, Kind::TopicEnd, "Topic", [&] { inTopic_ = params.floatSlider(Kind::InTopic, "In Topic").range(0, 1); });
		percent_ = params.floatSlider(Kind::Percent, "Percent").range(0, 200).defaultValue(100).display(SliderDisplay::Percent);
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (change.changed() != Kind::Button || !onClick) {
			return Error::none();
		}
		const auto run = std::exchange(onClick, {});
		return run(change);
	}
	Error updateParamsUI(ParamAppearance& params, const Instance&) const override { return onUpdate ? onUpdate(params) : Error::none(); }
	Error render(const RenderFrame& frame) const override
	{
		Seen now;
		now.number = frame.value(number_);
		now.whole = frame.value(whole_);
		now.checked = frame.value(checked_);
		now.angle = frame.value(angle_);
		now.entry = frame.entry(menu_);
		now.color = frame.value(color_);
		now.point = frame.value(point_);
		now.point3D = frame.value(point3D_);
		now.inTopic = frame.value(inTopic_);
		now.pair = frame.value(pair_).a * 100 + frame.value(pair_).b;
		now.percent = frame.value(percent_);
		now.path = frame.path(path_);
		now.count = frame.instanceData<Counter>().count;
		now.info = frame.info();
		{
			const std::lock_guard lock(seenLock);
			lastSeen = now;
		}
		return frame.copy(kInput);
	}

private:
	FloatSliderParam number_;
	IntegerSliderParam whole_;
	CheckboxParam checked_;
	AngleParam angle_;
	PopupParam menu_;
	ColorParam color_;
	PointParam point_;
	Point3DParam point3D_;
	LayerParam layer_;
	PathParam path_;
	ArbitraryParam<PairValue> pair_;
	FloatSliderParam inTopic_;
	FloatSliderParam percent_;
};

/*! The kernel of Invert ProcAmp for an effect that renders on the processor. */
class KernelOnProcessor final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Kernel on the Processor";
		descriptor.matchName = "TEST KernelOnProcessor";
		descriptor.category = "Tests";
	}
	void declareParams(ParamDeclarations& params) override { params.floatSlider(1, "Nothing").range(0, 1); }
	Error render(const RenderFrame& frame) const override
	{
		return kernel_.run(frame, {{"brightness", Value(0.25)}, {"contrast", Value(1.0)}, {"hueCosine", Value(1.0)}, {"hueSine", Value(0.0)}});
	}

private:
	FrameKernel kernel_{AEGRIP_KERNEL(ProcAmpKernel)};
};

/*! Uses an identifier that FxGrip keeps. */
class Clashing final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Clashing";
		descriptor.matchName = "TEST Clashing";
		descriptor.category = "Tests";
		descriptor.optionsDialog = true;
	}
	void declareParams(ParamDeclarations& params) override { params.floatSlider(9992, "Taken").range(0, 1); }
	Error render(const RenderFrame& frame) const override { return frame.copy(kInput); }
};

class Links final : public PathService {
public:
	std::filesystem::path cacheDirectory() override { return {}; }
	std::filesystem::path userSupportDirectory() override { return {}; }
	std::filesystem::path logDirectory() override { return {}; }
	bool openUrl(std::string_view url) override
	{
		openedUrl = url;
		return true;
	}
};

class Store final : public LicensingProvider {
public:
	std::string name() const override { return "tests"; }
	bool available() const override { return true; }
	LicenseStatus status(std::string_view) override { return license; }
	void startObserving(std::string_view, LicenseStatusHandler) override {}
	void stopObserving(std::string_view) override {}
};

/*! Multiplies the color with the gain, which moved from identifier 1 to 2 in the second version. */
class EveryFeature final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Every Feature";
		descriptor.matchName = "TEST EveryFeature";
		descriptor.category = "Tests";
		AboutMenu menu;
		menu.mainText = "Every Feature 2.0";
		menu.entries.push_back({AboutEntry::Kind::Link, "Help", "https://help.example", {}, {}});
		menu.entries.push_back({AboutEntry::Kind::Dialog, "Credits", {}, {}, "Written here."});
		const auto links = std::make_shared<Links>();
		descriptor.add<About>(menu, links);
		descriptor.add<Debug>();
		Licensing& licensing = descriptor.add<Licensing>(LicensingSpec{}, LicensedProduct{"test.feature", "Every Feature", {2, 0, 0}}, links, std::make_shared<Store>());
		licensingFeature = &licensing;
		descriptor.add<Versioning>(StoredVersion{2, {2, 0, 0}}, std::vector<SchemaMoves>{{1, {{1, 2}}}});
		StringTable german;
		german.set("Gain", "Verstärkung");
		descriptor.add<Localization>(german);
		descriptor.add<Visibility>(std::vector<VisibilityRule>{{3, "gain > 5", ""}});
	}
	void declareParams(ParamDeclarations& params) override
	{
		params.floatSlider(1, "Old Gain").range(0, 10).defaultValue(1).hidden();
		gain_ = params.floatSlider(2, "Gain").key("gain").range(0, 10).defaultValue(1);
		params.checkbox(3, "Only With Much Gain");
	}
	Error render(const RenderFrame& frame) const override
	{
		const auto gain = static_cast<float>(frame.value(gain_));
		return frame.forEachPixel(kInput, [gain](const PixelF& in, int, int) { return PixelF{in.r * gain, in.g * gain, in.b * gain, in.a}; });
	}

private:
	FloatSliderParam gain_;
};

}  // namespace

void refreshLicense()
{
	licensingFeature->refresh();
}

Seen seen()
{
	const std::lock_guard lock(seenLock);
	return lastSeen;
}

Error setPair(ParamWriter& params, double a, double b)
{
	return params.set(kPair, {a, b});
}

}  // namespace fixtures

using fixtures::Clashing;
using fixtures::EveryFeature;
using fixtures::EveryKind;
using fixtures::KernelOnProcessor;

namespace every_kind {
AEGRIP_EFFECT(EveryKind)
}
namespace kernel_on_processor {
AEGRIP_EFFECT(KernelOnProcessor)
}
namespace clashing {
AEGRIP_EFFECT(Clashing)
}
namespace every_feature {
AEGRIP_EFFECT(EveryFeature)
}
