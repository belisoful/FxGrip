// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ControlSession.hpp
	@brief One control while its panel is open: the events it gets, and where its canvas lies.

	Introduced in AEGrip 0.1.0. The bridge uses it, and so do tests. An author writes an `EffectControl`.
*/
#pragma once

#include <aegrip/ae/ui/EffectControl.hpp>

#include <functional>
#include <memory>
#include <optional>

AEGRIP_NAMESPACE_BEGIN

/*! Where a canvas lies in its panel. A panel's pixels count down from the top. */
class CanvasMap {
public:
	virtual ~CanvasMap() = default;
	/*! The canvas without its margins: the layer, or the row. */
	virtual RectD bounds() const = 0;
	virtual Point2D toPanel(const Point2D& canvas) const = 0;
	/*! Nothing for a layer that is scaled to zero. */
	virtual std::optional<Point2D> toCanvas(const Point2D& panel) const = 0;

	/*! Canvas units for one panel pixel along each axis, measured across the middle of the bounds. Zero
	    where the canvas has no size in the panel. */
	Point2D unitsPerPixel() const;
};

/*! The canvas of a parameter's row in the Effect Controls panel. */
class RowMap final : public CanvasMap {
public:
	/*! The row in the panel, with y down. */
	RowMap(double left, double top, double width, double height) : left_(left), top_(top), width_(width), height_(height) {}
	RectD bounds() const override { return {0, 0, width_, height_}; }
	Point2D toPanel(const Point2D& canvas) const override { return {left_ + canvas.x, top_ + height_ - canvas.y}; }
	std::optional<Point2D> toCanvas(const Point2D& panel) const override { return Point2D{panel.x - left_, top_ + height_ - panel.y}; }

private:
	double left_;
	double top_;
	double width_;
	double height_;
};

/*! What happened in a panel. */
enum class ControlAction : std::uint8_t {
	Press = 0,
	Drag,
	Release,  /*!< The last report of a drag. */
	Hover,
	Exit,     /*!< The pointer left the panel. */
	Key,
	Cancel,   /*!< Another panel became active. */
};

/*! An event for a control. */
struct ControlEvent {
	ControlAction action{ControlAction::Hover};
	Point2D point;              /*!< In the panel's pixels. */
	OverlayModifiers modifiers;
	int clicks{1};              /*!< 2 for the second press of a double click. */
	int keySymbol{0};           /*!< As the parts take it: ASCII in upper case, or an X11 symbol. */
	double time{0};             /*!< Seconds in the layer. */
};

/*! What the host has to do after an event. */
struct ControlReply {
	bool handled{false};
	bool drags{false};   /*!< The host reports the pointer until the button is released. */
	bool redraw{false};
	Cursor cursor{Cursor::Host};
	bool operator==(const ControlReply&) const = default;
};

/*! A live control. */
class ControlSession {
public:
	using Make = std::function<std::unique_ptr<EffectControl>(UiParameters&)>;
	/*! `make` runs at the first event. It returns null for no control. */
	ControlSession(const ParamTable& params, Make make) : params_(params), make_(std::move(make)) {}
	ControlSession(const ControlSession&) = delete;
	ControlSession& operator=(const ControlSession&) = delete;

	ControlReply handle(const ControlEvent& event, ControlAccess access, const CanvasMap& map);
	/*! Draws the control. `screenPixelRatio` is the number of device pixels in a panel pixel. */
	void draw(DrawKit& kit, double time, double screenPixelRatio, ControlAccess access, const CanvasMap& map);

	UiParameters& params() noexcept { return params_; }
	/*! The control, or null before the first event. */
	EffectControl* control() noexcept { return control_.get(); }

private:
	/*! Makes the control at the first event. Returns whether there is one. */
	bool ready();
	std::optional<OverlayGeometry> geometry(const CanvasMap& map, double time) const;
	ControlReply answer(const ControlEvent& event, const Point2D& point, const OverlayGeometry& geometry);

	UiParameters params_;
	Make make_;
	std::unique_ptr<EffectControl> control_;
	bool made_{false};
	Point2D last_;        /*!< The canvas point of the last press or drag. */
	double pressClock_{0};
};

AEGRIP_NAMESPACE_END
