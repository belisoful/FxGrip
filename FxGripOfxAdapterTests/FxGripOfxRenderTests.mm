// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripOfxRenderTests.mm
	@brief The effects of the folder Effects, run through the FxPlug calls. The expected pixels are computed
	here from the effects' definitions.
*/
#import "FxGripOfxTestHost.h"

#include <algorithm>
#include <cmath>

namespace {

/*! How far a place lies on the ramp of BandShade. */
float shadeAt(double y, double height, double start, double length)
{
	return static_cast<float>(std::clamp((std::abs(2 * y / height - 1) - start) / length, 0.0, 1.0));
}

}  // namespace

@interface FxGripOfxRenderTests : XCTestCase
@end

@implementation FxGripOfxRenderTests

- (FxGripOfxTestHost *)host:(NSString *)name
{
	Class effectClass = NSClassFromString([NSString stringWithFormat:@"FxGripOfx_com_belisoful_fixture_%@_1", name]);
	XCTAssertNotNil(effectClass);
	XCTAssertTrue([effectClass isRegisteredPlugIn]);
	return [FxGripOfxTestHost hostWithClass:effectClass];
}

/*! Compares every pixel of a render. `expected` gets the place in image units and the source's pixel. */
- (void)check:(FxGripOfxTestHost *)host frame:(double)frame accuracy:(float)accuracy expected:(simd_float4 (^)(double x, double y, simd_float4 source))expected
{
	NSError *error = nil;
	FxGripTilePixels *pixels = [host renderFrame:frame error:&error];
	XCTAssertNotNil(pixels, @"%@", error);
	XCTAssertEqualObjects(host.failures, @[]);
	XCTAssertEqual(host.callsInRender, 0);
	XCTAssertEqual(host.refusedWrites, 0);
	float worst = 0;
	const FxRect output = host.output;
	for (NSInteger y = output.bottom; y < output.top; y++) {
		for (NSInteger x = output.left; x < output.right; x++) {
			const double u = (x + 0.5) / host.scaleX - host.origin.x;
			const double v = (y + 0.5) / host.scaleY - host.origin.y;
			const simd_float4 want = expected(u, v, host.source(u, v, frame));
			worst = std::max(worst, simd_reduce_max(simd_abs([pixels pixelAtX:x y:y] - want)));
		}
	}
	XCTAssertLessThanOrEqual(worst, accuracy);
	XCTAssertGreaterThan(output.right, output.left);
}

- (void)testAFilterBrightensColorAndKeepsAlpha
{
	FxGripOfxTestHost *host = [self host:@"brighten"];
	host.source = ^simd_float4(double x, double y, double frame) {
		const float a = (float)(0.25 + x / 64);
		return simd_make_float4((float)(x / 64) * a, (float)(y / 40) * a, 0.5f * a, a);
	};
	XCTAssertEqualObjects([host parameterNamed:@"Power"].value, @0);
	XCTAssertEqualObjects([host parameterNamed:@"Power"].range, (@[ @(-20), @20, @(-5), @5 ]));
	XCTAssertEqualObjects([host parameterNamed:@"Mix"].value, @1);
	XCTAssertEqualObjects([host parameterNamed:@"Mask"].kind, @"image");

	[host set:@"Power" to:@1.5];
	const float gain = (float)exp2(1.5);
	[self check:host frame:7 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * gain, in.w);
	}];
	host.tiles = 3;
	host.origin = CGPointMake(-16, -10);
	[self check:host frame:7 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * gain, in.w);
	}];
	XCTAssertEqualObjects(host.sourceRects.firstObject, [NSValue valueWithRect:NSMakeRect(-16, 3, 32, 7)]);

	[host set:@"Mix" to:@0.25];
	[self check:host frame:7 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * (1 + (gain - 1) * 0.25f), in.w);
	}];
}

- (void)testAFilterPassesTheSourceThrough
{
	FxGripOfxTestHost *host = [self host:@"brighten"];
	[self check:host frame:0 accuracy:0 expected:^(double x, double y, simd_float4 in) { return in; }];
}

- (void)testAFilterFollowsItsMask
{
	FxGripOfxTestHost *host = [self host:@"brighten"];
	[host set:@"Power" to:@(-1)];
	host.wells[@([host idOf:@"Mask"])] = ^simd_float4(double x, double y, double frame) {
		return simd_make_float4(0.1f, 0.9f, 0.3f, 1.0f) * (float)(x / 32);
	};
	[self check:host frame:3 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * (1 - 0.5f * (float)(x / 32)), in.w);
	}];
	[host set:@"Invert Mask" to:@YES];
	[self check:host frame:3 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * (0.5f + 0.5f * (float)(x / 32)), in.w);
	}];
}

/*! @abstract A well's image with its top row first gives each tile of the output the same mask as any other. */
- (void)testAMaskWithItsTopRowFirstIsUpright
{
	for (NSNumber *tiles in @[ @1, @3 ]) {
		for (NSNumber *scale in @[ @1, @0.5 ]) {
			FxGripOfxTestHost *host = [self host:@"brighten"];
			host.topLeftWells = YES;
			host.tiles = tiles.integerValue;
			host.scaleX = host.scaleY = scale.doubleValue;
			[host set:@"Power" to:@(-1)];
			const double height = host.size.height;
			host.wells[@([host idOf:@"Mask"])] = ^simd_float4(double x, double y, double frame) { return simd_make_float4(0, 0, 0, (float)(y / height)); };
			[self check:host frame:3 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) {
				return simd_make_float4(in.xyz * (1 - 0.5f * (float)(y / height)), in.w);
			}];
		}
	}
}

- (void)testAKeyframedValueIsReadAtTheRenderedFrame
{
	FxGripOfxTestHost *host = [self host:@"brighten"];
	[host parameterNamed:@"Power"].keys = @{ @0 : @0, @20 : @2 }.mutableCopy;
	[self check:host frame:10 accuracy:2e-6f expected:^(double x, double y, simd_float4 in) { return simd_make_float4(in.xyz * 2, in.w); }];
	[self check:host frame:15 accuracy:4e-6f expected:^(double x, double y, simd_float4 in) { return simd_make_float4(in.xyz * (float)exp2(1.5), in.w); }];
}

- (void)checkShade:(FxGripOfxTestHost *)host strength:(float)strength start:(double)start length:(double)length
{
	const double height = host.size.height;
	[self check:host frame:0 accuracy:3e-6f expected:^(double x, double y, simd_float4 in) {
		return simd_make_float4(in.xyz * (1 - strength * shadeAt(y, height, start, length)), in.w);
	}];
}

- (void)testAKernelShadesTheEdges
{
	FxGripOfxTestHost *host = [self host:@"bandshade"];
	XCTAssertEqualObjects([host parameterNamed:@"Strength"].value, @0.5);
	XCTAssertEqual([host parameterNamed:@"Start"].parent, [host idOf:@"Band"]);
	[self checkShade:host strength:0.5 start:0.25 length:0.5];
	[host set:@"Strength" to:@1];
	[host set:@"Start" to:@0.125];
	[host set:@"Length" to:@0.75];
	[self checkShade:host strength:1 start:0.125 length:0.75];
	host.tiles = 4;
	host.origin = CGPointMake(-16, -10);
	[self checkShade:host strength:1 start:0.125 length:0.75];
	host.size = CGSizeMake(64, 40);
	host.origin = CGPointMake(-32, -20);
	host.scaleX = host.scaleY = 0.5;
	[self checkShade:host strength:1 start:0.125 length:0.75];
}

- (void)testARenderOfManyThreadsGivesTheSamePixels
{
	FxGripOfxTestHost *host = [self host:@"bandshade"];
	NSError *error = nil;
	FxGripTilePixels *first = [host renderFrame:0 error:&error];
	XCTAssertNotNil(first, @"%@", error);
	NSMutableArray<FxGripOfxTestHost *> *hosts = [NSMutableArray new];
	for (int i = 0; i < 6; i++) {
		[hosts addObject:[self host:i % 2 == 0 ? @"bandshade" : @"brighten"]];
	}
	NSLock *lock = [NSLock new];
	NSInteger __block wrong = 0;
	dispatch_apply(24, dispatch_get_global_queue(0, 0), ^(size_t i) {
		FxGripOfxTestHost *each = hosts[i % 6];
		@synchronized(each) {
			FxGripTilePixels *pixels = [each renderFrame:0 error:NULL];
			const simd_float4 want = i % 2 == 0 ? [first pixelAtX:1 y:1] : each.source(1.5, 1.5, 0);
			if (pixels == nil || !simd_all([pixels pixelAtX:1 y:1] == want)) {
				[lock lock];
				wrong++;
				[lock unlock];
			}
		}
	});
	XCTAssertEqual(wrong, 0);
}

@end
