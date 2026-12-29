// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/ui/ControlSession.hpp>

#include <cmath>
#include <set>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! A place no part reaches. */
constexpr Point2D kNowhere{-1e30, -1e30};
/*! The host's click count decides, so the control only checks that the pointer stayed on the part. */
constexpr double kDoubleClickReach = 16;

/*! The host of an event. It reports the first write of each parameter before it passes the write on. */
class ReportingHost final : public ParamHost {
public:
	ReportingHost(ParamHost& host, std::function<Error(ParameterId)> writes) : host_(host), writes_(std::move(writes)) {}
	const HostProfile& profile() const noexcept override { return host_.profile(); }
	Point2D layerSize() const override { return host_.layerSize(); }
	Error readCurrent(const ParamSpec& spec, int index, ParamValue& out) override { return host_.readCurrent(spec, index, out); }
	Error write(const ParamSpec& spec, int index, const ParamValue& value) override
	{
		if (Error error = report(spec)) {
			return error;
		}
		return host_.write(spec, index, value);
	}
	Error editKeys(const ParamSpec& spec, int index, const ParamKeyEdit& edit) override
	{
		if (Error error = report(spec)) {
			return error;
		}
		return host_.editKeys(spec, index, edit);
	}
	Error setHidden(const ParamSpec& spec, int index, bool hidden) override { return host_.setHidden(spec, index, hidden); }
	Error setEnabled(const ParamSpec& spec, int index, bool enabled) override { return host_.setEnabled(spec, index, enabled); }
	Error setName(const ParamSpec& spec, int index, const std::string& name) override { return host_.setName(spec, index, name); }
	Error setEntries(const ParamSpec& spec, int index, const std::vector<PopupEntry>& entries) override { return host_.setEntries(spec, index, entries); }
	Error readAt(const ParamSpec& spec, int index, HostTime time, ParamValue& out) override { return host_.readAt(spec, index, time, out); }
	Result<std::vector<HostTime>> keyTimes(const ParamSpec& spec, int index) override { return host_.keyTimes(spec, index); }
	HostTime currentTime() const override { return host_.currentTime(); }
	Rational frameRate() const override { return host_.frameRate(); }
	HostTime duration() const override { return host_.duration(); }
	double pixelAspect() const override { return host_.pixelAspect(); }
	std::optional<ClipInfo> clip() const override { return host_.clip(); }
	void showMessage(std::string text) override { host_.showMessage(std::move(text)); }
	Error readInput(HostTime time, const InputUse& use) override { return host_.readInput(time, use); }
	std::unique_ptr<ProgressDialog> startProgress(const std::string& title) override { return host_.startProgress(title); }
	Error movePlayhead(HostTime time) override { return host_.movePlayhead(time); }
	Result<std::vector<HostTime>> effectStarts() override { return host_.effectStarts(); }
	Result<std::optional<RGB>> pickColor(const std::string& title, const RGB& start) override { return host_.pickColor(title, start); }

private:
	Error report(const ParamSpec& spec)
	{
		if (spec.id != kParameterIdInstanceState && reported_.insert(spec.id).second) {
			if (Error error = writes_(spec.id)) {
				reported_.erase(spec.id);
				return error;
			}
		}
		return Error::none();
	}

	ParamHost& host_;
	std::function<Error(ParameterId)> writes_;
	std::set<ParameterId> reported_;
};

}  // namespace

Point2D CanvasMap::unitsPerPixel() const
{
	const RectD area = bounds();
	const Point2D center{(area.x1 + area.x2) / 2, (area.y1 + area.y2) / 2};
	const auto measure = [&](Point2D half) {
		const Point2D from = toPanel({center.x - half.x, center.y - half.y});
		const Point2D to = toPanel({center.x + half.x, center.y + half.y});
		const double pixels = std::hypot(to.x - from.x, to.y - from.y);
		// Adobe rounds a place to 1/65536 of a pixel, so a shorter distance says nothing.
		return pixels < 1e-3 ? 0.0 : 2 * std::hypot(half.x, half.y) / pixels;
	};
	return {measure({(area.x2 - area.x1) / 4, 0}), measure({0, (area.y2 - area.y1) / 4})};
}

bool ControlSession::ready()
{
	if (!made_) {
		control_ = make_(params_);
		made_ = true;
		if (control_ != nullptr) {
			control_->clock = [this] { return pressClock_; };
			control_->doubleClickPixels = kDoubleClickReach;
		}
	}
	return control_ != nullptr;
}

std::optional<OverlayGeometry> ControlSession::geometry(const CanvasMap& map, double time) const
{
	OverlayGeometry out;
	out.imageBounds = map.bounds();
	out.pixelScale = map.unitsPerPixel();
	out.time = time;
	if (!(out.pixelScale.x > 0) || !(out.pixelScale.y > 0)) {
		return std::nullopt;
	}
	return out;
}

ControlReply ControlSession::handle(const ControlEvent& event, ControlAccess access, const CanvasMap& map)
{
	std::optional<ReportingHost> reporting;
	if (access.host != nullptr && access.writable && access.writes) {
		access.host = &reporting.emplace(*access.host, std::move(access.writes));
	}
	const UiParameters::Loan loan(params_, std::move(access));
	if (!ready()) {
		return {};
	}
	if (event.action == ControlAction::Cancel) {
		// A release where the last report was moves nothing.
		control_->penUp(last_, event.modifiers, {});
		return {};
	}
	const std::optional<OverlayGeometry> geometry = this->geometry(map, event.time);
	const std::optional<Point2D> point = map.toCanvas(event.point);
	if (!geometry || !point) {
		return {};
	}
	return answer(event, *point, *geometry);
}

ControlReply ControlSession::answer(const ControlEvent& event, const Point2D& point, const OverlayGeometry& geometry)
{
	EffectControl& control = *control_;
	switch (event.action) {
	case ControlAction::Press: {
		// The host lost the end of the last drag.
		if (control.dragging()) {
			control.penUp(last_, event.modifiers, geometry);
		}
		if (event.clicks < 2) {
			pressClock_ += 2 * control.doubleClickInterval;
		}
		last_ = point;
		const bool changed = control.penDown(point, event.modifiers, geometry);
		const bool handled = changed || control.dragging();
		return {handled, control.dragging(), handled, Cursor::Host};
	}
	case ControlAction::Drag:
	case ControlAction::Release: {
		if (!control.dragging()) {
			return {};
		}
		last_ = point;
		if (event.action == ControlAction::Release) {
			control.penUp(point, event.modifiers, geometry);
		} else {
			control.penMotion(point, event.modifiers, geometry);
		}
		return {true, control.dragging(), true, Cursor::Host};
	}
	case ControlAction::Hover: {
		const bool changed = !control.dragging() && control.penMotion(point, event.modifiers, geometry);
		const Cursor cursor = control.cursor(point, event.modifiers, geometry);
		return {cursor != Cursor::Host, false, changed, cursor};
	}
	case ControlAction::Exit:
		return {false, false, !control.dragging() && control.penMotion(kNowhere, event.modifiers, geometry), Cursor::Host};
	case ControlAction::Key: {
		const bool changed = control.keyDown(event.keySymbol, event.modifiers, geometry);
		return {changed, false, changed, Cursor::Host};
	}
	default:
		return {};
	}
}

void ControlSession::draw(DrawKit& kit, double time, double screenPixelRatio, ControlAccess access, const CanvasMap& map)
{
	const UiParameters::Loan loan(params_, std::move(access));
	if (!ready()) {
		return;
	}
	if (std::optional<OverlayGeometry> geometry = this->geometry(map, time)) {
		geometry->screenPixelRatio = screenPixelRatio;
		control_->draw(kit, *geometry);
	}
}

AEGRIP_NAMESPACE_END
