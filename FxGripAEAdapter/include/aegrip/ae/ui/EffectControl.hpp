// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  EffectControl.hpp
	@brief The controls an effect draws itself: an overlay on its layer, and a parameter's row in the
	       Effect Controls panel.

	Introduced in AEGrip 0.1.0. A control composes the parts of `core/Overlay.hpp` on a canvas. Its unit is
	a square pixel, and it counts up from the bottom. An overlay's canvas is the layer at full resolution.
	The canvas of a parameter's row is the row, in the panel's pixels. The framework turns Adobe's
	events and coordinates into calls of the control.

	The framework makes one control for each panel and keeps it until the panel closes. All calls come on
	the main thread.
*/
#pragma once

#include <aegrip/ae/effect/Instance.hpp>
#include <aegrip/ae/effect/ParamEdit.hpp>
#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/core/Overlay.hpp>

#include <cstdint>
#include <functional>
#include <string>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

/*! The panel a control lies in. */
enum class ControlPanel : std::uint8_t {
	Composition = 0,
	Layer,
	EffectControls,
};

/*! The cursors a control can ask for. */
enum class Cursor : std::uint8_t {
	Host = 0,  /*!< The host chooses. */
	Arrow,
	Crosshairs,
	Finger,
	Hand,
	Eyedropper,
	Pen,
	PenAdd,
	PenDelete,
	ResizeHorizontal,
	ResizeVertical,
	Rotate,
	Count,
};

/*! What one event lends to a control. */
struct ControlAccess {
	ParamHost* host{nullptr};
	/*! The sequence data, read when a control asks for it. */
	std::function<Instance&()> instance;
	/*! Runs when the first change gives the sequence data an identifier of its own. */
	std::function<void(const std::string& former)> renamed;
	/*! Runs before the event's first write of each parameter. An error refuses the write. The instance state
	    is the framework's, and a write of it does not count. */
	std::function<Error(ParameterId id)> writes;
	ControlPanel panel{ControlPanel::Composition};
	double pixelAspect{1};   /*!< The width of a layer pixel over its height. */
	bool writable{false};    /*!< A click, a drag, or a key. Adobe accepts a change in no other event. */
};

/*! The parameters as a control reaches them.

	@discussion The parts use the functions of `OverlayParameters`, which speak the canvas's language. A
	point is a place on the canvas. An angle is in radians and turns counterclockwise. `value` and `set`
	speak the effect's language: layer pixels that count down, and degrees that turn clockwise. Every read
	gives the value at the current time. */
class UiParameters final : public OverlayParameters {
public:
	explicit UiParameters(const ParamTable& params) : params_(params) {}

	bool getPoint(ParameterId id, Time time, Point2D& out) override;
	bool setPoint(ParameterId id, Time time, const Point2D& value) override;
	bool getNumber(ParameterId id, Time time, double& out) override;
	bool setNumber(ParameterId id, Time time, double value) override;
	/*! After Effects draws the handle of every point parameter over the layer. */
	bool hostDrawsHandle(ParameterId id) override;

	/*! The current value, as a render reads it. */
	template <typename Handle>
	typename Handle::ValueType value(Handle handle) const
	{
		return ParamReader(params_, host()).value(handle);
	}
	/*! Writes a value in a click, a drag, or a key event. The user can undo it. */
	template <typename Handle>
	Error set(Handle handle, typename Handle::ValueType value)
	{
		if (Error error = refusal()) {
			return error;
		}
		return ParamWriter(params_, host()).set(handle, std::move(value));
	}

	/*! Opens the host's color picker in a click, a drag, or a key event. It answers without a color when the
	    user cancels. Premiere Pro has none (Q-PPRO-010), and the answer is `Unsupported`. */
	Result<std::optional<RGB>> pickColor(const std::string& title, const RGB& start);

	/*! The applied effect's data. */
	const Instance& instance() const;
	/*! The applied effect's data for writing, in a click, a drag, or a key event only. After Effects does
	    not undo a change of it (Q-AE-011). */
	Instance& editInstance();
	/*! Whether `editInstance` was used since the last event began. */
	bool instanceEdited() const noexcept { return instanceEdited_; }

	/*! The parameters by their disk IDs, for code that works on any declaration. It lives as long as the
	    event. */
	ParamReader reader() const { return {params_, host()}; }
	/*! The same for writing. It throws outside a click, a drag, or a key event. */
	ParamWriter writer() const;
	/*! Whether the event is a click, a drag, or a key. */
	bool isWritable() const noexcept { return access_.writable; }

	ControlPanel panel() const noexcept { return access_.panel; }
	const HostProfile& profile() const { return host().profile(); }

	/*! Lends an event to the control, and takes it back when the object ends. The framework calls it. */
	class Loan {
	public:
		Loan(UiParameters& params, ControlAccess access) : params_(params)
		{
			params_.access_ = std::move(access);
			params_.instanceEdited_ = false;
		}
		~Loan() { params_.access_ = {}; }
		Loan(const Loan&) = delete;
		Loan& operator=(const Loan&) = delete;

	private:
		UiParameters& params_;
	};

private:
	ParamHost& host() const;
	Error refusal() const;
	/*! A declared parameter of one of the types, or null. */
	const ParamSpec* find(ParameterId id, std::initializer_list<ParamType> types) const noexcept;

	const ParamTable& params_;
	ControlAccess access_;
	bool instanceEdited_{false};
};

/*! A control the effect draws. Its parts read and write the parameters. */
class EffectControl : public OverlayControl {
public:
	explicit EffectControl(UiParameters& params) : OverlayControl(params), params_(params) {}

	UiParameters& params() noexcept { return params_; }
	/*! The cursor over a place of the canvas. The default is a finger over a part. */
	virtual Cursor cursor(const Point2D& canvasPoint, OverlayModifiers modifiers, const OverlayGeometry& geometry);

private:
	UiParameters& params_;
};

AEGRIP_NAMESPACE_END
