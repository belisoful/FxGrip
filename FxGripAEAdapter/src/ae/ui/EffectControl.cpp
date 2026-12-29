// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/ui/EffectControl.hpp>

#include <algorithm>
#include <string>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr double kDegreesPerRadian = 57.295779513082320877;

Error wrongPhase(const char* why)
{
	return Error::make(ErrorCode::WrongPhase, "The effect failed.", why);
}

}  // namespace

ParamHost& UiParameters::host() const
{
	if (access_.host == nullptr) {
		throw AEGripException(wrongPhase("a control used the parameters outside an event"));
	}
	return *access_.host;
}

Error UiParameters::refusal() const
{
	return access_.writable ? Error::none() : wrongPhase("a control changes a value outside a click, a drag, or a key event");
}

const ParamSpec* UiParameters::find(ParameterId id, std::initializer_list<ParamType> types) const noexcept
{
	const ParamSpec* spec = params_.find(id);
	return spec != nullptr && std::find(types.begin(), types.end(), spec->type) != types.end() ? spec : nullptr;
}

bool UiParameters::getPoint(ParameterId id, Time, Point2D& out)
{
	if (find(id, {ParamType::Point}) == nullptr) {
		return false;
	}
	const Point2D point = value(PointParam{id});
	out = {point.x * access_.pixelAspect, host().layerSize().y - point.y};
	return true;
}

bool UiParameters::setPoint(ParameterId id, Time, const Point2D& value)
{
	if (find(id, {ParamType::Point}) == nullptr) {
		return false;
	}
	return set(PointParam{id}, {value.x / access_.pixelAspect, host().layerSize().y - value.y}).ok();
}

bool UiParameters::getNumber(ParameterId id, Time, double& out)
{
	const ParamSpec* spec = find(id, {ParamType::FloatSlider, ParamType::Angle, ParamType::Checkbox, ParamType::Popup});
	if (spec == nullptr) {
		return false;
	}
	switch (spec->type) {
	case ParamType::Angle:
		out = -value(AngleParam{id}) / kDegreesPerRadian;
		break;
	case ParamType::Checkbox:
		out = value(CheckboxParam{id}) ? 1 : 0;
		break;
	case ParamType::Popup:
		out = value(PopupParam{id});
		break;
	default:
		out = value(FloatSliderParam{id});
		break;
	}
	return true;
}

bool UiParameters::setNumber(ParameterId id, Time, double value)
{
	const ParamSpec* spec = find(id, {ParamType::FloatSlider, ParamType::Angle, ParamType::Checkbox, ParamType::Popup});
	if (spec == nullptr) {
		return false;
	}
	switch (spec->type) {
	case ParamType::Angle:
		return set(AngleParam{id}, -value * kDegreesPerRadian).ok();
	case ParamType::Checkbox:
		return set(CheckboxParam{id}, value != 0).ok();
	case ParamType::Popup:
		return set(PopupParam{id}, static_cast<int>(value)).ok();
	default:
		return set(FloatSliderParam{id}, value).ok();
	}
}

bool UiParameters::hostDrawsHandle(ParameterId id)
{
	return access_.panel != ControlPanel::EffectControls && find(id, {ParamType::Point}) != nullptr;
}

Result<std::optional<RGB>> UiParameters::pickColor(const std::string& title, const RGB& start)
{
	if (Error error = refusal()) {
		return error;
	}
	return host().pickColor(title, start);
}

ParamWriter UiParameters::writer() const
{
	if (Error error = refusal()) {
		throw AEGripException(std::move(error));
	}
	return {params_, host()};
}

const Instance& UiParameters::instance() const
{
	if (!access_.instance) {
		throw AEGripException(wrongPhase("a control used the effect's data outside an event"));
	}
	return access_.instance();
}

Instance& UiParameters::editInstance()
{
	if (Error error = refusal()) {
		throw AEGripException(std::move(error));
	}
	static_cast<void>(instance());
	Instance& out = access_.instance();
	// The first change makes a duplicated effect its own.
	const std::string former = out.id();
	out.takeOwnId();
	instanceEdited_ = true;
	if (access_.renamed && out.id() != former) {
		access_.renamed(former);
	}
	return out;
}

Cursor EffectControl::cursor(const Point2D&, OverlayModifiers, const OverlayGeometry&)
{
	return hoveredPart() == 0 ? Cursor::Host : Cursor::Finger;
}

AEGRIP_NAMESPACE_END
