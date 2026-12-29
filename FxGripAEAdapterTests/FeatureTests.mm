// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FixtureEffects.hpp"

using namespace aegrip;

@interface FeatureTests : XCTestCase
@end

@implementation FeatureTests {
	AETestHost *_host;
	FxGripTileableEffect *_effect;
}

- (void)setUp
{
	fixtures::license = LicenseStatus::Licensed;
	fixtures::openedUrl.clear();
	_host = [[AETestHost alloc] init];
	_host.imageSize = CGSizeMake(320, 180);
	_host.painter = ^(simd_float4 *pixel, NSInteger, NSInteger) { *pixel = simd_make_float4(0.25F, 0.125F, 0.0625F, 1); };
	_effect = [_host addEffect:@"Every Feature"];
	XCTAssertNil(_host.lastError);
}

- (void)tearDown
{
	fixtures::license = LicenseStatus::Licensed;
	fixtures::refreshLicense();
}

- (void)testMenusAndNames
{
	XCTAssertEqualObjects(_host[2].name, @"Verstärkung");
	XCTAssertEqualObjects(_host[9993].entries, (@[ @"Every Feature 2.0", @"Help", @"Credits..." ]));
	XCTAssertEqualObjects(_host[9994].type, @"popup");
	XCTAssertEqualObjects(_host[9997].type, @"popup");
	AEInterface user;
	AEChange(_host, 9993, @[ @1 ]);
	XCTAssertEqual(fixtures::openedUrl, "https://help.example");
	XCTAssertEqualObjects(_host[9993].value, @[ @0 ]);
	AEChange(_host, 9993, @[ @2 ]);
	XCTAssertEqual(user.messages.size(), 1u);
	XCTAssertEqual(user.messages.front(), "Every Feature: Written here.");
}

- (void)testTheDebugMenuRevealsHiddenParameters
{
	const UInt32 debug = 9994;
	XCTAssertTrue((_host[debug].flags & kFxParameterFlag_HIDDEN) == 0);
	XCTAssertTrue((_host[1].flags & kFxParameterFlag_HIDDEN) != 0);
	AEChange(_host, debug, @[ @1 ]);
	XCTAssertTrue((_host[1].flags & kFxParameterFlag_HIDDEN) == 0);
	AEChange(_host, debug, @[ @2 ]);
	XCTAssertTrue((_host[1].flags & kFxParameterFlag_HIDDEN) != 0);
}

- (void)testVisibilityFollowsAValue
{
	XCTAssertTrue((_host[3].flags & kFxParameterFlag_HIDDEN) != 0);
	AEChange(_host, 2, @[ @6 ]);
	XCTAssertTrue((_host[3].flags & kFxParameterFlag_HIDDEN) == 0);
}

- (void)testALicenseRemovesTheWatermark
{
	_host[2].value = @[ @2 ];
	FxGripTilePixels *out = [_host renderEffect:_effect frame:0];
	AEAssertImage(out, 1e-6, ^(NSInteger, NSInteger) { return simd_make_float4(0.5F, 0.25F, 0.125F, 1); });

	fixtures::license = LicenseStatus::Unlicensed;
	fixtures::refreshLicense();
	out = [_host renderEffect:_effect frame:0];
	XCTAssertNil(_host.lastError);
	NSInteger marked = 0;
	for (NSInteger y = 0; y < 180; ++y) {
		for (NSInteger x = 0; x < 320; ++x) {
			marked += AENear([out pixelAtX:x y:y], simd_make_float4(0.5F, 0.25F, 0.125F, 1), 1e-3) ? 0 : 1;
		}
	}
	XCTAssertGreaterThan(marked, 200);
	XCTAssertLessThan(marked, 320 * 180);
}

- (void)testAnOldProjectMovesItsValue
{
	// A project of the first version has the gain at identifier 1 and does not know the version's own parameter.
	AETestHost *old = [_host copyOfProject];
	old[1].value = @[ @4 ];
	old[2].value = @[ @1 ];
	[old.parameters removeObjectForKey:@9996];
	NSMutableDictionary *data = [old[9998].value.firstObject mutableCopy];
	NSMutableDictionary *record = [data[@9998] mutableCopy];
	NSMutableData *stored = [record[@"aegrip"] mutableCopy];
	const std::uint32_t known = 9996;
	const std::uint32_t unknown = 77;
	const NSRange place = [stored rangeOfData:[NSData dataWithBytes:&known length:4] options:0 range:NSMakeRange(0, stored.length)];
	XCTAssertNotEqual(place.location, static_cast<NSUInteger>(NSNotFound));
	[stored replaceBytesInRange:place withBytes:&unknown];
	record[@"aegrip"] = stored;
	data[@9998] = record;
	old[9998].value = @[ data ];
	FxGripTileableEffect *effect = [old openEffect:@"Every Feature"];
	FxGripTilePixels *out = [old renderEffect:effect frame:0];
	XCTAssertNil(old.lastError);
	AEAssertPixel([out pixelAtX:3 y:3], simd_make_float4(1, 0.5F, 0.25F, 1), 1e-6);
}

- (void)testAKernelRendersOnTheProcessor
{
	AETestHost *host = [[AETestHost alloc] init];
	host.painter = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { *pixel = AEPixel(static_cast<double>(x) / 16, static_cast<double>(y) / 8, 0.5, 0.5); };
	FxGripTileableEffect *effect = [host addEffect:@"Kernel on the Processor"];
	AEAssertImage([host renderEffect:effect frame:0], 2e-5, ^(NSInteger x, NSInteger y) { return AEPixel(1.25 - static_cast<double>(x) / 16, 1.25 - static_cast<double>(y) / 8, 0.75, 0.5); });
}

@end
