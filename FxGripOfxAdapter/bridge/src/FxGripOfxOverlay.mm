// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripOfxOverlay.h"

#import "FxGripOfxEffect.h"
#import "FxPlugHost.h"

#include <InstanceActions.hpp>
#include <ofxgrip/core/Overlay.hpp>
#include <ofxgrip/core/Plist.hpp>

#include <cmath>

using namespace ofxgrip;
using bridge::CallScope;
using bridge::FxPlugHost;

namespace {

/*! The effect's values, for the parts of its overlay. */
class OverlayValues final : public OverlayParameters {
public:
	explicit OverlayValues(ImageEffect& effect) : effect_(effect) {}
	/*! Whether a part wrote a value since the last question. */
	bool takeWrites() { return std::exchange(wrote_, false); }

	bool getPoint(ParameterId id, Time time, Point2D& out) override
	{
		Value value;
		if (effect_.params().read(id, time, value)) {
			return false;
		}
		if (const Point2D* p = value.tryAs<Point2D>()) {
			out = *p;
			return true;
		}
		if (const Point3D* p = value.tryAs<Point3D>()) {
			out = {p->x, p->y};
			return true;
		}
		return false;
	}
	bool setPoint(ParameterId id, Time time, const Point2D& value) override
	{
		const ParamDeclaration* d = effect_.params().declaration(id);
		if (d != nullptr && paramDimensions(d->type) == 3) {
			Value current;
			if (effect_.params().read(id, time, current) || !current.is<Point3D>()) {
				return false;
			}
			return write(id, Value(Point3D{value.x, value.y, current.as<Point3D>().z}));
		}
		return write(id, Value(value));
	}
	bool getNumber(ParameterId id, Time time, double& out) override
	{
		const ParamDeclaration* d = effect_.params().declaration(id);
		Value value;
		if (d == nullptr || paramDimensions(d->type) != 1 || effect_.params().read(id, time, value)) {
			return false;
		}
		out = value.toDouble();
		return true;
	}
	bool setNumber(ParameterId id, Time, double value) override { return write(id, Value(value)); }
	bool getPath(ParameterId id, Time time, PathData& out) override
	{
		Value value;
		if (effect_.params().read(id, time, value)) {
			return false;
		}
		Bytes bytes;
		if (const Bytes* b = value.tryAs<Bytes>()) {
			bytes = *b;
		} else if (const std::string* text = value.tryAs<std::string>(); text == nullptr || !base64Decode(*text, bytes)) {
			return false;
		}
		if (bytes.empty()) {
			out = PathData();
			return true;
		}
		return PathData::decode(bytes, out).ok();
	}
	bool setPath(ParameterId id, Time, const PathData& value) override
	{
		const ParamDeclaration* d = effect_.params().declaration(id);
		return d != nullptr && write(id, d->type == ParamType::Blob ? Value(value.encode()) : Value(base64Encode(value.encode())));
	}

private:
	/*! Writes at the event's time, where the host makes a key only if the parameter has keys. A write with a time
	    of its own always makes one. */
	bool write(ParameterId id, Value value)
	{
		const bool written = effect_.params().write(id, std::nullopt, std::move(value)).ok();
		wrote_ = wrote_ || written;
		return written;
	}
	ImageEffect& effect_;
	bool wrote_{false};
};

/*! Draws in the canvas with FxGrip's draw kit. */
class CanvasDrawKit final : public DrawKit {
public:
	CanvasDrawKit(FxGripOfxOverlay *control, id<MTLRenderCommandEncoder> encoder, CGSize canvas, Point2D image, double scale) : control_(control), encoder_(encoder), canvas_(canvas), image_(image), scale_(scale) {}

	OverlayColor standardColor(OverlayColorRole role) override { return RecordingDrawKit().standardColor(role); }
	void setColor(const OverlayColor& color) override { color_ = simd_make_float4(color.r * color.a, color.g * color.a, color.b * color.a, color.a); }
	void setLineWidth(float width) override { width_ = std::max(1.0f, width) * scale_; }
	void setStipple(OverlayStipple pattern) override { stipple_ = pattern; }

	void lines(const std::vector<Point2D>& points) override
	{
		for (std::size_t i = 0; i + 1 < points.size(); i += 2) {
			stroke({at(points[i]), at(points[i + 1])});
		}
	}
	void lineStrip(const std::vector<Point2D>& points) override { stroke(mapped(points)); }
	void lineLoop(const std::vector<Point2D>& points) override
	{
		std::vector<CGPoint> path = mapped(points);
		if (!path.empty()) {
			path.push_back(path.front());
		}
		stroke(path);
	}
	void rectangle(const Point2D& a, const Point2D& b) override
	{
		[control_ fillCanvasQuadLL:at(a) lr:at({b.x, a.y}) ur:at(b) ul:at({a.x, b.y}) color:color_ canvasSize:canvas_ commandEncoder:encoder_];
	}
	void polygon(const std::vector<Point2D>& points) override
	{
		const std::vector<CGPoint> rim = mapped(points);
		if (rim.size() < 3) {
			return;
		}
		CGPoint center = CGPointZero;
		for (const CGPoint& p : rim) {
			center.x += p.x / static_cast<double>(rim.size());
			center.y += p.y / static_cast<double>(rim.size());
		}
		[control_ fillCanvasFanAroundCenter:center rimPoints:rim.data() count:rim.size() color:color_ canvasSize:canvas_ commandEncoder:encoder_];
	}
	void ellipse(const Point2D& a, const Point2D& b) override
	{
		constexpr int kSides = 48;
		std::vector<Point2D> rim;
		for (int i = 0; i < kSides; ++i) {
			const double t = 2.0 * 3.14159265358979323846 * i / kSides;
			rim.push_back({(a.x + b.x) / 2.0 + std::cos(t) * (b.x - a.x) / 2.0, (a.y + b.y) / 2.0 + std::sin(t) * (b.y - a.y) / 2.0});
		}
		lineLoop(rim);
	}
	void text(const std::string& utf8, const Point2D& position, OverlayTextAlign align) override
	{
		id<MTLTexture> texture = textureOf(utf8);
		if (texture == nil) {
			return;
		}
		const double w = static_cast<double>(texture.width);
		const double h = static_cast<double>(texture.height);
		CGPoint p = at(position);
		switch (align) {
		case OverlayTextAlign::CenterBottom:
		case OverlayTextAlign::CenterTop:
		case OverlayTextAlign::Center: p.x -= w / 2.0; break;
		case OverlayTextAlign::RightBottom:
		case OverlayTextAlign::RightTop: p.x -= w; break;
		default: break;
		}
		// The canvas counts its rows from the bottom, and `p` is the lower left corner of the text.
		switch (align) {
		case OverlayTextAlign::LeftTop:
		case OverlayTextAlign::CenterTop:
		case OverlayTextAlign::RightTop: p.y -= h; break;
		case OverlayTextAlign::Center: p.y -= h / 2.0; break;
		default: break;
		}
		[control_ encodeTexturedQuadLL:p lr:CGPointMake(p.x + w, p.y) ur:CGPointMake(p.x + w, p.y + h) ul:CGPointMake(p.x, p.y + h) texture:texture color:simd_make_float4(1, 1, 1, 1) canvasSize:canvas_ commandEncoder:encoder_];
	}
	Point2D textSize(const std::string& utf8) override
	{
		id<MTLTexture> texture = textureOf(utf8);
		return {static_cast<double>(texture.width), static_cast<double>(texture.height)};
	}

private:
	CGPoint at(const Point2D& p) const { return [control_ canvasPointFromObjectPoint:CGPointMake(p.x / image_.x, p.y / image_.y)]; }
	std::vector<CGPoint> mapped(const std::vector<Point2D>& points) const
	{
		std::vector<CGPoint> out;
		for (const Point2D& p : points) {
			out.push_back(at(p));
		}
		return out;
	}
	id<MTLTexture> textureOf(const std::string& utf8) const
	{
		NSString *text = [NSString stringWithUTF8String:utf8.c_str()];
		return text.length == 0 ? nil : [control_ textureForText:text fontSize:12.0 * scale_ color:color_ device:encoder_.device];
	}
	/*! One stretch of a line. FxGrip strokes lines of one pixel, so a wider one is a filled quad. */
	void segment(CGPoint a, CGPoint b)
	{
		const double length = std::hypot(b.x - a.x, b.y - a.y);
		if (length <= 0.0) {
			return;
		}
		if (width_ <= 1.0) {
			const CGPoint points[2] = {a, b};
			[control_ strokeCanvasPoints:points count:2 closed:NO color:color_ withShadow:NO canvasSize:canvas_ commandEncoder:encoder_];
			return;
		}
		const double x = -(b.y - a.y) / length * width_ / 2.0;
		const double y = (b.x - a.x) / length * width_ / 2.0;
		[control_ fillCanvasQuadLL:CGPointMake(a.x - x, a.y - y) lr:CGPointMake(b.x - x, b.y - y) ur:CGPointMake(b.x + x, b.y + y) ul:CGPointMake(a.x + x, a.y + y) color:color_ canvasSize:canvas_ commandEncoder:encoder_];
	}
	/*! The lengths of a pattern's strokes and gaps, in turn. */
	std::vector<double> pattern() const
	{
		switch (stipple_) {
		case OverlayStipple::Solid: return {};
		case OverlayStipple::Dot: return {1, 1};
		case OverlayStipple::Dash:
		case OverlayStipple::AltDash: return {4, 4};
		case OverlayStipple::DotDash: return {3, 2, 1, 2};
		}
		return {};
	}
	void stroke(const std::vector<CGPoint>& path)
	{
		const std::vector<double> lengths = pattern();
		std::size_t part = 0;
		double left = lengths.empty() ? 0.0 : lengths.front() * scale_;
		for (std::size_t i = 0; i + 1 < path.size(); ++i) {
			const CGPoint a = path[i];
			const CGPoint b = path[i + 1];
			const double length = std::hypot(b.x - a.x, b.y - a.y);
			if (lengths.empty() || length > 20000.0) {
				segment(a, b);
				continue;
			}
			const auto along = [&](double t) { return CGPointMake(a.x + (b.x - a.x) * t / length, a.y + (b.y - a.y) * t / length); };
			for (double from = 0.0; from < length;) {
				const double to = std::min(length, from + left);
				if (part % 2 == 0) {
					segment(along(from), along(to));
				}
				left -= to - from;
				from = to;
				if (left <= 1e-9) {
					part = (part + 1) % lengths.size();
					left = lengths[part] * scale_;
				}
			}
		}
	}

	FxGripOfxOverlay *control_;
	id<MTLRenderCommandEncoder> encoder_;
	CGSize canvas_;
	Point2D image_;
	double scale_;
	simd_float4 color_{1, 1, 1, 1};
	double width_{1};
	OverlayStipple stipple_{OverlayStipple::Solid};
};

OverlayModifiers modifiersOf(FxModifierKeys keys)
{
	OverlayModifiers out;
	out.set(OverlayModifier::Shift, (keys & kFxModifierKey_SHIFT) != 0);
	out.set(OverlayModifier::Control, (keys & kFxModifierKey_CONTROL) != 0);
	out.set(OverlayModifier::Alt, (keys & kFxModifierKey_OPTION) != 0);
	out.set(OverlayModifier::Command, (keys & kFxModifierKey_COMMAND) != 0);
	return out;
}

}  // namespace

@implementation FxGripOfxOverlay
{
	std::recursive_mutex _mutex;
	std::shared_ptr<FxPlugHost> _host;
	std::unique_ptr<NativeSlot::Live> _live;
	std::unique_ptr<OverlayValues> _values;
	std::unique_ptr<OverlayControl> _control;
	BOOL _made;
	BOOL _changed;
}

+ (BOOL)isRegisteredPlugIn
{
	NativeSlot *slot = FxGripOfxSlotOfClass(self);
	return slot != nullptr && slot->description().error.ok() && slot->description().effect.overlay;
}

+ (id)registeredPlugInInformation:(id<FxGripRegisteringGroups>)groupRegistrar
{
	NativeSlot *slot = FxGripOfxSlotOfClass(self);
	NSMutableDictionary *registration = [FxGripOfxRegistration(self, *slot, @"Overlay", @"FxOnScreenControl") mutableCopy];
	registration[kProPlugPlugIn_SupportedPluginsProperty] = @[ FxGripOfxPluginUUID(*slot, nil) ];
	return registration;
}

- (void)dealloc
{
	if (_host) {
		_host->close();
	}
}

- (Point2D)imageSize
{
	NSUInteger width = 0;
	NSUInteger height = 0;
	double aspect = 1.0;
	[self.apiManager.onScreenControlAPIv4 inputWidth:&width height:&height pixelAspectRatio:&aspect];
	return width > 0 && height > 0 ? Point2D{static_cast<double>(width) * (aspect > 0.0 ? aspect : 1.0), static_cast<double>(height)} : bridge::kReferenceSize;
}

- (double)scale
{
	const double scale = [self.apiManager.onScreenControlAPIv4 backingScaleFactor];
	return scale > 0.0 ? scale : 1.0;
}

- (Point2D)imagePointAt:(CGPoint)canvas size:(Point2D)size
{
	const CGPoint object = [self objectPointFromCanvasPoint:canvas];
	return {object.x * size.x, object.y * size.y};
}

/*! Gives an event the overlay and its geometry. Returns what the event answers, or NO without an overlay. */
- (BOOL)event:(CMTime)time writes:(BOOL)writes work:(BOOL (^NS_NOESCAPE)(OverlayControl& control, const OverlayGeometry& geometry))work
{
	NativeSlot *slot = FxGripOfxSlotOfClass(self.class);
	if (slot == nullptr) {
		return NO;
	}
	const std::lock_guard<std::recursive_mutex> lock(_mutex);
	BOOL answer = NO;
	bridge::guarded(slot->log(), "The overlay", [&]() -> Error {
		CallScope scope;
		if (!_made) {
			_made = YES;
			_host = std::make_shared<FxPlugHost>((id<FxGripEffectHost>)self, slot->description().plan, slot->description().clips, true, std::string(), slot->log(), nullptr);
			__weak FxGripOfxOverlay *weak = self;
			_host->imageSize = [weak] {
				FxGripOfxOverlay *control = weak;
				return control != nil ? control.imageSize : bridge::kReferenceSize;
			};
			if (Error e = slot->create(_host, _live)) {
				return e;
			}
			_values = std::make_unique<OverlayValues>(_live->effect());
			_control = InstanceActions::createOverlay(_live->effect(), *_values);
		}
		if (_control == nullptr) {
			return Error::none();
		}
		const HostInstance::PhaseScope phase(Phase::Interact);
		scope.time = time;
		scope.frameDuration = _host->frameDuration();
		scope.frame = bridge::frameOfTime(time, scope.frameDuration);
		scope.writes = writes;
		const Point2D size = self.imageSize;
		const Point2D zero = [self imagePointAt:CGPointZero size:size];
		const Point2D x = [self imagePointAt:CGPointMake(1, 0) size:size];
		const Point2D y = [self imagePointAt:CGPointMake(0, 1) size:size];
		OverlayGeometry geometry;
		geometry.imageBounds = {0, 0, size.x, size.y};
		geometry.pixelScale = {std::hypot(x.x - zero.x, x.y - zero.y), std::hypot(y.x - zero.x, y.y - zero.y)};
		geometry.screenPixelRatio = self.scale;
		geometry.time = scope.frame;
		answer = work(*_control, geometry);
		return Error::none();
	});
	return answer;
}

- (void)drawOSC:(FxImageTile *)destinationImage commandEncoder:(id<MTLRenderCommandEncoder>)commandEncoder canvasSize:(CGSize)canvasSize activePart:(NSInteger)activePart atTime:(CMTime)time
{
	[self event:time writes:NO work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		CanvasDrawKit kit(self, commandEncoder, canvasSize, {geometry.imageBounds.width(), geometry.imageBounds.height()}, geometry.screenPixelRatio);
		control.draw(kit, geometry);
		return YES;
	}];
}

- (NSInteger)hitTestObjectPoint:(CGPoint)objectPoint canvasPoint:(CGPoint)canvasPoint atTime:(CMTime)time
{
	NSInteger __block part = 0;
	[self event:time writes:NO work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		part = control.hitTest({objectPoint.x * geometry.imageBounds.x2, objectPoint.y * geometry.imageBounds.y2}, geometry);
		return YES;
	}];
	return part;
}

- (void)mouseDownAtPositionX:(double)x positionY:(double)y activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	_changed = NO;
	*forceUpdate = [self event:time writes:YES work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		const BOOL changed = control.penDown([self imagePointAt:CGPointMake(x, y) size:{geometry.imageBounds.x2, geometry.imageBounds.y2}], modifiersOf(modifiers), geometry);
		self->_changed = self->_values->takeWrites();
		return changed;
	}];
}

- (void)mouseDraggedAtPositionX:(double)x positionY:(double)y activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self event:time writes:YES work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		const BOOL changed = control.penMotion([self imagePointAt:CGPointMake(x, y) size:{geometry.imageBounds.x2, geometry.imageBounds.y2}], modifiersOf(modifiers), geometry);
		self->_changed = self->_values->takeWrites() || self->_changed;
		return changed;
	}];
}

- (void)mouseUpAtPositionX:(double)x positionY:(double)y activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self event:time writes:YES work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		const BOOL changed = control.penUp([self imagePointAt:CGPointMake(x, y) size:{geometry.imageBounds.x2, geometry.imageBounds.y2}], modifiersOf(modifiers), geometry);
		[self flush];
		return changed;
	}];
}

/*! Lets the effect save its state after a gesture that changed something. */
- (void)flush
{
	if (_values->takeWrites() || _changed) {
		_changed = NO;
		if (const Error error = InstanceActions::flush(_live->effect())) {
			FxGripOfxSlotOfClass(self.class)->log().warning("The effect did not save what a gesture changed: " + error.describe());
		}
	}
}

- (void)mouseMovedAtPositionX:(double)x positionY:(double)y activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	[super mouseMovedAtPositionX:x positionY:y activePart:activePart modifiers:modifiers forceUpdate:forceUpdate atTime:time];
	*forceUpdate = [self event:time writes:YES work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		return (BOOL)control.penMotion([self imagePointAt:CGPointMake(x, y) size:{geometry.imageBounds.x2, geometry.imageBounds.y2}], modifiersOf(modifiers), geometry);
	}];
}

- (void)keyDownAtPositionX:(double)x positionY:(double)y keyPressed:(unsigned short)key modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate didHandle:(BOOL *)didHandle atTime:(CMTime)time
{
	const BOOL handled = [self event:time writes:YES work:^(OverlayControl& control, const OverlayGeometry& geometry) {
		const BOOL changed = control.keyDown(key, modifiersOf(modifiers), geometry);
		[self flush];
		return changed;
	}];
	*forceUpdate = handled;
	*didHandle = handled;
}

@end
