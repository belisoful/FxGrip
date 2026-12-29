/*!
	@file       FxGripCxxLinkTests.mm
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripCxxLinkTests
	@abstract   Tests that Objective-C++ links the C functions of the public headers.
	@discussion The file includes <numbers> after FxGrip, which a public macro without a prefix would break.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>
#import <FxGrip/FxGripTileableEffect+Timing.h>
#import <FxGrip/FxTileImage+FxGrip.h>
#import <FxGrip/SCNCamera+FxGrip.h>
#include <numbers>

@interface FxGripCxxLinkTests : XCTestCase
@end

@implementation FxGripCxxLinkTests

/*! @abstract One function or more of every public header that has any. */
- (void)testCFunctionsLink
{
	FxRect rect = FxGripRectMake(1, 2, 5, 8);
	XCTAssertEqual(FxGripRectWidth(rect), 4);
	XCTAssertEqual(CGRectGetHeight(FxGripRectToCGRect(rect)), 6);
	XCTAssertEqualWithAccuracy(FxGripLinearToSRGB(FxGripSRGBToLinear(0.5f)), 0.5f, 1e-5);
	XCTAssertEqual(FxGripPixelFormatComponents(FxGripPixelFormatGrayAlpha8U), 2u);
	XCTAssertTrue(FxGripHostBundleIdentifierIsMotion(@"com.apple.motionapp"));
	XCTAssertEqual(floorWithNearest(2.99999), 3);
	XCTAssertEqual(CMTimeGetSeconds(FxGripTimeByOffsettingFrames(kCMTimeZero, 3, CMTimeMake(1, 30))), 0.1);
	FxMatrix44 *identity = [[FxMatrix44 alloc] init];
	XCTAssertEqual(CGRectGetWidth(FxGripImageRectForPixelBounds(rect, identity)), 4);
	XCTAssertEqual(FxGripFocusDistance(simd_make_float3(0, 0, 0), simd_make_float3(0, 3, 4)), 5);
	XCTAssertNotEqual(FxGripProjectionMatrixFromFrustum(-1, 1, -1, 1, 1, 10).columns[0].x, 0);
	XCTAssertEqual(FxGripParticleRand(1, 2, 3), FxGripParticleRand(1, 2, 3));
	float coverage = 0;
	const CGPoint square[] = {{0, 0}, {4, 0}, {4, 4}, {0, 4}};
	FxGripPathFillCoverage(square, 4, CGSizeZero, 2, 2, 1, 1, &coverage);
	XCTAssertEqual(coverage, 1);
}

/*! @abstract The golden ratio has a name that leaves `phi` to C++. */
- (void)testPhiIsFree
{
	XCTAssertEqual(kFxGripPhi, std::numbers::phi);
}

@end
