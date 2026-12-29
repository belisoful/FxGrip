// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/ui/ContentControl.hpp>

#include <aegrip/core/Dialogs.hpp>

#include <cmath>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

ContentControl::ContentControl(UiParameters& params, std::shared_ptr<ViewContent> content, std::function<void()> refresh) : EffectControl(params), content_(std::move(content)), refresh_(std::move(refresh))
{
	if (content_ == nullptr) {
		throw AEGripException(Error::make(ErrorCode::BadHandle, "The effect failed.", "a row has no content"));
	}
	content_->invalidate = [this] { redraw_ = true; };
}

void ContentControl::prepare(const OverlayGeometry& geometry)
{
	if (pressed_) {
		return;
	}
	content_->setSize({std::round(geometry.imageBounds.width()), std::round(geometry.imageBounds.height())});
	if (refresh_) {
		refresh_();
	}
}

bool ContentControl::takeRedraw() noexcept
{
	return std::exchange(redraw_, false);
}

bool ContentControl::openMenu(const Point2D& point)
{
	const std::vector<ViewMenuItem> rows = content_->menu(point);
	const std::shared_ptr<Dialogs> platform = rows.empty() ? nullptr : dialogs();
	if (platform == nullptr) {
		return false;
	}
	const std::optional<std::size_t> chosen = platform->menu(rows);
	if (chosen && *chosen < rows.size() && rows[*chosen].enabled && rows[*chosen].action) {
		rows[*chosen].action();
	}
	return takeRedraw();
}

bool ContentControl::penDown(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry& geometry)
{
	prepare(geometry);
	if (modifiers.isContextMenu(macConvention)) {
		return openMenu(point);
	}
	// The session's clock stands still between the two presses of a double click.
	const double now = clock ? clock() : 0;
	const bool again = clock && now - lastPress_ < doubleClickInterval;
	lastPress_ = again ? -1 : now;
	pressed_ = true;
	last_ = point;
	content_->mouseDown({point, modifiers, again ? 2 : 1});
	return takeRedraw();
}

bool ContentControl::penMotion(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry& geometry)
{
	if (pressed_) {
		last_ = point;
		content_->mouseDragged({point, modifiers, 1});
		return takeRedraw();
	}
	const bool inside = point.x >= 0 && point.y >= 0 && point.x <= geometry.imageBounds.width() && point.y <= geometry.imageBounds.height();
	if (inside) {
		content_->mouseMoved({point, modifiers, 1});
	} else if (inside_) {
		content_->mouseExited();
	}
	inside_ = inside;
	return takeRedraw();
}

bool ContentControl::penUp(const Point2D& point, OverlayModifiers modifiers, const OverlayGeometry&)
{
	if (!pressed_) {
		return false;
	}
	// The host may end a drag at a place it has not reported. A content that follows the pointer gets it first.
	if (point.x != last_.x || point.y != last_.y) {
		content_->mouseDragged({point, modifiers, 1});
	}
	content_->mouseUp({point, modifiers, 1});
	pressed_ = false;
	return takeRedraw();
}

bool ContentControl::keyDown(int keySymbol, OverlayModifiers modifiers, const OverlayGeometry& geometry)
{
	prepare(geometry);
	const bool taken = content_->keyDown(keySymbol, modifiers);
	return takeRedraw() || taken;
}

void ContentControl::draw(DrawKit& kit, const OverlayGeometry& geometry)
{
	prepare(geometry);
	content_->draw(kit);
	redraw_ = false;
}

AEGRIP_NAMESPACE_END
