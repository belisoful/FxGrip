// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Controls.hpp
	@brief What the control in the panel and the control in the viewer share: drawing, keys and access to the
	effect.
*/
#pragma once

#import "FxGripAEEffect.h"

#import <AppKit/AppKit.h>

#include <aegrip/ae/ui/ControlSession.hpp>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! Draws a control into a Core Graphics context. Points are in the control's canvas, and a line, a dash and a
    letter keep their size in pixels of the screen. */
class ContextDrawKit final : public DrawKit {
public:
	/*! `toContext` leads from the canvas to the context, whose y goes up. `pixels` is the size of a point of
	    the screen in the context. */
	ContextDrawKit(CGContextRef _Nonnull context, CGAffineTransform toContext, double pixels);
	~ContextDrawKit() override;
	ContextDrawKit(const ContextDrawKit&) = delete;
	ContextDrawKit& operator=(const ContextDrawKit&) = delete;

	OverlayColor standardColor(OverlayColorRole role) override;
	void setColor(const OverlayColor& color) override;
	void setLineWidth(float width) override;
	void setStipple(OverlayStipple pattern) override;
	void lines(const std::vector<Point2D>& points) override;
	void lineStrip(const std::vector<Point2D>& points) override;
	void lineLoop(const std::vector<Point2D>& points) override;
	void rectangle(const Point2D& a, const Point2D& b) override;
	void polygon(const std::vector<Point2D>& points) override;
	void ellipse(const Point2D& a, const Point2D& b) override;
	void text(const std::string& utf8, const Point2D& position, OverlayTextAlign align) override;
	Point2D textSize(const std::string& utf8) override;
	void image(const ImageView& image, const Point2D& a, const Point2D& b) override;

private:
	CGPoint at(const Point2D& point) const noexcept;
	void trace(const std::vector<Point2D>& points, bool closed);
	NSAttributedString* _Nonnull styled(const std::string& utf8) const;

	CGContextRef _Nonnull context_;
	CGAffineTransform toContext_;
	double pixels_;
	NSColor* _Nonnull color_;
	NSGraphicsContext* _Nullable former_;
};

OverlayModifiers modifiersOf(NSEventModifierFlags flags) noexcept;
/*! A character of an event as the controls take it: ASCII in upper case, or an X11 symbol. */
int keySymbolOf(unichar character) noexcept;
/*! Null for the host's own cursor. */
NSCursor* _Nullable cursorOf(Cursor cursor);

/*! What a control may do with the applied effect during a hook. The result lives as long as the hook. */
ControlAccess accessTo(const std::shared_ptr<const EffectDeclaration>& declaration, EditHost& host, Instance& instance, ControlPanel panel, bool writable);

}  // namespace fxplug

AEGRIP_NAMESPACE_END
