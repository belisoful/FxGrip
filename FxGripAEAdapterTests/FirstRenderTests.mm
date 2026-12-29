// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEAssert.h"

#include <atomic>

namespace {

struct Straight {
	double r, g, b, a;
};

/*! A color for each pixel, with every alpha from 0 to 1. */
Straight colorAt(NSInteger x, NSInteger y)
{
	return {0.05 * static_cast<double>(x), 0.1 * static_cast<double>(y), 0.9 - 0.05 * static_cast<double>(x), static_cast<double>((x + y) % 5) / 4};
}

void paint(simd_float4 *pixel, NSInteger x, NSInteger y)
{
	const Straight color = colorAt(x, y);
	*pixel = AEPixel(color.r, color.g, color.b, color.a);
}

/*! What the Invert ProcAmp effect states, from its formulas. */
simd_float4 inverted(Straight in, double brightness, double contrast, double degrees, double saturation)
{
	const double r = 1 - std::clamp(in.r, 0.0, 1.0);
	const double g = 1 - std::clamp(in.g, 0.0, 1.0);
	const double b = 1 - std::clamp(in.b, 0.0, 1.0);
	const double luma = 0.299 * r + 0.587 * g + 0.114 * b;
	const double u = (b - luma) / 1.772;
	const double v = (r - luma) / 1.402;
	const double angle = degrees * M_PI / 180;
	const double y = luma * contrast + brightness;
	const double cb = (u * std::cos(angle) - v * std::sin(angle)) * saturation;
	const double cr = (v * std::cos(angle) + u * std::sin(angle)) * saturation;
	return AEPixel(y + 1.402 * cr, y - 0.344136 * cb - 0.714136 * cr, y + 1.772 * cb, in.a);
}

}  // namespace

@interface FirstRenderTests : XCTestCase
@end

@implementation FirstRenderTests {
	AETestHost *_host;
}

- (void)setUp
{
	self.continueAfterFailure = NO;
	_host = [[AETestHost alloc] init];
	_host.painter = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { paint(pixel, x, y); };
}

- (void)testRegistration
{
	NSDictionary *record = [AETestHost registrationOfEffect:@"Skeleton (AEGrip)"];
	XCTAssertEqualObjects(record[kProPlugPlugIn_ProtocolNamesProperty], @[ @"FxFilter" ]);
	XCTAssertEqualObjects(record[kProPlugPlugIn_ClassNameProperty], @"FxGripAE_SkeletonEffect_Skeleton");
	NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:record[kProPlugPlugIn_UuidProperty]];
	XCTAssertNotNil(uuid);
	uuid_t bytes;
	[uuid getUUIDBytes:bytes];
	XCTAssertEqual(bytes[6] >> 4, 5);
	XCTAssertNotEqualObjects(record[kProPlugPlugIn_UuidProperty], [AETestHost registrationOfEffect:@"Invert ProcAmp (AEGrip)"][kProPlugPlugIn_UuidProperty]);
}

- (void)testSkeletonParameters
{
	[_host addEffect:@"Skeleton (AEGrip)"];
	XCTAssertNil(_host.lastError);
	XCTAssertEqualObjects(_host[1].type, @"float");
	XCTAssertEqualObjects(_host[1].name, @"Gain");
	XCTAssertEqualObjects(_host[1].value, @[ @10 ]);
	XCTAssertEqualObjects(_host[1].configuration[@"max"], @100);
	XCTAssertEqualObjects(_host[2].type, @"color");
	XCTAssertEqualObjects(_host[2].value, (@[ @0.5, @1, @1 ]));
	XCTAssertLessThan([_host.order indexOfObject:@1], [_host.order indexOfObject:@2]);
}

- (void)testSkeletonAddsLightToTheStraightColor
{
	FxGripTileableEffect *effect = [_host addEffect:@"Skeleton (AEGrip)"];
	_host[1].value = @[ @25 ];
	FxGripTilePixels *out = [_host renderEffect:effect frame:3];
	XCTAssertNil(_host.lastError);
	AEAssertImage(out, 1e-6, ^(NSInteger x, NSInteger y) {
		const Straight in = colorAt(x, y);
		return AEPixel(in.r + 0.25, in.g + 0.25, in.b + 0.25, in.a);
	});
	// (3, 2) is transparent, and (2, 1) has an alpha of 3/4.
	AEAssertPixel([out pixelAtX:3 y:2], simd_make_float4(0, 0, 0, 0), 0);
	AEAssertPixel([out pixelAtX:2 y:1], simd_make_float4(0.2625F, 0.2625F, 0.7875F, 0.75F), 1e-6);
}

- (void)testSkeletonUsesTheValueOfItsFrame
{
	FxGripTileableEffect *effect = [_host addEffect:@"Skeleton (AEGrip)"];
	_host[1].keys[[NSValue valueWithCMTime:[_host timeOfFrame:0]]] = @[ @0 ];
	_host[1].keys[[NSValue valueWithCMTime:[_host timeOfFrame:10]]] = @[ @100 ];
	AEAssertPixel([[_host renderEffect:effect frame:0] pixelAtX:4 y:0], AEPixel(0.2, 0, 0.7, 1), 1e-6);
	AEAssertPixel([[_host renderEffect:effect frame:4] pixelAtX:4 y:0], AEPixel(0.6, 0.4, 1.1, 1), 1e-6);
}

- (void)testSkeletonRendersATile
{
	FxGripTileableEffect *effect = [_host addEffect:@"Skeleton (AEGrip)"];
	const FxRect tile = FxGripRectMake(5, 2, 11, 6);
	FxGripTilePixels *out = [_host renderEffect:effect frame:0 tile:&tile];
	XCTAssertEqual(out.width, 6u);
	XCTAssertEqual(out.height, 4u);
	AEAssertImage(out, 1e-6, ^(NSInteger x, NSInteger y) {
		const Straight in = colorAt(x, y);
		return AEPixel(in.r + 0.1, in.g + 0.1, in.b + 0.1, in.a);
	});
}

- (void)testImagesAwayFromTheOriginAndAtHalfSize
{
	FxGripTileableEffect *effect = [_host addEffect:@"Skeleton (AEGrip)"];
	_host.offset = {-8, 20};
	_host.scale = 0.5;
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	XCTAssertNil(_host.lastError);
	XCTAssertTrue(FxGripRectEqualToRect(out.bounds, FxGripRectMake(-8, 20, 0, 24)));
	AEAssertImage(out, 1e-6, ^(NSInteger x, NSInteger y) {
		const Straight in = colorAt(x + 8, y - 20);
		return AEPixel(in.r + 0.1, in.g + 0.1, in.b + 0.1, in.a);
	});
}

- (void)testInvertProcAmpOnTheGraphicsCard
{
	FxGripTileableEffect *effect = [_host addEffect:@"Invert ProcAmp (AEGrip)"];
	XCTAssertEqualObjects(_host[3].type, @"angle");
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	XCTAssertNil(_host.lastError);
	AEAssertImage(out, 2e-5, ^(NSInteger x, NSInteger y) { return inverted(colorAt(x, y), 0, 1, 0, 1); });
	// Without changes the effect only inverts.
	AEAssertPixel([out pixelAtX:2 y:1], AEPixel(0.9, 0.9, 0.2, 0.75), 2e-5);
}

- (void)testInvertProcAmpChangesColors
{
	FxGripTileableEffect *effect = [_host addEffect:@"Invert ProcAmp (AEGrip)"];
	_host[1].value = @[ @10 ];
	_host[2].value = @[ @80 ];
	// The host turns counterclockwise, and Adobe's angle turns clockwise.
	_host[3].value = @[ @-30 ];
	_host[4].value = @[ @150 ];
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	AEAssertImage(out, 2e-5, ^(NSInteger x, NSInteger y) { return inverted(colorAt(x, y), 0.1, 0.8, 30, 1.5); });
}

- (void)testRendersOnManyThreads
{
	FxGripTileableEffect *skeleton = [_host addEffect:@"Skeleton (AEGrip)"];
	AETestHost *other = [[AETestHost alloc] init];
	other.painter = _host.painter;
	FxGripTileableEffect *invert = [other addEffect:@"Invert ProcAmp (AEGrip)"];
	NSData *skeletonState = nil;
	NSData *invertState = nil;
	XCTAssertNotNil([_host renderEffect:skeleton frame:0]);
	skeletonState = _host.lastState;
	XCTAssertNotNil([other renderEffect:invert frame:0]);
	invertState = other.lastState;
	std::atomic<int> count = 0;
	std::atomic<int> *wrong = &count;
	dispatch_apply(32, DISPATCH_APPLY_AUTO, ^(size_t i) {
		@autoreleasepool {
			const bool isInvert = i % 2 == 1;
			FxGripTileableEffect *effect = isInvert ? invert : skeleton;
			NSData *state = isInvert ? invertState : skeletonState;
			const FxRect bounds = FxGripRectMake(0, 0, 16, 8);
			FxImageTile *source = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:MTLCreateSystemDefaultDevice()];
			source.mediaTime = [self->_host timeOfFrame:0];
			FxImageTile *destination = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:MTLCreateSystemDefaultDevice()];
			for (FxImageTile *tile in @[ source, destination ]) {
				tile.pixelTransform = [FxMatrix44 stubMatrixWithScale:1];
				tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScale:1];
			}
			NSError *error = nil;
			FxGripTilePixels *pixels = [FxGripTilePixels pixelsForTile:source error:&error];
			[pixels forEachRow:^(simd_float4 *row, NSInteger, NSInteger y, NSUInteger width) {
				for (NSUInteger x = 0; x < width; ++x) {
					paint(row + x, static_cast<NSInteger>(x), y);
				}
			}];
			[pixels writeToTile:source error:&error];
			const BOOL done = [effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:[self->_host timeOfFrame:0] error:&error];
			const simd_float4 got = [[FxGripTilePixels pixelsOfTile:destination error:&error] pixelAtX:2 y:1];
			const simd_float4 want = isInvert ? AEPixel(0.9, 0.9, 0.2, 0.75) : AEPixel(0.2, 0.2, 0.9, 0.75);
			if (!done || !AENear(got, want, 2e-5)) {
				++*wrong;
			}
		}
	});
	XCTAssertEqual(count.load(), 0);
}

@end
