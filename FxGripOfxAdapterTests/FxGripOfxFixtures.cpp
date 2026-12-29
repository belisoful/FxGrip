// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "FxGripOfxFixtures.hpp"

#include <ofxgrip/core/StringTable.hpp>
#include <ofxgrip/ofx/archetypes/RetimerEffect.hpp>
#include <ofxgrip/ofx/effect/Lowering.hpp>
#include <ofxgrip/ofx/effect/Registration.hpp>
#include <ofxgrip/ofx/features/About.hpp>
#include <ofxgrip/ofx/features/Debug.hpp>
#include <ofxgrip/ofx/features/InstanceTracker.hpp>
#include <ofxgrip/ofx/features/Localization.hpp>
#include <ofxgrip/ofx/features/SceneCapture.hpp>
#include <ofxgrip/ofx/features/Visibility.hpp>

#include <map>

using namespace ofxgrip;

namespace fixtures {
namespace {

Kinds s_kinds;

std::map<std::string, Hooks>& table()
{
	static std::map<std::string, Hooks> hooks;
	return hooks;
}

/*! A letter whose lower half differs from its upper half. */
class Label final : public OverlayControl {
public:
	using OverlayControl::OverlayControl;
	void drawForeground(DrawKit& kit, const OverlayGeometry&) override
	{
		kit.setColor({1.0f, 1.0f, 1.0f, 1.0f});
		kit.text("L", {4, 4}, OverlayTextAlign::LeftBottom);
	}
};

/*! Declares what `Declare` states, and runs the hooks of its name. */
class Fixture : public ImageEffect {
public:
	explicit Fixture(std::string name) : name_(std::move(name)) {}
	void describe(EffectDescriptor& effect) override
	{
		effect.label = "Fixture " + name_;
		effect.grouping = "Fixtures";
		if (name_ == "general") {
			effect.contexts = {EffectKind::General};
		}
		if (name_ == "localized") {
			effect.label = "fixture.name";
		}
		if (name_ == "label") {
			effect.overlay = true;
		}
		if (name_ == "integers") {
			effect.depths = {BitDepth::UInt8};
		}
	}
	void describeInContext(ContextDescriptor& context) override
	{
		ParamSetDescriptor& params = context.params();
		if (name_ == "kinds") {
			declareKinds(params);
		} else if (name_ == "general") {
			context.addClip("Under").optional(false);
			context.addClip("Over");
		} else if (name_ == "versioned") {
			params.addDouble("gain").label("Gain").defaultValue(1);
			if (major_ == 1) {
				return;
			}
			params.addDouble("brightness").label("Brightness").defaultValue(1).secret();
			context.add<Versioning>(StoredVersion{2, Version{2, 1, 0}}, std::vector<SchemaRenames>{{1, {{"brightness", "gain"}}}}, [](unsigned from, unsigned to, Version) {
				migrations().emplace_back(from, to);
				return Error::none();
			});
		} else if (name_ == "rules") {
			params.addChoice("mode").label("Mode").option("Hard").option("Soft");
			params.addDouble("softness").label("Softness").defaultValue(0.5);
			params.addBoolean("bypass").label("Bypass");
			params.addDouble("amount").label("Amount").defaultValue(1);
			context.add<Visibility>(std::vector<VisibilityRule>{{"softness", "mode == 'Soft'", ""}, {"amount", "", "!bypass"}});
		} else if (name_ == "bake") {
			bake_ = &context.add<PhysicsBake>();
		} else if (name_ == "window") {
			params.addPushButton("open").label("Open");
			window_ = &context.add<EffectWindow>();
		} else if (name_ == "scene") {
			context.add<SceneCapture>(2u);
		} else if (name_ == "analysis") {
			params.addPushButton("analyze").label("Analyze");
			analyzed().level = params.addDouble("level").label("Level").defaultValue(1);
			analyzed().spot = params.addDouble2D("spot").label("Spot").defaultValue({4, 5});
			analyzed().note = params.addString("note").label("Note").defaultValue("kept").secret();
			context.addClip("Matte").label("Matte");
			analysis_ = &context.add<Analysis>();
		} else if (name_ == "clash") {
			params.addDouble("first").label("First");
			const std::uint32_t id = bridge::stableParameterId("first");
			for (int i = 0;; ++i) {
				if (const std::string name = "p" + std::to_string(i); bridge::stableParameterId(name) == id) {
					params.addDouble(name).label("Second");
					break;
				}
			}
		} else if (name_ == "localized") {
			params.addDouble("amount").label("label.amount").defaultValue(1);
			params.addChoice("mode").label("label.mode").option("mode.one").option("mode.two");
			params.addString("text").label("label.text").defaultValue("text.hello");
			StringTable table;
			table.set("label.amount", "Betrag");
			table.set("label.mode", "Modus");
			table.set("mode.one", "Eins");
			table.set("mode.two", "Zwei");
			table.set("label.text", "Text");
			table.set("text.hello", "Hallo");
			table.set("label.other", "Anderer Betrag");
			context.add<Localization>(table);
		} else if (name_ == "store") {
			LicensingSpec spec;
			spec.provider = "static";
			context.add<Licensing>(spec, LicensedProduct{"com.belisoful.fixture.store", "Store", {1, 0, 0}});
			AboutMenu menu;
			menu.mainText = "Made for a test";
			menu.entries = {{AboutEntry::Kind::Link, "Help", "https://example.com", {}, {}}, {AboutEntry::Kind::Separator, {}, {}, {}, {}}, {AboutEntry::Kind::Text, "Version 1", {}, {}, {}}};
			context.add<About>(menu);
			context.add<Debug>(std::set<std::string>{}, true);
			context.add<InstanceTracker>(std::string("fixtures"));
			params.addDouble("hidden").label("Hidden").secret();
		}
	}
	std::unique_ptr<OverlayControl> createOverlay(OverlayParameters& parameters) override
	{
		return name_ == "label" ? std::make_unique<Label>(parameters) : nullptr;
	}
	Error created() override
	{
		if (const auto& hook = hooks(name_).created) {
			hook(*this);
		}
		return Error::none();
	}
	Error changed(const InstanceChangedArgs& change) override
	{
		if (const auto& hook = hooks(name_).changed) {
			hook(*this, change);
		}
		return Error::none();
	}
	Error render(RenderFrame& frame) override
	{
		if (const auto& hook = hooks(name_).render) {
			return hook(*this, frame);
		}
		frame.output.clear();
		return Error::none();
	}

	Analysis* analysis_{nullptr};
	PhysicsBake* bake_{nullptr};
	EffectWindow* window_{nullptr};

protected:
	unsigned major_{2};

private:
	static void declareKinds(ParamSetDescriptor& params)
	{
		Kinds& k = s_kinds;
		const GroupParam group = params.addGroup("group").label("Group").open(false);
		k.group = group;
		k.number = params.addDouble("number").label("Number").defaultValue(2).range(-10, 10).displayRange(0, 5).increment(0.5).parent(group);
		k.angle = params.addDouble("angle").label("Angle").doubleType(DoubleType::Angle).defaultValue(90).range(-360, 360);
		k.scale = params.addDouble("scale").label("Scale").doubleType(DoubleType::Scale).defaultValue(0.5).range(0, 2);
		k.position = params.addDouble2D("position").label("Position").doubleType(DoubleType::XYAbsolute).defaultCoordinates(CoordinateSystem::Normalised).defaultValue({0.25, 0.75});
		k.pixels = params.addDouble2D("pixels").label("Pixels").doubleType(DoubleType::XYAbsolute).defaultValue({960, 270});
		k.pair = params.addDouble2D("pair").label("Pair").defaultValue({1, 2}).range({0, 0}, {8, 9});
		k.triple = params.addDouble3D("triple").label("Triple").defaultValue({1, 2, 3});
		k.whole = params.addInteger("whole").label("Whole").defaultValue(7).range(1, 9);
		k.whole2 = params.addInteger2D("whole2").label("Whole 2").defaultValue({4, 5});
		k.whole3 = params.addInteger3D("whole3").label("Whole 3").defaultValue({6, 7, 8});
		k.color = params.addRGB("color").label("Color").defaultValue({0.1, 0.2, 0.3});
		k.colorAlpha = params.addRGBA("colorAlpha").label("Color Alpha").defaultValue({0.4, 0.5, 0.6, 0.7});
		k.toggle = params.addBoolean("toggle").label("Toggle").defaultValue(true);
		k.choice = params.addChoice("choice").label("Choice").option("A").option("B").option("C").defaultIndex(2);
		k.named = params.addStrChoice("named").label("Named").option("a", "First").option("b", "Second").defaultValue("b");
		k.text = params.addString("text").label("Text").defaultValue("Grüße");
		k.custom = params.addCustom("custom").label("Custom").defaultValue("{}");
		k.bytes = params.addBytes("bytes").label("Bytes").defaultValue({0, 1, 255});
		k.curve = params.addParametric("curve").label("Curve").curves(2).range(0, 1).point(0, 0, 1).point(0, 1, 0);
		k.button = params.addPushButton("button").label("Button");
		k.numbered = params.addDouble("numbered").label("Numbered").id(321).secret().enabled(false);
	}

	const std::string name_;
};

class Retime final : public RetimerEffect {
protected:
	void configure(EffectDescriptor& effect) override
	{
		effect.label = "Fixture retimer";
		effect.grouping = "Fixtures";
		effect.contexts = {EffectKind::Retimer};
	}
};

class OldVersioned final : public Fixture {
public:
	OldVersioned() : Fixture("versioned") { major_ = 1; }
};

EffectMaker make(const char* name)
{
	return [name] { return std::make_unique<Fixture>(name); };
}

void registerFixtures()
{
	for (const char* name : {"kinds", "general", "rules", "bake", "scene", "analysis", "clash", "localized", "store", "integers", "window", "label"}) {
		registerEffect({.identifier = std::string("com.belisoful.fixture.") + name}, make(name));
	}
	registerEffect({.identifier = "com.belisoful.fixture.retimer"}, [] { return std::make_unique<Retime>(); });
	registerEffectVersions({{{.identifier = "com.belisoful.fixture.versioned", .major = 2}, make("versioned")}, {{.identifier = "com.belisoful.fixture.versioned", .major = 1}, [] { return std::make_unique<OldVersioned>(); }}});
}

}  // namespace

Analyzed& analyzed()
{
	static Analyzed handles;
	return handles;
}

Hooks& hooks(const std::string& name)
{
	return table()[name];
}

void clear()
{
	table().clear();
	migrations().clear();
}

const Kinds& kinds()
{
	return s_kinds;
}

Analysis* analysisOf(ImageEffect& effect)
{
	return static_cast<Fixture&>(effect).analysis_;
}

PhysicsBake* bakeOf(ImageEffect& effect)
{
	return static_cast<Fixture&>(effect).bake_;
}

EffectWindow* windowOf(ImageEffect& effect)
{
	return static_cast<Fixture&>(effect).window_;
}

std::vector<std::pair<unsigned, unsigned>>& migrations()
{
	static std::vector<std::pair<unsigned, unsigned>> ran;
	return ran;
}

}  // namespace fixtures

OFXGRIP_BUNDLE(fixtures::registerFixtures)
