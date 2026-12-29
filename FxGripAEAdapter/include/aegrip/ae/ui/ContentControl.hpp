// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ContentControl.hpp
	@brief A parameter's row that shows a view content: an editor, or a content of the author's.

	Introduced in AEGrip 0.1.0. The editors of the tools (`GradientEditor`, `CurveSetEditor`, and others)
	are contents, which a window shows as well. In a row they get the events of the host, so what they
	report goes straight into the parameter, and the host can undo it.

	- The content has the size of the row.
	- `refresh` runs before the content draws or takes a press. It shows the parameter's current value, which
	  an undo, a keyframe, or the current time can have changed. It does not run during a drag.
	- A Control-click on macOS opens the content's menu. Adobe's hosts report no such click on Windows.
*/
#pragma once

#include <aegrip/ae/ui/EffectControl.hpp>
#include <aegrip/core/ViewContent.hpp>

#include <functional>
#include <memory>

AEGRIP_NAMESPACE_BEGIN

/*! The control. */
class ContentControl : public EffectControl {
public:
	ContentControl(UiParameters& params, std::shared_ptr<ViewContent> content, std::function<void()> refresh = {});

	ViewContent& content() noexcept { return *content_; }

	bool penDown(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry& geometry) override;
	bool penMotion(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry& geometry) override;
	bool penUp(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry& geometry) override;
	bool keyDown(int keySymbol, OverlayModifiers modifiers, const OverlayGeometry& geometry) override;
	void draw(DrawKit& kit, const OverlayGeometry& geometry) override;
	bool dragging() const noexcept override { return pressed_; }

private:
	/*! Gives the content the row's size and the parameter's value. */
	void prepare(const OverlayGeometry& geometry);
	bool openMenu(const Point2D& point);
	/*! Whether the content asked to be drawn again since the last call. */
	bool takeRedraw() noexcept;

	std::shared_ptr<ViewContent> content_;
	std::function<void()> refresh_;
	bool pressed_{false};
	bool inside_{false};
	bool redraw_{false};
	double lastPress_{-1};
	/*! Where the last press or motion was. */
	Point2D last_{};
};

AEGRIP_NAMESPACE_END
