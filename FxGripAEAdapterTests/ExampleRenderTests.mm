// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Renders each example of AEGrip-Examples/Adobe and compares every pixel with the example's formula, which is
// written again here in the host's coordinates.
#import "Support/AEAssert.h"

#include <array>

namespace {

constexpr int kWidth = 20;
constexpr int kHeight = 20;

struct Straight {
	double r{0}, g{0}, b{0}, a{0};
};

/*! The layer, y up. The alpha takes the values 0, 1/4, 1/2, 3/4, and 1. */
Straight layerAt(NSInteger x, NSInteger y)
{
	if (x < 0 || y < 0 || x >= kWidth || y >= kHeight) {
		return {};
	}
	return {static_cast<double>(x) / kWidth, static_cast<double>(y) / kHeight, static_cast<double>((x * 7 + y * 3) % 10) / 10, static_cast<double>((x + 2 * y) % 5) / 4};
}

/*! What an effect sees: no color under zero alpha. */
Straight seenAt(NSInteger x, NSInteger y)
{
	const Straight color = layerAt(x, y);
	return color.a > 0 ? color : Straight{};
}

Straight wellAt(NSInteger x, NSInteger y)
{
	if (x < 0 || y < 0 || x >= 8 || y >= 4) {
		return {};
	}
	return {0.1 * static_cast<double>(x), 0.2 * static_cast<double>(y), 0.5, x % 2 == 0 ? 1 : 0.5};
}

simd_float4 pixel(const Straight& c)
{
	return AEPixel(c.r, c.g, c.b, c.a);
}

using Expected = Straight (^)(NSInteger x, NSInteger y);

}  // namespace

@interface ExampleRenderTests : XCTestCase
@end

@implementation ExampleRenderTests {
	AETestHost *_host;
	FxGripTileableEffect *_effect;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_host.imageSize = CGSizeMake(kWidth, kHeight);
	_host.painter = ^(simd_float4 *out, NSInteger x, NSInteger y) { *out = pixel(layerAt(x, y)); };
}

- (void)add:(NSString *)name
{
	_effect = [_host addEffect:name];
	XCTAssertNil(_host.lastError, @"%@", name);
}

/*! Renders a frame and compares it. */
- (void)expect:(Expected)expected accuracy:(double)accuracy
{
	FxGripTilePixels *out = [_host renderEffect:_effect frame:2];
	XCTAssertNil(_host.lastError);
	AEAssertImage(out, accuracy, ^(NSInteger x, NSInteger y) { return pixel(expected(x, y)); });
	// The host also asks for parts of the picture.
	const FxRect part = FxGripRectMake(3, 5, 12, 9);
	AEAssertImage([_host renderEffect:_effect frame:2 tile:&part], accuracy, ^(NSInteger x, NSInteger y) { return pixel(expected(x, y)); });
}

#pragma mark One layer

- (void)testPortable
{
	[self add:@"Portable (AEGrip)"];
	_host[1].value = @[ @150 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		const double average = (in.r + in.g + in.b) / 3;
		return Straight{average * 1.5 - in.r * 0.5, average * 1.5 - in.g * 0.5, average * 1.5 - in.b * 0.5, in.a};
	} accuracy:1e-6];
}

- (void)testGammaTable
{
	[self add:@"Gamma Table (AEGrip)"];
	[self expect:^(NSInteger x, NSInteger y) { return seenAt(x, y); } accuracy:1e-6];
	_host[1].value = @[ @1.6 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		return Straight{std::pow(in.r, 0.625), std::pow(in.g, 0.625), std::pow(in.b, 0.625), in.a};
	} accuracy:2e-6];
}

- (void)testNoiseChangesFromFrameToFrame
{
	[self add:@"Noise (AEGrip)"];
	_host[1].value = @[ @0.4 ];
	XCTAssertTrue([[AETestHost classOfEffect:@"Noise (AEGrip)"] isSubclassOfClass:FxGripTileableEffect.class]);
	NSDictionary *properties = nil;
	NSError *error = nil;
	XCTAssertTrue([_effect properties:&properties error:&error]);
	XCTAssertEqualObjects(properties[kFxPropertyKey_VariesWhenParamsAreStatic], @YES);
	double (^noise)(NSInteger, NSInteger, std::uint32_t) = ^(NSInteger x, NSInteger yUp, std::uint32_t frame) {
		std::uint32_t h = static_cast<std::uint32_t>(x) * 0x9E3779B1u ^ static_cast<std::uint32_t>(kHeight - 1 - yUp) * 0x85EBCA77u ^ frame * 0xC2B2AE3Du;
		h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
		h = (h ^ (h >> 12)) * 0x297A2D39u;
		return static_cast<double>(h ^ (h >> 15)) / 4294967296.0;
	};
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		const double light = noise(x, y, 2) * 0.4;
		return Straight{in.r + light, in.g + light, in.b + light, in.a};
	} accuracy:1e-6];
	AEAssertImage([_host renderEffect:_effect frame:7], 1e-6, ^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		const double light = noise(x, y, 7) * 0.4;
		return AEPixel(in.r + light, in.g + light, in.b + light, in.a);
	});
}

- (void)testShifterMovesACopyBetweenPixels
{
	[self add:@"Shifter (AEGrip)"];
	// Ten percent from the top left corner in an Adobe host.
	XCTAssertEqualWithAccuracy([_host[1].value[0] doubleValue], 0.1, 1e-9);
	XCTAssertEqualWithAccuracy([_host[1].value[1] doubleValue], 0.9, 1e-9);
	// The center goes from (10, 10) to (13.5, 8), y up.
	_host[1].value = @[ @(13.5 / kWidth), @(8.0 / kHeight) ];
	_host[2].value = @[ @0.25 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const simd_float4 left = pixel(layerAt(x - 4, y + 2));
		const simd_float4 right = pixel(layerAt(x - 3, y + 2));
		const simd_float4 out = simd_mix(pixel(layerAt(x, y)), (left + right) / 2, simd_make_float4(0.25F, 0.25F, 0.25F, 0.25F));
		return out.w > 0 ? Straight{double(out.x / out.w), double(out.y / out.w), double(out.z / out.w), double(out.w)} : Straight{};
	} accuracy:2e-6];
}

- (void)expectSharpened:(double)center then:(Straight (^)(Straight color))then
{
	Straight (^near)(NSInteger, NSInteger) = ^(NSInteger x, NSInteger y) { return seenAt(std::clamp<NSInteger>(x, 0, kWidth - 1), std::clamp<NSInteger>(y, 0, kHeight - 1)); };
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight middle = near(x, y);
		Straight out{middle.r * center, middle.g * center, middle.b * center, middle.a};
		for (const Straight &side : {near(x - 1, y), near(x + 1, y), near(x, y - 1), near(x, y + 1)}) {
			out.r += side.r * (1 - center) / 4;
			out.g += side.g * (1 - center) / 4;
			out.b += side.b * (1 - center) / 4;
		}
		return then(out);
	} accuracy:5e-6];
}

- (void)testConvolutrix
{
	[self add:@"Convolutrix (AEGrip)"];
	XCTAssertEqualObjects(_host[2].type, @"group");
	XCTAssertTrue((_host[2].flags & kFxParameterFlag_COLLAPSED) != 0);
	XCTAssertEqualObjects(_host[1].type, @"percent");
	XCTAssertEqualObjects(_host[1].value, @[ @0.5 ]);
	_host[3].value = @[ @0.25 ];
	[self expectSharpened:3 then:^(Straight c) { return Straight{c.r * 0.75 + 0.25, c.g * 0.75, c.b * 0.75 + 0.25, c.a * 0.75 + 0.25}; }];
}

- (void)testParamarama
{
	[self add:@"Paramarama (AEGrip)"];
	NSArray<NSString *> *types = @[ @"int", @"color", @"float", @"toggle", @"angle", @"popup", @"point", @"button" ];
	for (NSUInteger i = 0; i < types.count; ++i) {
		XCTAssertEqualObjects(_host[i + 1].type, types[i]);
	}
	XCTAssertEqualObjects(_host[1].value, @[ @93 ]);
	XCTAssertEqualObjects(_host[6].entries, (@[ @"One", @"Two", @"Three", @"Four", @"Five" ]));
	XCTAssertEqualObjects(_host[6].value, @[ @0 ]);
	XCTAssertEqualObjects(_host[5007].type, @"percent");
	[self expectSharpened:6 then:^(Straight c) { return c; }];
	_host[1].value = @[ @0 ];
	[self expect:^(NSInteger x, NSInteger y) { return seenAt(x, y); } accuracy:1e-6];
}

- (void)testSmartyPants
{
	[self add:@"SmartyPants (AEGrip)"];
	XCTAssertEqual(_host[1].entries.count, 16u);
	XCTAssertEqualObjects(_host[1].entries[4], @"-");
	XCTAssertEqualObjects(_host[1].entries[15], @"Alpha");
	_host[1].value = @[ @1 ];
	_host[2].value = @[ @0.25 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		return Straight{(1 - in.r) * 0.75 + in.r * 0.25, in.g, in.b, in.a};
	} accuracy:1e-6];
	_host[1].value = @[ @15 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		return Straight{in.r, in.g, in.b, 1 - in.a};
	} accuracy:1e-6];
	// The hue turns to 180 degrees minus itself: blue (240) becomes 300, magenta.
	_host[1].value = @[ @6 ];
	_host[2].value = @[ @0 ];
	_host.painter = ^(simd_float4 *out, NSInteger, NSInteger) { *out = simd_make_float4(0, 0, 1, 1); };
	[self expect:^(NSInteger, NSInteger) { return Straight{1, 0, 1, 1}; } accuracy:1e-5];
	// An inverted luminance keeps the color difference: Y of 0.114 becomes 0.886.
	_host[1].value = @[ @11 ];
	[self expect:^(NSInteger, NSInteger) {
		const double i = -0.321263;
		const double q = 0.311135;
		return Straight{0.886 + 0.9563 * i + 0.6210 * q, 0.886 - 0.2721 * i - 0.6474 * q, 0.886 - 1.1070 * i + 1.7046 * q, 1};
	} accuracy:1e-5];
}

- (void)testCircleUI
{
	[self add:@"Circle UI (AEGrip)"];
	_host[1].value = @[ @6 ];
	_host[2].value = @[ @3 ];
	_host[3].value = @[ @0.4, @0.75 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const double dx = (static_cast<double>(x) + 0.5 - 8) / 6;
		const double dy = (static_cast<double>(y) + 0.5 - 15) / 3;
		const Straight in = seenAt(x, y);
		return dx * dx + dy * dy < 1 ? Straight{0, 1, 0, in.a} : in;
	} accuracy:1e-6];
	// At half size the radii shrink with the picture.
	_host.scale = 0.5;
	AEAssertImage([_host renderEffect:_effect frame:0], 1e-6, ^(NSInteger x, NSInteger y) {
		const double dx = (static_cast<double>(x) + 0.5 - 4) / 3;
		const double dy = (static_cast<double>(y) + 0.5 - 7.5) / 1.5;
		const Straight in = seenAt(x, y);
		return pixel(dx * dx + dy * dy < 1 ? Straight{0, 1, 0, in.a} : in);
	});
}

- (void)testColorBox
{
	[self add:@"Color Box (AEGrip)"];
	XCTAssertEqualObjects(_host[1].type, @"custom");
	XCTAssertTrue((_host[1].flags & kFxParameterFlag_CUSTOM_UI) != 0);
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		return Straight{in.r / 2, in.g / 2, in.b / 2, in.a};
	} accuracy:1e-6];
}

- (void)testColorGrid
{
	[self add:@"ColorGrid (AEGrip)"];
	[self expect:^(NSInteger x, NSInteger y) {
		const NSInteger cell = (kHeight - 1 - y) * 3 / kHeight * 3 + x * 3 / kWidth;
		const double part = static_cast<double>(cell) / 8;
		const Straight in = seenAt(x, y);
		return Straight{(in.r + part) / 2, (in.g + 1 - part) / 2, (in.b + (cell % 2 == 0 ? 1 : 0)) / 2, in.a};
	} accuracy:1e-6];
}

- (void)testHistoGrid
{
	[self add:@"HistoGrid (AEGrip)"];
	// Ten by ten cells of two by two pixels.
	[self expect:^(NSInteger x, NSInteger y) {
		Straight sum;
		for (NSInteger v = y / 2 * 2; v < y / 2 * 2 + 2; ++v) {
			for (NSInteger u = x / 2 * 2; u < x / 2 * 2 + 2; ++u) {
				const Straight in = seenAt(u, v);
				sum = {sum.r + in.r / 4, sum.g + in.g / 4, sum.b + in.b / 4, 0};
			}
		}
		return Straight{sum.r, sum.g, sum.b, seenAt(x, y).a};
	} accuracy:1e-6];
}

- (void)testSupervisorTintsAndCloses
{
	[self add:@"Supervisor (AEGrip)"];
	_host[3].value = @[ @0.2, @0.4, @0.6 ];
	[self expect:^(NSInteger x, NSInteger y) {
		const Straight in = seenAt(x, y);
		return Straight{(in.r + 0.2) / 2, (in.g + 0.4) / 2, (in.b + 0.6) / 2, 1};
	} accuracy:1e-6];
}

- (void)testPathMaster
{
	[self add:@"PathMaster (AEGrip)"];
	XCTAssertEqualObjects(_host[1].type, @"path");
	Straight (^fill)(Straight, double) = ^(Straight under, double cover) {
		// Red over the picture, as the example states.
		const double a = under.a + cover * (1 - under.a);
		const auto over = [&](double top, double bottom) { return a > 0 ? (top * under.a + bottom * cover * (1 - under.a)) / a : 0; };
		return Straight{(over(under.r, 1) + 1) / 2, over(under.g, 0) / 2, over(under.b, 0) / 2, a};
	};
	[self expect:^(NSInteger x, NSInteger y) { return fill(seenAt(x, y), 0); } accuracy:1e-6];

	// A box from (4, 10) to (12, 16), y up, with a hard edge.
	_host.pathPoints = @[ [NSValue valueWithPoint:NSMakePoint(4, 10)], [NSValue valueWithPoint:NSMakePoint(12, 10)], [NSValue valueWithPoint:NSMakePoint(12, 16)], [NSValue valueWithPoint:NSMakePoint(4, 16)] ];
	_host[3].value = @[ @1 ];
	_host[4].value = @[ @1 ];
	_host[6].value = @[ @0.5 ];
	[self expect:^(NSInteger x, NSInteger y) { return fill(seenAt(x, y), x >= 4 && x < 12 && y >= 10 && y < 16 ? 0.5 : 0); } accuracy:1e-6];
	_host[5].value = @[ @YES ];
	[self expect:^(NSInteger x, NSInteger y) { return fill(seenAt(x, y), x >= 4 && x < 12 && y >= 10 && y < 16 ? 0 : 0.5); } accuracy:1e-6];
}

#pragma mark Other sizes, layers and times

- (void)testResizerGrows
{
	[self add:@"Resizer (AEGrip)"];
	NSDictionary *properties = nil;
	NSError *error = nil;
	XCTAssertTrue([_effect properties:&properties error:&error]);
	// The host takes an output of another size unless the property denies it.
	XCTAssertNotEqualObjects(properties[kFxPropertyKey_ChangesOutputSize], @NO);
	_host[1].value = @[ @3 ];
	_host[2].value = @[ @0.25, @0.5, @0.75 ];
	Expected bordered = ^(NSInteger x, NSInteger y) { return x >= 0 && y >= 0 && x < kWidth && y < kHeight ? seenAt(x, y) : Straight{0.25, 0.5, 0.75, 1}; };
	[self expect:bordered accuracy:1e-6];
	FxGripTilePixels *whole = [_host renderEffect:_effect frame:0];
	XCTAssertTrue(FxGripRectEqualToRect(whole.bounds, FxGripRectMake(-3, -3, kWidth + 3, kHeight + 3)));
	const FxRect corner = FxGripRectMake(-3, kHeight - 2, 2, kHeight + 3);
	AEAssertImage([_host renderEffect:_effect frame:0 tile:&corner], 1e-6, ^(NSInteger x, NSInteger y) { return pixel(bordered(x, y)); });

	_host.scale = 0.5;
	_host[1].value = @[ @6 ];
	XCTAssertNotNil([_host renderEffect:_effect frame:0]);
	XCTAssertTrue(FxGripRectEqualToRect(_host.lastOutput, FxGripRectMake(-3, -3, 13, 13)));
	_host[3].value = @[ @NO ];
	XCTAssertNotNil([_host renderEffect:_effect frame:0]);
	XCTAssertTrue(FxGripRectEqualToRect(_host.lastOutput, FxGripRectMake(-6, -6, 16, 16)));
}

- (void)testResizerTakesTheColorOfTheFirstLight
{
	_host.lights = @[ [NSColor colorWithSRGBRed:1 green:0.5 blue:0.25 alpha:1], NSColor.blueColor ];
	[self add:@"Resizer (AEGrip)"];
	_host[1].value = @[ @1 ];
	_host[4].value = @[ @YES ];
	FxGripTilePixels *out = [_host renderEffect:_effect frame:0];
	XCTAssertNil(_host.lastError);
	AEAssertPixel([out pixelAtX:-1 y:-1], simd_make_float4(1, 0.5F, 0.25F, 1), 1e-5);
	_host.lights = @[];
	AEAssertPixel([[_host renderEffect:_effect frame:0] pixelAtX:-1 y:-1], simd_make_float4(0.5F, 1, 1, 1), 1e-5);
}

- (void)testCheckoutShowsAnotherFrame
{
	[self add:@"Checkout (AEGrip)"];
	_host[1].value = @[ @3 ];
	_host.framePainter = ^(NSInteger frame, simd_float4 *out, NSInteger x, NSInteger) { *out = simd_make_float4(static_cast<float>(frame) / 10, static_cast<float>(x) / kWidth, 0, 1); };
	// Without a connected layer the effect's own layer stands in.
	[self expect:^(NSInteger x, NSInteger y) { return y >= kHeight / 2 ? Straight{0.5, static_cast<double>(x) / kWidth, 0, 1} : seenAt(x, y); } accuracy:1e-6];

	// A connected layer comes from its own top left corner, at the other time.
	_host.wells[@2] = ^(simd_float4 *out, NSInteger x, NSInteger y) { *out = pixel(wellAt(x, y)); };
	[self expect:^(NSInteger x, NSInteger y) { return y >= kHeight / 2 ? wellAt(x, y - (kHeight - 4)) : seenAt(x, y); } accuracy:1e-6];
	bool found = false;
	for (FxImageTileRequest *request in _host.lastRequests) {
		found = found || (request.parameterID == 2 && CMTimeCompare(request.requestTime, [_host timeOfFrame:5]) == 0);
	}
	XCTAssertTrue(found);

	// A frame before the layer starts is empty.
	_host[1].value = @[ @-50 ];
	[_host.wells removeAllObjects];
	[self expect:^(NSInteger x, NSInteger y) { return y >= kHeight / 2 ? Straight{} : seenAt(x, y); } accuracy:1e-6];
}

- (void)testTransformerLaysTheSecondLayerInTheMiddle
{
	[self add:@"Transformer (AEGrip)"];
	XCTAssertEqualObjects(_host[5].type, @"image");
	_host[1].value = @[ @0.5 ];
	_host[4].value = @[ @0.75 ];
	Straight (^blended)(Straight, Straight) = ^(Straight in, Straight over) {
		const auto blend = [&](double a, double c, double b) {
			const double mixed = a + (c - a) * 0.5;
			return mixed + (std::abs(mixed - b) - mixed) * 0.75 * over.a;
		};
		return Straight{blend(in.r, 0.5, over.r), blend(in.g, 1, over.g), blend(in.b, 1, over.b), in.a};
	};
	[self expect:^(NSInteger x, NSInteger y) { return blended(seenAt(x, y), seenAt(x, y)); } accuracy:1e-6];
	_host.wells[@5] = ^(simd_float4 *out, NSInteger x, NSInteger y) { *out = pixel(wellAt(x, y)); };
	[self expect:^(NSInteger x, NSInteger y) { return blended(seenAt(x, y), wellAt(x - 6, y - 8)); } accuracy:1e-6];
}

#pragma mark Formats

- (void)testIntegerAndHalfFloatTiles
{
	for (NSNumber *bits in @[ @8, @16 ]) {
		_host = [[AETestHost alloc] init];
		_host.bitsPerChannel = bits.intValue;
		_host.painter = ^(simd_float4 *out, NSInteger x, NSInteger) { *out = AEPixel(static_cast<double>(x) / 15, 0.2, 1, 1); };
		[self add:@"Skeleton (AEGrip)"];
		FxGripTilePixels *out = [_host renderEffect:_effect frame:0];
		const bool isInteger = bits.intValue == 8;
		AEAssertImage(out, isInteger ? 1.01 / 255 : 2e-3, ^(NSInteger x, NSInteger) {
			const double most = isInteger ? 1 : 2;
			return AEPixel(std::min(static_cast<double>(x) / 15 + 0.1, most), 0.3, std::min(1.1, most), 1);
		});
	}
}

@end
