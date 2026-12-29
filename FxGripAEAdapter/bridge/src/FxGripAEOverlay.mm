// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripAEOverlay.h"

#include "Controls.hpp"
#include "Module.hpp"

#include <cmath>
#include <mutex>

using namespace aegrip;
using namespace aegrip::fxplug;

namespace {

/*! The layer in the viewer. The control's canvas is the image with y up, and a panel counts down. */
class ImageMap final : public CanvasMap {
public:
	ImageMap(FxGripAEOverlay *overlay, CGSize size) : overlay_(overlay), size_(size) {}
	RectD bounds() const override { return {0, 0, size_.width, size_.height}; }
	Point2D toPanel(const Point2D &canvas) const override
	{
		const CGPoint point = [overlay_ canvasPointFromObjectPoint:CGPointMake(canvas.x / size_.width, canvas.y / size_.height)];
		return {point.x, -point.y};
	}
	std::optional<Point2D> toCanvas(const Point2D &panel) const override
	{
		const CGPoint point = [overlay_ objectPointFromCanvasPoint:CGPointMake(panel.x, -panel.y)];
		if (!std::isfinite(point.x) || !std::isfinite(point.y)) {
			return std::nullopt;
		}
		return Point2D{point.x * size_.width, point.y * size_.height};
	}
	/*! From the control's canvas to the pixels of the viewer, y up. */
	CGAffineTransform toViewer() const
	{
		const Point2D origin = toPanel({0, 0});
		const Point2D right = toPanel({size_.width, 0});
		const Point2D above = toPanel({0, size_.height});
		return CGAffineTransformMake((right.x - origin.x) / size_.width, -(right.y - origin.y) / size_.width, (above.x - origin.x) / size_.height, -(above.y - origin.y) / size_.height, origin.x, -origin.y);
	}

private:
	FxGripAEOverlay *__unsafe_unretained overlay_;
	CGSize size_;
};

constexpr double kDoubleClickPixels = 4;

}  // namespace

@implementation FxGripAEOverlay {
	Module *_module;
	/*! Held by an event and by a drawing. A drawing that comes during an event shows the last picture. */
	std::recursive_mutex _lock;
	std::unique_ptr<ControlSession> _session;
	std::mutex _pictureLock;
	NSData *_picture;
	CGSize _pictureSize;
	NSTimeInterval _lastPress;
	CGPoint _lastPressPoint;
}

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		_module = moduleOf(self.class);
	}
	return self;
}

- (NSSet<Class> *)classesForCustomParameterID:(UInt32)parameterID
{
	const auto declaration = _module == nullptr ? nullptr : _module->declaration();
	NSSet<Class> *classes = declaration == nullptr ? nil : [FxGripAEEffect valueClassesOfParameter:parameterID module:_module];
	return classes ?: [super classesForCustomParameterID:parameterID];
}

/*! Runs a hook with the control, or logs why there is none. */
- (void)withSessionAtTime:(CMTime)time writable:(bool)writable work:(const std::function<void(ControlSession &session, ControlAccess access, const ImageMap &map, double seconds)> &)work
{
	const auto declaration = _module == nullptr ? nullptr : _module->declaration();
	if (declaration == nullptr) {
		return;
	}
	NSObject<NSSecureCoding, NSCopying> *data = nil;
	[self.apiManager.paramGetAPIv6 getCustomParameterValue:&data fromParameter:kParameterDataId atTime:kCMTimeZero];
	const Bytes stored = [FxGripAEEffect storedInstanceInParameterData:data];
	const std::string identifier = Instance::restore(stored, declaration->descriptor().sequenceType).id();
	FxGripAEEffect *effect = [FxGripAEEffect effectWithInstanceIdentifier:identifier];
	if (effect == nil) {
		logOnce(declaration->descriptor().name + ": the control in the viewer finds no applied effect in this process, so it does not show.");
		return;
	}
	NSUInteger width = 0;
	NSUInteger height = 0;
	double pixelAspect = 1;
	[self.apiManager.onScreenControlAPIv4 objectWidth:&width height:&height pixelAspectRatio:&pixelAspect];
	[effect noteViewerSize:CGSizeMake(static_cast<double>(width) * pixelAspect, static_cast<double>(height)) pixelAspect:pixelAspect];
	const ImageMap map(self, effect.layerImageSize);
	if (_session == nullptr) {
		const Effect *made = &declaration->effect();
		_session = std::make_unique<ControlSession>(declaration->params(), [made](UiParameters &params) { return made->createOverlay(params); });
	}
	[effect runCommand:Command::Event apis:self.apiManager atTime:time hook:[&](EditHost &host, Instance &instance) {
		work(*self->_session, accessTo(declaration, host, instance, ControlPanel::Composition, writable), map, host.currentTime().seconds());
		return Error::none();
	}];
	if (writable) {
		[effect controlDidWrite];
	}
}

- (ControlReply)handleAction:(ControlAction)action atPoint:(CGPoint)point modifiers:(FxModifierKeys)modifiers key:(int)keySymbol atTime:(CMTime)time
{
	const std::lock_guard lock(_lock);
	ControlEvent event;
	event.action = action;
	event.point = {point.x, -point.y};
	event.keySymbol = keySymbol;
	NSEventModifierFlags flags = 0;
	flags |= (modifiers & kFxModifierKey_SHIFT) != 0 ? NSEventModifierFlagShift : 0;
	flags |= (modifiers & kFxModifierKey_CONTROL) != 0 ? NSEventModifierFlagControl : 0;
	flags |= (modifiers & kFxModifierKey_OPTION) != 0 ? NSEventModifierFlagOption : 0;
	flags |= (modifiers & kFxModifierKey_COMMAND) != 0 ? NSEventModifierFlagCommand : 0;
	event.modifiers = modifiersOf(flags);
	if (action == ControlAction::Press) {
		const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
		const bool isDouble = now - _lastPress <= NSEvent.doubleClickInterval && std::hypot(point.x - _lastPressPoint.x, point.y - _lastPressPoint.y) <= kDoubleClickPixels;
		event.clicks = isDouble ? 2 : 1;
		_lastPress = isDouble ? 0 : now;
		_lastPressPoint = point;
	}
	ControlReply reply;
	const bool isWritable = action != ControlAction::Hover && action != ControlAction::Exit;
	[self withSessionAtTime:time writable:isWritable work:[&](ControlSession &session, ControlAccess access, const ImageMap &map, double seconds) {
		event.time = seconds;
		reply = session.handle(event, std::move(access), map);
	}];
	return reply;
}

- (NSInteger)hitTestObjectPoint:(CGPoint)objectPoint canvasPoint:(CGPoint)canvasPoint atTime:(CMTime)time
{
	return [self handleAction:ControlAction::Hover atPoint:canvasPoint modifiers:0 key:0 atTime:time].handled ? 1 : 0;
}

- (void)mouseDownAtPositionX:(double)mousePositionX positionY:(double)mousePositionY activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self handleAction:ControlAction::Press atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:0 atTime:time].redraw;
}

- (void)mouseDraggedAtPositionX:(double)mousePositionX positionY:(double)mousePositionY activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self handleAction:ControlAction::Drag atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:0 atTime:time].redraw;
}

- (void)mouseUpAtPositionX:(double)mousePositionX positionY:(double)mousePositionY activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self handleAction:ControlAction::Release atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:0 atTime:time].redraw;
}

- (void)mouseMovedAtPositionX:(double)mousePositionX positionY:(double)mousePositionY activePart:(NSInteger)activePart modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	const ControlReply reply = [self handleAction:ControlAction::Hover atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:0 atTime:time];
	NSCursor *cursor = cursorOf(reply.cursor);
	[self.apiManager.onScreenControlAPIv4 setCursor:cursor != nil ? cursor : NSCursor.arrowCursor];
	*forceUpdate = reply.redraw;
}

- (void)mouseExitedAtPositionX:(double)mousePositionX positionY:(double)mousePositionY modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate atTime:(CMTime)time
{
	*forceUpdate = [self handleAction:ControlAction::Exit atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:0 atTime:time].redraw;
}

- (void)keyDownAtPositionX:(double)mousePositionX positionY:(double)mousePositionY keyPressed:(unsigned short)asciiKey modifiers:(FxModifierKeys)modifiers forceUpdate:(BOOL *)forceUpdate didHandle:(BOOL *)didHandle atTime:(CMTime)time
{
	const ControlReply reply = [self handleAction:ControlAction::Key atPoint:CGPointMake(mousePositionX, mousePositionY) modifiers:modifiers key:keySymbolOf(asciiKey) atTime:time];
	*forceUpdate = reply.redraw;
	*didHandle = reply.handled;
}

/*! Draws the control, or keeps the last picture while an event runs. */
- (void)drawPictureOfSize:(CGSize)size atTime:(CMTime)time
{
	const std::unique_lock lock(_lock, std::try_to_lock);
	if (!lock.owns_lock()) {
		return;
	}
	const auto width = static_cast<std::size_t>(size.width);
	const auto height = static_cast<std::size_t>(size.height);
	NSMutableData *bytes = [NSMutableData dataWithLength:width * height * 4];
	CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
	CGContextRef context = CGBitmapContextCreate(bytes.mutableBytes, width, height, 8, width * 4, space, static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedFirst) | static_cast<CGBitmapInfo>(kCGBitmapByteOrder32Little));
	const double factor = self.apiManager.onScreenControlAPIv4.backingScaleFactor;
	const double pixels = factor > 0 ? factor : 1;
	[self withSessionAtTime:time writable:false work:[&](ControlSession &session, ControlAccess access, const ImageMap &map, double seconds) {
		ContextDrawKit kit(context, map.toViewer(), pixels);
		session.draw(kit, seconds, pixels, std::move(access), map);
	}];
	CGContextRelease(context);
	CGColorSpaceRelease(space);
	const std::lock_guard picture(_pictureLock);
	_picture = bytes;
	_pictureSize = CGSizeMake(static_cast<double>(width), static_cast<double>(height));
}

- (void)drawOSC:(FxImageTile *)destinationImage commandEncoder:(id<MTLRenderCommandEncoder>)commandEncoder canvasSize:(CGSize)canvasSize activePart:(NSInteger)activePart atTime:(CMTime)time
{
	if (canvasSize.width < 1 || canvasSize.height < 1) {
		return;
	}
	[self drawPictureOfSize:canvasSize atTime:time];
	NSData *picture = nil;
	CGSize size = CGSizeZero;
	{
		const std::lock_guard lock(_pictureLock);
		picture = _picture;
		size = _pictureSize;
	}
	if (picture == nil) {
		return;
	}
	const auto width = static_cast<NSUInteger>(size.width);
	const auto height = static_cast<NSUInteger>(size.height);
	id<MTLTexture> texture = [commandEncoder.device newTextureWithDescriptor:[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:width height:height mipmapped:NO]];
	[texture replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0 withBytes:picture.bytes bytesPerRow:width * 4];
	[self encodeTexturedQuadLL:CGPointZero
							lr:CGPointMake(canvasSize.width, 0)
							ur:CGPointMake(canvasSize.width, canvasSize.height)
							ul:CGPointMake(0, canvasSize.height)
					   texture:texture
						 color:simd_make_float4(1, 1, 1, 1)
					canvasSize:canvasSize
				commandEncoder:commandEncoder];
}

@end
