// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/effect/Lowering.hpp>

#include <ofxgrip/core/Plist.hpp>
#include <ofxgrip/ofx/api/Names.hpp>
#include <ofxgrip/ofx/api/SuiteApi.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <map>

OFXGRIP_NAMESPACE_BEGIN

const char* requiredParameterName(EffectKind context) noexcept
{
	switch (context) {
	case EffectKind::Transition: return kParamTransition;
	case EffectKind::Retimer: return kParamSourceTime;
	default: return nullptr;
	}
}

std::optional<ParamType> hostParamType(ParamType type, const HostProfile&) noexcept
{
	return type == ParamType::Page ? std::nullopt : std::optional<ParamType>(type);
}

bool paramAnimates(const ParamDeclaration& declaration, const HostProfile&) noexcept
{
	switch (declaration.type) {
	case ParamType::String:
	case ParamType::Blob:
	case ParamType::Custom:
	case ParamType::Parametric:
	case ParamType::StrChoice:
	case ParamType::PushButton:
	case ParamType::Group:
	case ParamType::Page:
		return false;
	default:
		return declaration.animates.value_or(true);
	}
}

namespace bridge {
namespace {

// FxPlug takes 1 to 9998, and the framework's controls are above 9979. FxGrip's licensing numbers, 9960 to
// 9972, are free here, since an OfxGrip effect has its own licensing. The names' range leaves the low IDs
// to effects that declare theirs.
constexpr std::uint32_t kLastFreeId = 9979;
constexpr std::uint32_t kFirstNameId = 1000;
constexpr std::uint32_t kNameIds = 8900;

bool isPoint(const ParamDeclaration& d) noexcept
{
	return d.type == ParamType::Double2D && d.doubleType == DoubleType::XYAbsolute;
}

Control controlOf(const ParamDeclaration& d) noexcept
{
	switch (d.type) {
	case ParamType::Double:
		return d.doubleType == DoubleType::Angle ? Control::Angle : d.doubleType == DoubleType::Scale ? Control::Percent : Control::Slider;
	case ParamType::Double2D: return isPoint(d) ? Control::Point : d.doubleType == DoubleType::Scale ? Control::Percent : Control::Slider;
	case ParamType::Double3D: return d.doubleType == DoubleType::Angle ? Control::Angle : d.doubleType == DoubleType::Scale ? Control::Percent : Control::Slider;
	case ParamType::Integer:
	case ParamType::Integer2D:
	case ParamType::Integer3D: return Control::Integer;
	case ParamType::RGB: return Control::RGB;
	case ParamType::RGBA: return Control::RGBA;
	case ParamType::Boolean: return Control::Toggle;
	case ParamType::Choice:
	case ParamType::StrChoice: return Control::Menu;
	case ParamType::String: return Control::Text;
	case ParamType::PushButton: return Control::Button;
	case ParamType::Group: return Control::Group;
	default: return Control::Stored;
	}
}

bool hasParts(Control control) noexcept
{
	return control == Control::Slider || control == Control::Angle || control == Control::Percent || control == Control::Integer;
}

std::string partName(const ParamDeclaration& d, std::size_t index)
{
	return d.name + "." + "xyz"[index];
}

std::string labelOf(const std::string& label, const std::string& name)
{
	return label.empty() ? name : label;
}

void omissionsOf(const ParamDeclaration& d, std::vector<std::string>& out)
{
	const auto say = [&](const char* what) { out.push_back("Parameter " + d.name + ": " + what); };
	if (!d.hint.empty()) {
		say("FxPlug shows no hint");
	}
	if (d.type == ParamType::Custom || d.type == ParamType::Blob || d.type == ParamType::Parametric) {
		say("it is stored and has no control");
	}
	if (std::any_of(d.options.begin(), d.options.end(), [](const ChoiceEntry& o) { return o.order.has_value(); })) {
		say("the menu keeps the declared order of its entries");
	}
	if (!paramAnimates(d, {}) && d.animates.value_or(false)) {
		say("FxPlug does not animate this type");
	}
	if (isPoint(d) && d.defaultCoordinates != CoordinateSystem::Normalised && !d.defaultValue.empty()) {
		say("its default in pixels is placed for an image of 1920 by 1080");
	}
	if (!isPoint(d) && paramDimensions(d.type) > 0 && d.defaultCoordinates == CoordinateSystem::Normalised) {
		say("its default is a fraction, taken of an image of 1920 by 1080");
	}
	if (!d.evaluateOnChange) {
		say("FxPlug renders after every change");
	}
	if (!d.canUndo) {
		say("FxPlug can undo every change");
	}
}

}  // namespace

HostProfile fxPlugProfile()
{
	HostProfile profile;
	profile.hostName = "com.apple.FxPlug";
	profile.hostLabel = "FxPlug";
	profile.hostVersion = {4, 3, 5};
	profile.hostVersionLabel = "4.3.5";
	profile.apiVersionMinor = 5;
	SuiteAvailability& suites = profile.suites;
	suites.property = suites.imageEffect = suites.parameter = suites.memory = suites.multiThread = suites.messageV1 = suites.timeLine = suites.parametric = suites.interact = suites.draw = true;
	HostCapabilities& can = profile.capabilities;
	can.supportsMultipleClipPARs = true;
	can.supportsChoiceAnimation = true;
	can.supportsBooleanAnimation = true;
	// FontMenu then keeps the family's name beside the menu's index, which a saved project needs.
	can.supportsStrChoice = false;
	can.temporalClipAccess = true;
	can.supportsRenderQualityDraft = true;
	can.metalRender = true;
	can.nativeOrigin = "OfxImageEffectHostPropNativeOriginBottomLeft";
	can.colourManagement = true;
	can.supportedContexts = {"OfxImageEffectContextFilter", "OfxImageEffectContextGenerator", "OfxImageEffectContextTransition", "OfxImageEffectContextRetimer", "OfxImageEffectContextGeneral", "OfxImageEffectContextPaint"};
	can.supportedComponents = {"OfxImageComponentRGBA", "OfxImageComponentRGB", "OfxImageComponentAlpha"};
	can.supportedPixelDepths = {"OfxBitDepthFloat"};
	profile.deriveIdentity();
	return profile;
}

const HostParameter* HostPlan::parameter(std::string_view name) const noexcept
{
	const auto found = std::find_if(parameters.begin(), parameters.end(), [&](const HostParameter& p) { return p.control != Control::Image && p.declaration.name == name; });
	return found == parameters.end() ? nullptr : &*found;
}

const HostParameter* HostPlan::well(std::string_view clip) const noexcept
{
	const auto found = std::find_if(parameters.begin(), parameters.end(), [&](const HostParameter& p) { return p.control == Control::Image && p.clip == clip; });
	return found == parameters.end() ? nullptr : &*found;
}

const HostParameter* HostPlan::byId(std::uint32_t id) const noexcept
{
	const auto found = std::find_if(parameters.begin(), parameters.end(), [&](const HostParameter& p) { return std::find(p.ids.begin(), p.ids.end(), id) != p.ids.end(); });
	return found == parameters.end() ? nullptr : &*found;
}

std::uint32_t stableParameterId(std::string_view name) noexcept
{
	std::uint32_t hash = 2166136261u;  // FNV-1a
	for (const char c : name) {
		hash = (hash ^ static_cast<unsigned char>(c)) * 16777619u;
	}
	return kFirstNameId + hash % kNameIds;
}

std::uint32_t hostParameterId(const ParamDeclaration& declaration) noexcept
{
	return declaration.id >= 1 && declaration.id <= kLastFreeId ? declaration.id : stableParameterId(declaration.name);
}

double defaultNumber(const ParamDeclaration& d, std::size_t dimension) noexcept
{
	const std::vector<double> numbers = detail::valueNumbers(d.defaultValue);
	double value = dimension < numbers.size() ? numbers[dimension] : dimension == 3 && d.type == ParamType::RGBA ? 1.0 : 0.0;
	const double extent = dimension == 0 && d.doubleType != DoubleType::Y && d.doubleType != DoubleType::YAbsolute ? kReferenceSize.x : kReferenceSize.y;
	if (isPoint(d)) {
		return d.defaultCoordinates == CoordinateSystem::Normalised ? value : value / extent;
	}
	return d.defaultCoordinates == CoordinateSystem::Normalised ? value * extent : value;
}

SliderRange sliderRange(const ParamDeclaration& d, std::size_t i) noexcept
{
	const auto at = [i](const std::vector<double>& list) { return i < list.size() ? std::optional<double>(list[i]) : std::nullopt; };
	constexpr double limit = 1.0e9;
	const double start = defaultNumber(d, i);
	const bool whole = paramIsInteger(d.type);
	SliderRange range{};
	range.minimum = std::max(at(d.minimum).value_or(-limit), -limit);
	range.maximum = std::min(at(d.maximum).value_or(limit), limit);
	const double usual = d.doubleType == DoubleType::Angle ? 360.0 : d.doubleType == DoubleType::Scale ? 10.0 : 100.0;
	range.sliderMinimum = at(d.displayMinimum).value_or(at(d.minimum) && *at(d.minimum) > -limit ? *at(d.minimum) : std::min(-usual, start));
	range.sliderMaximum = at(d.displayMaximum).value_or(at(d.maximum) && *at(d.maximum) < limit ? *at(d.maximum) : std::max(usual, start));
	range.sliderMinimum = std::clamp(range.sliderMinimum, range.minimum, range.maximum);
	range.sliderMaximum = std::clamp(range.sliderMaximum, range.sliderMinimum, range.maximum);
	range.delta = d.increment.value_or(whole ? 1.0 : (range.sliderMaximum - range.sliderMinimum) / 100.0);
	if (whole) {
		range.delta = std::max(1.0, std::round(range.delta));
	} else if (!(range.delta > 0.0)) {
		range.delta = 0.01;
	}
	return range;
}

std::string defaultText(const ParamDeclaration& d)
{
	switch (d.type) {
	case ParamType::Blob: {
		const Bytes* bytes = d.defaultValue.tryAs<Bytes>();
		return bytes != nullptr ? base64Encode(*bytes) : std::string();
	}
	case ParamType::Parametric: {
		ParametricCurves curves = d.curvePoints;
		curves.resize(static_cast<std::size_t>(std::max(d.curves, 1)));
		for (std::vector<Point2D>& curve : curves) {
			if (curve.empty()) {
				curve = {{d.curveRange.x, d.curveRange.x}, {d.curveRange.y, d.curveRange.y}};
			}
			std::sort(curve.begin(), curve.end(), [](const Point2D& a, const Point2D& b) { return a.x < b.x; });
		}
		return encodeParametricCurves(curves);
	}
	default: {
		const std::string* text = d.defaultValue.tryAs<std::string>();
		return text != nullptr ? *text : std::string();
	}
	}
}

Error planParameters(const ContextDescriptor& context, const EffectDescriptor& effect, HostPlan& plan)
{
	plan = {};
	for (const std::string& omission : effectOmissions(effect)) {
		plan.omissions.push_back(omission);
	}
	const auto say = [&](const std::string& text) { plan.omissions.push_back(text); };

	const std::deque<ClipDeclaration>& clips = context.clips();
	if (!clips.empty() && context.context() != EffectKind::Generator) {
		plan.mainClip = clips.front().name;
	}
	for (const ClipDeclaration& clip : clips) {
		if (clip.fieldExtraction != FieldExtraction::Doubled) {
			say("Clip " + clip.name + ": FxPlug decides how the fields are read");
		}
		if (clip.name == plan.mainClip) {
			continue;
		}
		HostParameter& well = plan.parameters.emplace_back();
		well.control = Control::Image;
		well.clip = clip.name;
		well.label = labelOf(clip.label, clip.name);
		well.ids = {stableParameterId("clip." + clip.name)};
	}
	switch (context.context()) {
	case EffectKind::Transition:
		say("FxPlug has no transitions: SourceTo is an image well and Transition a slider the user animates");
		break;
	case EffectKind::Retimer:
		say("FxPlug does not control a retimer: SourceTime is a slider, in frames of the clip");
		break;
	case EffectKind::Paint:
		say("FxPlug has no paint effects: the brush is an image well");
		break;
	default:
		break;
	}

	const auto add = [&](const ParamDeclaration& d) {
		if (d.type == ParamType::Page) {
			say("Page " + d.name + ": FxPlug has no pages, so the groups hold the parameters");
			return;
		}
		HostParameter& p = plan.parameters.emplace_back();
		p.declaration = d;
		p.control = controlOf(d);
		p.label = labelOf(d.label, d.name);
		if (const ParamDeclaration* parent = d.parent.empty() ? nullptr : context.params().find(d.parent)) {
			p.parent = hostParameterId(*parent);
		}
		const auto dimensions = static_cast<std::size_t>(paramDimensions(d.type));
		if (hasParts(p.control) && dimensions > 1) {
			for (std::size_t i = 0; i < dimensions; ++i) {
				p.ids.push_back(stableParameterId(partName(d, i)));
			}
		} else {
			p.ids.push_back(hostParameterId(d));
		}
		omissionsOf(d, plan.omissions);
	};
	const std::deque<ParamDeclaration>& declared = context.params().declarations();
	for (const ParamDeclaration& d : declared) {
		add(d);
	}
	const char* required = requiredParameterName(context.context());
	if (required != nullptr && plan.parameter(required) == nullptr) {
		ParamDeclaration control;
		control.name = required;
		control.label = context.context() == EffectKind::Transition ? "Transition" : "Source Time";
		control.hostControlled = true;
		control.id = stableParameterId(required);
		add(control);
	}
	if (required != nullptr) {
		HostParameter& p = *std::find_if(plan.parameters.begin(), plan.parameters.end(), [&](const HostParameter& each) { return each.control != Control::Image && each.declaration.name == required; });
		if (context.context() == EffectKind::Transition) {
			p.control = Control::Percent;
			p.declaration.doubleType = DoubleType::Scale;
			p.declaration.minimum = p.declaration.displayMinimum = {0.0};
			p.declaration.maximum = p.declaration.displayMaximum = {1.0};
		} else {
			p.declaration.displayMinimum = {0.0};
			p.declaration.displayMaximum = {1000.0};
		}
	}
	if (plan.parameter(kInstanceStateParameterKey) == nullptr) {
		ParamDeclaration state;
		state.name = kInstanceStateParameterKey;
		state.type = ParamType::Custom;
		state.secret = true;
		state.animates = false;
		HostParameter& p = plan.parameters.emplace_back();
		p.declaration = state;
		p.control = Control::Stored;
		p.label = "State";
		p.ids = {hostParameterId(state)};
	}

	std::map<std::uint32_t, std::string> taken;
	for (const HostParameter& p : plan.parameters) {
		const std::string name = p.control == Control::Image ? "clip." + p.clip : p.declaration.name;
		for (const std::uint32_t id : p.ids) {
			if (const auto [other, free] = taken.emplace(id, name); !free) {
				return Error::make(ErrorCode::InvalidParameter, "Two parameters get the same FxPlug ID. Give one of them an ID with id()").with("parameter", name).with("other", other->second).with("id", std::to_string(id));
			}
		}
	}
	return Error::none();
}

std::vector<std::string> effectOmissions(const EffectDescriptor& effect)
{
	std::vector<std::string> out;
	const auto say = [&](bool on, const char* text) {
		if (on) {
			out.emplace_back(text);
		}
	};
	say(effect.contexts.size() > 1, "FxPlug has one plug-in for an effect, which runs in one of its contexts");
	say(effect.sequentialRender == SequentialRender::Required, "FxPlug renders frames in any order, and the effect asks for them in sequence");
	say(effect.fieldRenderTwiceAlways, "FxPlug decides how an interlaced frame is rendered");
	say(effect.openGLRender && !effect.metalRender && !effect.cpuRender, "The effect renders with OpenGL alone, which the adapter does not run");
	for (const ExtensionProperty& property : effect.extensionProperties) {
		out.push_back("The descriptor property " + property.name + " belongs to another host");
	}
	return out;
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
