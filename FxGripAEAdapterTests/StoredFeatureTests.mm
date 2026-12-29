// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FeatureEffects.hpp"

using namespace aegrip;

@interface StoredFeatureTests : XCTestCase
@end

@implementation StoredFeatureTests {
	AETestHost *_host;
}

- (void)setUp
{
	NSString *name = [NSString stringWithFormat:@"FxGripAEAdapterTests-%@", NSUUID.UUID.UUIDString];
	fixtures::folder = std::filesystem::path([NSTemporaryDirectory() stringByAppendingPathComponent:name].UTF8String);
	std::filesystem::create_directories(fixtures::folder);
	fixtures::analysis = {};
	fixtures::analyzed = {};
	fixtures::analysisEnds = 0;
	fixtures::model = std::make_shared<fixtures::Model>();
	fixtures::simulated = 0;
	_host = [[AETestHost alloc] init];
	_host.painter = ^(simd_float4 *pixel, NSInteger, NSInteger) { *pixel = simd_make_float4(0.5F, 0.25F, 0.125F, 1); };
}

- (void)tearDown
{
	std::error_code ignored;
	std::filesystem::remove_all(fixtures::folder, ignored);
}

- (simd_float4)shownBy:(AETestHost *)host frame:(NSInteger)frame
{
	FxGripTilePixels *pixels = [host renderEffect:host.effect frame:frame];
	XCTAssertNotNil(pixels, @"%@", host.lastError);
	return [pixels pixelAtX:3 y:3];
}

#pragma mark Analysis

- (void)testAnAnalysisOfTheClipIsRefused
{
	AEInterface user;
	FxGripTileableEffect *effect = [_host addEffect:@"Analyzed"];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	AEClick(_host, 1);
	XCTAssertEqual(fixtures::analyzed.error.code(), ErrorCode::Unsupported);
	XCTAssertEqual(fixtures::analysisEnds, 1);
	XCTAssertEqual(user.messages.size(), 1u);
	XCTAssertTrue(user.messages.front().find("This application does not let the effect analyze the clip.") != std::string::npos);
	AEAssertPixel([self shownBy:_host frame:0], simd_make_float4(0, 0, 0, 1), 1e-6);
}

- (void)testAnAnalysisOfTheShownFrame
{
	AEInterface user;
	__weak FxGripTileableEffect *kept = nil;
	AETestHost *next = nil;
	@autoreleasepool {
		kept = [_host addEffect:@"Analyzed"];
		XCTAssertNotNil([_host renderEffect:_host.effect frame:4]);
		fixtures::analysis.first = fixtures::analysis.last = 4;
		AEClick(_host, 1);
		XCTAssertTrue(fixtures::analyzed.error.ok(), @"%s", fixtures::analyzed.error.describe().c_str());
		XCTAssertEqual(fixtures::analyzed.framesStored, 1);
		AEAssertPixel([self shownBy:_host frame:4], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
		AEAssertPixel([self shownBy:_host frame:5], simd_make_float4(0, 0, 0, 1), 1e-6);

		// A refused pass leaves the records that there are.
		fixtures::analysis = {};
		AEClick(_host, 1);
		XCTAssertFalse(fixtures::analyzed.error.ok());
		AEAssertPixel([self shownBy:_host frame:4], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
		next = [_host copyOfProject];
		[_host.parameters removeAllObjects];
	}
	AEWait();
	XCTAssertNil(kept);
	@autoreleasepool {
		[next openEffect:@"Analyzed"];
		AEAssertPixel([self shownBy:next frame:4], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
	}
}

#pragma mark Inference

- (void)testAModelRendersTheFrame
{
	[_host addEffect:@"Modelled"];
	fixtures::model->ready = false;
	AEAssertPixel([self shownBy:_host frame:0], simd_make_float4(0.5F, 0.25F, 0.125F, 1), 1e-6);
	NSData *waiting = _host.lastState;
	fixtures::model->ready = true;
	AEAssertPixel([self shownBy:_host frame:0], simd_make_float4(0.25F, 0.125F, 0.0625F, 1), 1e-6);
	// The host renders a frame again when its state changes.
	XCTAssertNotEqualObjects(waiting, _host.lastState);
	XCTAssertEqual(fixtures::model->runs.load(), 1);
	AEAssertPixel([self shownBy:_host frame:0], simd_make_float4(0.25F, 0.125F, 0.0625F, 1), 1e-6);
	XCTAssertEqual(fixtures::model->runs.load(), 1);
	_host[1].value = @[ @2 ];
	AEAssertPixel([self shownBy:_host frame:0], simd_make_float4(1, 0.5F, 0.25F, 1), 1e-6);
	XCTAssertEqual(fixtures::model->runs.load(), 2);
}

- (void)testAModelSeesTheWholeLayerForATile
{
	[_host addEffect:@"Modelled"];
	_host.painter = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { *pixel = simd_make_float4(static_cast<float>(x) / 16, static_cast<float>(y) / 8, 0, 1); };
	const FxRect tile = FxGripRectMake(5, 2, 9, 7);
	AEAssertImage([_host renderEffect:_host.effect frame:0 tile:&tile], 1e-6, ^(NSInteger x, NSInteger y) { return simd_make_float4(static_cast<float>(x) / 32, static_cast<float>(y) / 16, 0, 1); });
	XCTAssertNotNil([_host renderEffect:_host.effect frame:0]);
	XCTAssertEqual(fixtures::model->runs.load(), 1);
}

- (void)testAGeneratedClipBelongsToTheProject
{
	AETestHost *host = _host;
	AETestHost *next = nil;
	@autoreleasepool {
		[host addEffect:@"Modelled"];
		const simd_float4 before = [self shownBy:host frame:0];
		AEAssertPixel(before, simd_make_float4(0.25F, 0.125F, 0.0625F, 1), 1e-6);
		AEClick(host, 2);
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(fixtures::model->runs == 2); }));
		AEWait();
		AEAssertPixel([self shownBy:host frame:0], simd_make_float4(1, 1, 1, 1), 1e-6);
		// The next change of the user saves the clip.
		std::promise<void> open;
		fixtures::model->gate = open.get_future().share();
		open.set_value();
		AEChange(host, 1, @[ @1 ]);
		next = [host copyOfProject];
		[host.parameters removeAllObjects];
	}
	AEWait();
	@autoreleasepool {
		[next openEffect:@"Modelled"];
		AEAssertPixel([self shownBy:next frame:0], simd_make_float4(1, 1, 1, 1), 1e-6);
	}
}

- (void)testARunDoesNotKeepItsEffect
{
	const auto gate = std::make_shared<std::promise<void>>();
	fixtures::model->gate = gate->get_future().share();
	__weak FxGripTileableEffect *kept = nil;
	@autoreleasepool {
		kept = [_host addEffect:@"Modelled"];
		AEClick(_host, 2);
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(fixtures::model->runs == 1); }));
		[_host.parameters removeAllObjects];
		// An effect that ends waits for the run under way, as in an Adobe application.
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 5), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ gate->set_value(); });
	}
	XCTAssertNil(kept);
}

#pragma mark Simulated steps

- (void)testStepsComeBackWithTheProject
{
	AETestHost *next = nil;
	@autoreleasepool {
		[_host addEffect:@"Baked"];
		AEAssertPixel([self shownBy:_host frame:2], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
		AEAssertPixel([self shownBy:_host frame:4], simd_make_float4(0.5F, 0.5F, 0.5F, 1), 1e-6);
		AEAssertPixel([self shownBy:_host frame:4], simd_make_float4(0.5F, 0.5F, 0.5F, 1), 1e-6);
		XCTAssertEqual(fixtures::simulated.load(), 2);
		AEChange(_host, 2, @[ @YES ]);
		next = [_host copyOfProject];

		// A copy reads the saved steps, and its source keeps its own.
		AETestHost *copy = [_host copyOfProject];
		[copy openEffect:@"Baked"];
		AEAssertPixel([self shownBy:copy frame:2], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
		copy[1].value = @[ @0.25 ];
		AEAssertPixel([self shownBy:copy frame:2], simd_make_float4(0.5F, 0.5F, 0.5F, 1), 1e-6);
		XCTAssertEqual(fixtures::simulated.load(), 3);
		AEAssertPixel([self shownBy:_host frame:2], simd_make_float4(0.25F, 0.25F, 0.25F, 1), 1e-6);
		XCTAssertEqual(fixtures::simulated.load(), 3);
		[_host.parameters removeAllObjects];
		[copy.parameters removeAllObjects];
	}
	AEWait();
	@autoreleasepool {
		[next openEffect:@"Baked"];
		AEAssertPixel([self shownBy:next frame:4], simd_make_float4(0.5F, 0.5F, 0.5F, 1), 1e-6);
		XCTAssertEqual(fixtures::simulated.load(), 3);
	}
}

@end
