// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "../FxGripAEAdapter/bridge/src/Controls.hpp"

using namespace aegrip;

namespace {

/*! A context whose pixels a test reads with y up. */
class Canvas {
public:
	Canvas(int width, int height) : width_(width), height_(height), bytes_(static_cast<std::size_t>(width * height * 4))
	{
		CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
		context_ = CGBitmapContextCreate(bytes_.data(), static_cast<std::size_t>(width), static_cast<std::size_t>(height), 8, static_cast<std::size_t>(width * 4), space, static_cast<CGBitmapInfo>(kCGImageAlphaPremultipliedLast));
		CGColorSpaceRelease(space);
		CGContextSetShouldAntialias(context_, false);
	}
	~Canvas() { CGContextRelease(context_); }
	Canvas(const Canvas &) = delete;
	Canvas &operator=(const Canvas &) = delete;
	CGContextRef context() const { return context_; }
	simd_float4 at(int x, int y) const
	{
		const std::uint8_t *pixel = bytes_.data() + ((height_ - 1 - y) * width_ + x) * 4;
		return simd_make_float4(pixel[0], pixel[1], pixel[2], pixel[3]) / 255;
	}
	int painted() const
	{
		int count = 0;
		for (std::size_t i = 3; i < bytes_.size(); i += 4) {
			count += bytes_[i] != 0 ? 1 : 0;
		}
		return count;
	}

private:
	int width_;
	int height_;
	std::vector<std::uint8_t> bytes_;
	CGContextRef context_;
};

/*! Where a view of the panel lies on no screen. */
NSWindow *panelWith(NSView *view)
{
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 400, 300) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
	window.releasedWhenClosed = NO;
	[view setFrameOrigin:NSMakePoint(20, 30)];
	[window.contentView addSubview:view];
	return window;
}

NSEvent *mouse(NSView *view, NSEventType type, NSPoint point)
{
	return [NSEvent mouseEventWithType:type location:[view convertPoint:point toView:nil] modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
}

/*! The view's picture at a point. */
NSColor *shown(NSView *view, NSPoint point)
{
	const NSInteger width = static_cast<NSInteger>(view.bounds.size.width);
	const NSInteger height = static_cast<NSInteger>(view.bounds.size.height);
	NSBitmapImageRep *raw = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
	NSBitmapImageRep *picture = [raw bitmapImageRepByRetaggingWithColorSpace:NSColorSpace.sRGBColorSpace];
	[view displayRectIgnoringOpacity:view.bounds inContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:picture]];
	return [picture colorAtX:static_cast<NSInteger>(point.x) y:height - 1 - static_cast<NSInteger>(point.y)];
}

}  // namespace

#define AEAssertColor(color, r, g, b)                                  \
	do {                                                                \
		NSColor *aeColor = (color);                                      \
		XCTAssertEqualWithAccuracy(aeColor.redComponent, r, 0.03);       \
		XCTAssertEqualWithAccuracy(aeColor.greenComponent, g, 0.03);     \
		XCTAssertEqualWithAccuracy(aeColor.blueComponent, b, 0.03);      \
	} while (false)

@interface ControlTests : XCTestCase
@end

@implementation ControlTests {
	AETestHost *_host;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_host.painter = ^(simd_float4 *pixel, NSInteger, NSInteger) { *pixel = simd_make_float4(0, 0, 0, 1); };
}

#pragma mark Drawing

- (void)testTheKitDrawsWhereItIsTold
{
	Canvas canvas(40, 30);
	{
		// The control's canvas is twice as fine as the context and starts at (4, 2).
		fxplug::ContextDrawKit kit(canvas.context(), CGAffineTransformMake(0.5, 0, 0, 0.5, 4, 2), 1);
		kit.setColor({1, 0, 0, 1});
		kit.rectangle({0, 0}, {10, 20});
		kit.setColor({0, 1, 0, 1});
		kit.polygon({{40, 0}, {60, 0}, {60, 20}, {40, 20}});
	}
	AEAssertPixel(canvas.at(4, 2), simd_make_float4(1, 0, 0, 1), 0.01);
	AEAssertPixel(canvas.at(8, 11), simd_make_float4(1, 0, 0, 1), 0.01);
	AEAssertPixel(canvas.at(24, 5), simd_make_float4(0, 1, 0, 1), 0.01);
	XCTAssertEqual(canvas.painted(), 5 * 10 + 10 * 10);
}

- (void)testAnImageShowsItsFirstRowAtTheBottom
{
	const std::array<std::uint8_t, 16> bytes{255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255};
	ImageDesc desc;
	desc.bounds = {0, 0, 2, 2};
	desc.components = Components::RGBA;
	desc.depth = BitDepth::UInt8;
	Canvas canvas(20, 20);
	{
		fxplug::ContextDrawKit kit(canvas.context(), CGAffineTransformIdentity, 1);
		ImageView image;
		image.desc = desc;
		image.data = const_cast<std::uint8_t *>(bytes.data());
		image.rowBytes = 8;
		kit.image(image, {2, 4}, {18, 16});
	}
	AEAssertPixel(canvas.at(3, 5), simd_make_float4(1, 0, 0, 1), 0.02);
	AEAssertPixel(canvas.at(16, 5), simd_make_float4(0, 1, 0, 1), 0.02);
	AEAssertPixel(canvas.at(3, 14), simd_make_float4(0, 0, 1, 1), 0.02);
	AEAssertPixel(canvas.at(16, 14), simd_make_float4(1, 1, 1, 1), 0.02);
	AEAssertPixel(canvas.at(1, 1), simd_make_float4(0, 0, 0, 0), 0);
}

- (void)testTextLiesOnTheStatedSide
{
	const auto rowsAbove = [](OverlayTextAlign align) {
		Canvas canvas(60, 40);
		{
			fxplug::ContextDrawKit kit(canvas.context(), CGAffineTransformIdentity, 1);
			kit.setColor({1, 1, 1, 1});
			kit.text("HHH", {30, 20}, align);
			const Point2D size = kit.textSize("HHH");
			XCTAssertGreaterThan(size.x, 10);
			XCTAssertGreaterThan(size.y, 8);
		}
		int above = 0;
		for (int y = 20; y < 40; ++y) {
			for (int x = 0; x < 60; ++x) {
				above += canvas.at(x, y).w > 0 ? 1 : 0;
			}
		}
		XCTAssertGreaterThan(canvas.painted(), 10);
		return static_cast<double>(above) / canvas.painted();
	};
	XCTAssertEqual(rowsAbove(OverlayTextAlign::LeftBottom), 1);
	XCTAssertEqual(rowsAbove(OverlayTextAlign::RightTop), 0);
}

#pragma mark Rows of the panel

- (void)testColorBoxPicksWhereTheUserDrags
{
	FxGripTileableEffect *effect = [_host addEffect:@"Color Box (AEGrip)"];
	NSView *view = [effect createViewForParameterID:1];
	XCTAssertTrue(NSEqualSizes(view.frame.size, NSMakeSize(150, 150)));
	NSWindow *panel = panelWith(view);
	XCTAssertNotNil(panel);
	[view mouseDown:mouse(view, NSEventTypeLeftMouseDown, NSMakePoint(10, 10))];
	[view mouseDragged:mouse(view, NSEventTypeLeftMouseDragged, NSMakePoint(30, 45))];
	[view mouseUp:mouse(view, NSEventTypeLeftMouseUp, NSMakePoint(30, 45))];
	// Red grows to the right, blue downward: (0.2, 0.9, 0.7), and the picture is black.
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	AEAssertPixel([out pixelAtX:1 y:1], simd_make_float4(0.1F, 0.45F, 0.35F, 1), 1e-3);
	AEAssertColor(shown(view, NSMakePoint(120, 100)), 0.2, 0.9, 0.7);
	// The mark is a white line on the border of two pixels.
	XCTAssertGreaterThan(shown(view, NSMakePoint(34, 45.5)).redComponent, 0.5);
	XCTAssertEqualWithAccuracy(shown(view, NSMakePoint(30, 45)).redComponent, 0.2, 0.03);
}

- (void)testColorGridAsksForAColor
{
	AEInterface user;
	user.picked = RGB{0.25, 0.5, 0.75};
	FxGripTileableEffect *effect = [_host addEffect:@"ColorGrid (AEGrip)"];
	NSView *view = [effect createViewForParameterID:1];
	NSWindow *panel = panelWith(view);
	XCTAssertNotNil(panel);
	// The sixth cell: second row from the top, third column.
	const NSPoint cell = NSMakePoint(180, 100);
	AEAssertColor(shown(view, cell), 5.0 / 8, 3.0 / 8, 0);
	[view mouseDown:mouse(view, NSEventTypeLeftMouseDown, cell)];
	[view mouseUp:mouse(view, NSEventTypeLeftMouseUp, cell)];
	XCTAssertEqualWithAccuracy(user.offered.r, 5.0 / 8, 1e-9);
	AEAssertColor(shown(view, cell), 0.25, 0.5, 0.75);
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	AEAssertPixel([out pixelAtX:14 y:4], simd_make_float4(0.125F, 0.25F, 0.375F, 1), 1e-5);
	user.picked.reset();
	[view mouseDown:mouse(view, NSEventTypeLeftMouseDown, cell)];
	[view mouseUp:mouse(view, NSEventTypeLeftMouseUp, cell)];
	AEAssertColor(shown(view, cell), 0.25, 0.5, 0.75);
}

- (void)testHistoGridMeasuresTheShownFrame
{
	AEInterface user;
	_host.imageSize = CGSizeMake(20, 20);
	_host.painter = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { *pixel = simd_make_float4(static_cast<float>(x / 2) / 10, static_cast<float>(y / 2) / 10, 0.5F, 1); };
	FxGripTileableEffect *effect = [_host addEffect:@"HistoGrid (AEGrip)"];
	NSView *view = [effect createViewForParameterID:1];
	NSWindow *panel = panelWith(view);
	XCTAssertNotNil(panel);
	// Without a render there is no frame to measure.
	AEClick(_host, 2);
	XCTAssertEqual(user.messages.size(), 1u);
	XCTAssertNotNil([_host renderEffect:effect frame:4]);
	_host.now = [_host timeOfFrame:4];
	AEClick(_host, 2);
	XCTAssertEqual(user.messages.size(), 1u);
	AEAssertColor(shown(view, NSMakePoint(203 * 0.35, 203 * 0.85)), 0.3, 0.8, 0.5);
	AEAssertColor(shown(view, NSMakePoint(203 * 0.95, 203 * 0.05)), 0.9, 0, 0.5);
}

- (void)testARowRedrawsAfterAChange
{
	FxGripTileableEffect *effect = [_host addEffect:@"Color Box (AEGrip)"];
	NSView *view = [effect createViewForParameterID:1];
	NSWindow *panel = panelWith(view);
	XCTAssertNotNil(panel);
	(void)shown(view, NSMakePoint(1, 1));
	view.needsDisplay = NO;
	AEChange(_host, 1, _host[1].value);
	AEWait();
	XCTAssertTrue(view.needsDisplay);
}

#pragma mark The viewer

- (FxGripOnScreenControl *)overlayOf:(NSString *)name
{
	NSDictionary *effect = [AETestHost registrationOfEffect:name];
	NSString *className = [effect[kProPlugPlugIn_ClassNameProperty] stringByAppendingString:@"_Overlay"];
	NSDictionary *record = nil;
	for (NSDictionary *plugin in FxGripPluginInfo.plugIns) {
		record = [plugin[kProPlugPlugIn_ClassNameProperty] isEqual:className] ? plugin : record;
	}
	XCTAssertEqualObjects(record[kProPlugPlugIn_ProtocolNamesProperty], @[ @"FxOnScreenControl" ]);
	XCTAssertEqualObjects(record[kProPlugPlugIn_SupportedPluginsProperty], @[ effect[kProPlugPlugIn_UuidProperty] ]);
	return [[NSClassFromString(className) alloc] initWithAPIManager:_host];
}

- (FxGripOnScreenControl *)addCircle
{
	// The viewer shows the layer of 100 by 60 pixels twice as large, from (30, 20).
	_host.imageSize = CGSizeMake(100, 60);
	_host.viewerImageSize = _host.imageSize;
	_host.viewerScale = 2;
	_host.viewerOrigin = CGPointMake(30, 20);
	[_host addEffect:@"Circle UI (AEGrip)"];
	_host[1].value = @[ @20 ];
	_host[2].value = @[ @10 ];
	_host[3].value = @[ @0.5, @0.25 ];
	return [self overlayOf:@"Circle UI (AEGrip)"];
}

- (void)testCircleHandlesFollowTheUser
{
	FxGripOnScreenControl *overlay = [self addCircle];
	// The center is (50, 15) with y up, so its right handle is (70, 15) and the upper one (50, 25).
	NSInteger part = 0;
	[overlay hitTestOSCAtMousePositionX:170 mousePositionY:50 activePart:&part atTime:_host.now];
	XCTAssertEqual(part, 1);
	[overlay hitTestOSCAtMousePositionX:130 mousePositionY:70 activePart:&part atTime:_host.now];
	XCTAssertEqual(part, 1);
	[overlay hitTestOSCAtMousePositionX:130 mousePositionY:30 activePart:&part atTime:_host.now];
	XCTAssertEqual(part, 0);

	BOOL updates = NO;
	[overlay mouseDownAtPositionX:170 positionY:50 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	[overlay mouseDraggedAtPositionX:190 positionY:58 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	XCTAssertTrue(updates);
	[overlay mouseUpAtPositionX:190 positionY:58 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	XCTAssertEqualWithAccuracy([_host[1].value[0] doubleValue], 30, 1e-6);
	XCTAssertEqualObjects(_host[2].value, @[ @10 ]);

	[overlay mouseDownAtPositionX:130 positionY:70 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	[overlay mouseDraggedAtPositionX:131 positionY:90 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	[overlay mouseUpAtPositionX:131 positionY:90 activePart:1 modifiers:0 forceUpdate:&updates atTime:_host.now];
	XCTAssertEqualWithAccuracy([_host[2].value[0] doubleValue], 20, 1e-6);
	XCTAssertEqualWithAccuracy([_host[1].value[0] doubleValue], 30, 1e-6);
}

- (void)testCircleIsDrawnOverTheLayer
{
	FxGripOnScreenControl *overlay = [self addCircle];
	const FxRect bounds = FxGripRectMake(0, 0, 260, 160);
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_32BGRA device:MTLCreateSystemDefaultDevice()];
	[overlay drawOSCWithWidth:260 height:160 activePart:0 destinationImage:tile atTime:_host.now];
	id<MTLTexture> texture = [tile metalTextureForDevice:MTLCreateSystemDefaultDevice()];
	// A control's y goes to the texture row of the same number, as FxGrip's own controls draw.
	const auto painted = [texture](NSInteger x, NSInteger y, NSInteger reach) {
		int found = 0;
		for (NSInteger v = y - reach; v <= y + reach; ++v) {
			for (NSInteger u = x - reach; u <= x + reach; ++u) {
				std::array<std::uint8_t, 4> pixel{};
				[texture getBytes:pixel.data() bytesPerRow:4 fromRegion:MTLRegionMake2D(static_cast<NSUInteger>(u), static_cast<NSUInteger>(v), 1, 1) mipmapLevel:0];
				found += pixel[3] > 60 ? 1 : 0;
			}
		}
		return found;
	};
	// The handles are the borders of squares, and lie at the right and at the greater y.
	XCTAssertGreaterThan(painted(170, 50, 5), 40);
	XCTAssertGreaterThan(painted(130, 70, 5), 40);
	const int left = painted(90, 50, 5);
	XCTAssertTrue(left > 5 && left < 30);
	const int lower = painted(130, 30, 5);
	XCTAssertTrue(lower > 5 && lower < 30);
	XCTAssertEqual(painted(130, 50, 8), 0);
	XCTAssertEqual(painted(130, 110, 8), 0);
	XCTAssertEqual(painted(220, 140, 8), 0);
}

- (void)testAnOverlayWithoutAnEffectStaysQuiet
{
	FxGripOnScreenControl *overlay = [self overlayOf:@"Circle UI (AEGrip)"];
	NSInteger part = 5;
	[overlay hitTestOSCAtMousePositionX:10 mousePositionY:10 activePart:&part atTime:_host.now];
	XCTAssertEqual(part, 0);
}

- (void)testKeysAndCursors
{
	XCTAssertEqual(fxplug::keySymbolOf('a'), 'A');
	XCTAssertEqual(fxplug::keySymbolOf('5'), '5');
	XCTAssertEqual(fxplug::keySymbolOf(0x7F), 0xFF08);
	XCTAssertEqual(fxplug::keySymbolOf(NSLeftArrowFunctionKey), 0xFF51);
	XCTAssertNil(fxplug::cursorOf(Cursor::Host));
	XCTAssertEqual(fxplug::cursorOf(Cursor::Finger), NSCursor.pointingHandCursor);
	const OverlayModifiers modifiers = fxplug::modifiersOf(NSEventModifierFlagShift | NSEventModifierFlagOption);
	XCTAssertTrue(modifiers.has(OverlayModifier::Shift) && modifiers.has(OverlayModifier::Alt));
	XCTAssertFalse(modifiers.has(OverlayModifier::Command));
}

@end
