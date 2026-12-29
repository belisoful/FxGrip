// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "Controls.hpp"

#include "Module.hpp"

#include <algorithm>
#include <array>
#include <cmath>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

constexpr CGFloat kTextSize = 9.5;

OverlayColor colorOf(NSColor* color)
{
	NSColor* rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	return rgb == nil ? OverlayColor{} : OverlayColor{static_cast<float>(rgb.redComponent), static_cast<float>(rgb.greenComponent), static_cast<float>(rgb.blueComponent), static_cast<float>(rgb.alphaComponent)};
}

CGRect spanning(const Point2D& a, const Point2D& b) noexcept
{
	return CGRectStandardize(CGRectMake(a.x, a.y, b.x - a.x, b.y - a.y));
}

}  // namespace

ContextDrawKit::ContextDrawKit(CGContextRef context, CGAffineTransform toContext, double pixels)
: context_(context), toContext_(toContext), pixels_(pixels), color_(NSColor.whiteColor), former_(NSGraphicsContext.currentContext)
{
	CGContextSaveGState(context_);
	CGContextSetLineJoin(context_, kCGLineJoinRound);
	// Text goes through AppKit's context.
	NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context_ flipped:NO];
	setLineWidth(1);
}

ContextDrawKit::~ContextDrawKit()
{
	NSGraphicsContext.currentContext = former_;
	CGContextRestoreGState(context_);
}

CGPoint ContextDrawKit::at(const Point2D& point) const noexcept
{
	return CGPointApplyAffineTransform(CGPointMake(point.x, point.y), toContext_);
}

void ContextDrawKit::trace(const std::vector<Point2D>& points, bool closed)
{
	std::vector<CGPoint> placed;
	for (const Point2D& point : points) {
		placed.push_back(at(point));
	}
	CGContextAddLines(context_, placed.data(), placed.size());
	if (closed && !placed.empty()) {
		CGContextClosePath(context_);
	}
}

OverlayColor ContextDrawKit::standardColor(OverlayColorRole role)
{
	switch (role) {
	case OverlayColorRole::Background:
		return colorOf(NSColor.windowBackgroundColor);
	case OverlayColorRole::Active:
	case OverlayColorRole::Selected:
		return colorOf(NSColor.controlAccentColor);
	case OverlayColorRole::Deselected:
		return colorOf(NSColor.secondaryLabelColor);
	case OverlayColorRole::MarqueeForeground:
		return {1, 1, 1, 1};
	case OverlayColorRole::MarqueeBackground:
		return {0, 0, 0, 0.5F};
	case OverlayColorRole::Text:
		return colorOf(NSColor.labelColor);
	}
	return {};
}

void ContextDrawKit::setColor(const OverlayColor& color)
{
	color_ = [NSColor colorWithSRGBRed:static_cast<CGFloat>(color.r) green:static_cast<CGFloat>(color.g) blue:static_cast<CGFloat>(color.b) alpha:static_cast<CGFloat>(color.a)];
	CGContextSetFillColorWithColor(context_, color_.CGColor);
	CGContextSetStrokeColorWithColor(context_, color_.CGColor);
}

void ContextDrawKit::setLineWidth(float width)
{
	CGContextSetLineWidth(context_, (width > 0 ? static_cast<double>(width) : 1) * pixels_);
}

void ContextDrawKit::setStipple(OverlayStipple pattern)
{
	std::vector<CGFloat> lengths;
	switch (pattern) {
	case OverlayStipple::Solid:
		break;
	case OverlayStipple::Dot:
		lengths = {2, 2};
		break;
	case OverlayStipple::Dash:
		lengths = {4, 4};
		break;
	case OverlayStipple::AltDash:
		lengths = {8, 4};
		break;
	case OverlayStipple::DotDash:
		lengths = {2, 2, 6, 2};
		break;
	}
	for (CGFloat& length : lengths) {
		length *= pixels_;
	}
	CGContextSetLineDash(context_, 0, lengths.empty() ? nullptr : lengths.data(), lengths.size());
}

void ContextDrawKit::lines(const std::vector<Point2D>& points)
{
	for (std::size_t i = 0; i + 1 < points.size(); i += 2) {
		trace({points[i], points[i + 1]}, false);
	}
	CGContextStrokePath(context_);
}

void ContextDrawKit::lineStrip(const std::vector<Point2D>& points)
{
	trace(points, false);
	CGContextStrokePath(context_);
}

void ContextDrawKit::lineLoop(const std::vector<Point2D>& points)
{
	trace(points, true);
	CGContextStrokePath(context_);
}

void ContextDrawKit::rectangle(const Point2D& a, const Point2D& b)
{
	polygon({a, {b.x, a.y}, b, {a.x, b.y}});
}

void ContextDrawKit::polygon(const std::vector<Point2D>& points)
{
	trace(points, true);
	CGContextFillPath(context_);
}

void ContextDrawKit::ellipse(const Point2D& a, const Point2D& b)
{
	CGPathRef path = CGPathCreateWithEllipseInRect(spanning(a, b), &toContext_);
	CGContextAddPath(context_, path);
	CGContextStrokePath(context_);
	CGPathRelease(path);
}

NSAttributedString* ContextDrawKit::styled(const std::string& utf8) const
{
	return [[NSAttributedString alloc] initWithString:toNSString(utf8) attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:kTextSize * pixels_], NSForegroundColorAttributeName : color_}];
}

void ContextDrawKit::text(const std::string& utf8, const Point2D& position, OverlayTextAlign align)
{
	NSAttributedString* string = styled(utf8);
	const NSSize size = string.size;
	NSPoint origin = at(position);
	const bool isCentered = align == OverlayTextAlign::CenterBottom || align == OverlayTextAlign::CenterTop || align == OverlayTextAlign::Center;
	const bool isRight = align == OverlayTextAlign::RightBottom || align == OverlayTextAlign::RightTop;
	const bool isBelow = align == OverlayTextAlign::LeftTop || align == OverlayTextAlign::CenterTop || align == OverlayTextAlign::RightTop;
	origin.x -= isCentered ? size.width / 2 : isRight ? size.width : 0;
	origin.y -= isBelow ? size.height : align == OverlayTextAlign::Center ? size.height / 2 : 0;
	[string drawAtPoint:origin];
}

Point2D ContextDrawKit::textSize(const std::string& utf8)
{
	const NSSize size = styled(utf8).size;
	const double across = std::hypot(toContext_.a, toContext_.b);
	const double along = std::hypot(toContext_.c, toContext_.d);
	return {across > 0 ? size.width / across : 0, along > 0 ? size.height / along : 0};
}

void ContextDrawKit::image(const ImageView& image, const Point2D& a, const Point2D& b)
{
	if (!image.valid() || image.desc.components != Components::RGBA || image.desc.depth != BitDepth::UInt8 || image.rowBytes <= 0) {
		logOnce("A control draws an image that is not RGBA with 8 bits, and it is left out.");
		return;
	}
	const auto width = static_cast<std::size_t>(image.desc.bounds.width());
	const auto height = static_cast<std::size_t>(image.desc.bounds.height());
	const auto rowBytes = static_cast<std::size_t>(image.rowBytes);
	NSData* bytes = [NSData dataWithBytes:image.data length:rowBytes * (height - 1) + width * 4];
	CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGImageRef drawn = CGImageCreate(width, height, 8, 32, rowBytes, space, static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast), provider, nullptr, true, kCGRenderingIntentDefault);
	// The first row is the bottom one, and CGContextDrawImage puts it at the top.
	const CGRect rect = spanning(a, b);
	CGContextSaveGState(context_);
	CGContextConcatCTM(context_, toContext_);
	CGContextTranslateCTM(context_, 0, CGRectGetMinY(rect) + CGRectGetMaxY(rect));
	CGContextScaleCTM(context_, 1, -1);
	CGContextDrawImage(context_, rect, drawn);
	CGContextRestoreGState(context_);
	CGImageRelease(drawn);
	CGColorSpaceRelease(space);
	CGDataProviderRelease(provider);
}

OverlayModifiers modifiersOf(NSEventModifierFlags flags) noexcept
{
	OverlayModifiers modifiers;
	modifiers.set(OverlayModifier::Shift, (flags & NSEventModifierFlagShift) != 0);
	modifiers.set(OverlayModifier::Control, (flags & NSEventModifierFlagControl) != 0);
	modifiers.set(OverlayModifier::Alt, (flags & NSEventModifierFlagOption) != 0);
	modifiers.set(OverlayModifier::Command, (flags & NSEventModifierFlagCommand) != 0);
	return modifiers;
}

int keySymbolOf(unichar character) noexcept
{
	static constexpr std::array<std::pair<unichar, int>, 17> kSymbols{{
		{0x7F, 0xFF08}, {0x08, 0xFF08}, {NSDeleteFunctionKey, 0xFFFF}, {0x1B, 0xFF1B}, {0x0D, 0xFF0D}, {0x03, 0xFF0D}, {0x09, 0xFF09}, {0x19, 0xFF09},
		{NSLeftArrowFunctionKey, 0xFF51}, {NSUpArrowFunctionKey, 0xFF52}, {NSRightArrowFunctionKey, 0xFF53}, {NSDownArrowFunctionKey, 0xFF54},
		{NSHomeFunctionKey, 0xFF50}, {NSPageUpFunctionKey, 0xFF55}, {NSPageDownFunctionKey, 0xFF56}, {NSEndFunctionKey, 0xFF57}, {NSF1FunctionKey, 0xFFBE},
	}};
	const auto found = std::find_if(kSymbols.begin(), kSymbols.end(), [character](const auto& entry) { return entry.first == character; });
	if (found != kSymbols.end()) {
		return found->second;
	}
	return character >= 'a' && character <= 'z' ? character - 'a' + 'A' : character;
}

NSCursor* cursorOf(Cursor cursor)
{
	switch (cursor) {
	case Cursor::Host:
	case Cursor::Count:
		return nil;
	case Cursor::Finger:
		return NSCursor.pointingHandCursor;
	case Cursor::Hand:
		return NSCursor.openHandCursor;
	case Cursor::ResizeHorizontal:
		return NSCursor.resizeLeftRightCursor;
	case Cursor::ResizeVertical:
		return NSCursor.resizeUpDownCursor;
	// The system has no public eyedropper or pen.
	case Cursor::Crosshairs:
	case Cursor::Eyedropper:
	case Cursor::Pen:
	case Cursor::PenAdd:
	case Cursor::PenDelete:
		return NSCursor.crosshairCursor;
	case Cursor::Arrow:
	case Cursor::Rotate:
		return NSCursor.arrowCursor;
	}
	return nil;
}

ControlAccess accessTo(const std::shared_ptr<const EffectDeclaration>& declaration, EditHost& host, Instance& instance, ControlPanel panel, bool writable)
{
	ControlAccess access;
	access.host = &host;
	access.instance = [&instance]() -> Instance& { return instance; };
	access.renamed = [declaration, &instance](const std::string& former) { declaration->sequenceRenamed(former, instance); };
	access.writes = [declaration, &host](ParameterId id) {
		ParamWriter writer(declaration->params(), host);
		return declaration->controlWrites(id, writer);
	};
	access.panel = panel;
	access.pixelAspect = host.pixelAspect();
	access.writable = writable;
	return access;
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
