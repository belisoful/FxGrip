/*!
	@file       FxGripShutterTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShutterTests
	@abstract   Verifies the samples of a shutter, their times, and the parameters that set it.
	@discussion Introduced in FxGrip 0.1.0. The expected samples are those of OfxGrip's Shutter for the same
	            settings. A stub retrieval API answers each parameter by its ID.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripShutter.h>
#import <FxGrip/FxGripTileableEffect.h>
#import "FxGripParameterClassTestSupport.h"

/*! Answers each parameter from a dictionary. */
@interface FxGripShutterTestRetrievalAPI : FxGripParamClassTestRetrievalAPI
@property (nonatomic, copy) NSDictionary<NSNumber *, NSNumber *> *values;
@end

@implementation FxGripShutterTestRetrievalAPI

- (BOOL)getFloatValue:(double *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*value = self.values[@(parameterID)].doubleValue;
	return YES;
}

- (BOOL)getIntValue:(int *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*value = self.values[@(parameterID)].intValue;
	return YES;
}

@end

@interface FxGripShutterTestEffect : FxGripTileableEffect
@property (nonatomic, strong, nullable) id stubAPIManager;
@end

@implementation FxGripShutterTestEffect

- (id)apiManager
{
	return self.stubAPIManager ?: [super apiManager];
}

@end

@interface FxGripShutterTests : XCTestCase
@end

@implementation FxGripShutterTests

/*! @abstract The samples lie at the middle of equal parts of the open time in each phase. */
- (void)testTheSamplesOfEachPhase
{
	const struct { double length; FxGripShutterPhase phase; double offset; NSInteger samples; NSArray *__unsafe_unretained offsets; } cases[] = {
		{ 1.0, FxGripShutterPhaseCentered, 9.0, 2, @[ @-0.25, @0.25 ] },
		{ 2.0, FxGripShutterPhaseCentered, 0.0, 4, @[ @-0.75, @-0.25, @0.25, @0.75 ] },
		{ 1.0, FxGripShutterPhaseStart, 9.0, 2, @[ @0.25, @0.75 ] },
		{ 1.0, FxGripShutterPhaseEnd, 9.0, 2, @[ @-0.75, @-0.25 ] },
		{ 1.0, FxGripShutterPhaseCustom, 2.0, 2, @[ @2.25, @2.75 ] },
		{ 1.0, (FxGripShutterPhase)17, 0.0, 1, @[ @0.0 ] },
		{ 1.0, FxGripShutterPhaseStart, 0.0, -3, @[ @0.5 ] },
		{ 0.0, FxGripShutterPhaseCustom, 2.0, 8, @[ @0.0 ] },
		{ -1.0, FxGripShutterPhaseEnd, 0.0, 8, @[ @0.0 ] },
		{ NAN, FxGripShutterPhaseEnd, 0.0, 8, @[ @0.0 ] },
	};
	for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
		FxGripShutter *shutter = [FxGripShutter shutterWithLength:cases[index].length phase:cases[index].phase
														   offset:cases[index].offset samples:cases[index].samples];
		XCTAssertEqualObjects(shutter.sampleOffsets, cases[index].offsets, @"case %zu", index);
	}
	XCTAssertEqualWithAccuracy([FxGripShutter lengthForAngle:M_PI], 0.5, 1e-12);
}

/*! @abstract The time of a sample is the frame's time moved by its offset. */
- (void)testTheTimeOfASample
{
	const CMTime frame = CMTimeMake(1001 * 10, 30000), duration = CMTimeMake(1001, 30000);
	FxGripShutter *half = [FxGripShutter shutterWithLength:1.0 phase:FxGripShutterPhaseStart offset:0.0 samples:1];
	XCTAssertEqualWithAccuracy(CMTimeGetSeconds([half timeOfSampleAtIndex:0 frameTime:frame frameDuration:duration]), 1001.0 * 10.5 / 30000.0, 1e-8);

	FxGripShutter *whole = [FxGripShutter shutterWithLength:2.0 phase:FxGripShutterPhaseEnd offset:0.0 samples:1];
	XCTAssertEqual(CMTimeCompare([whole timeOfSampleAtIndex:0 frameTime:frame frameDuration:duration], CMTimeMake(1001 * 9, 30000)), 0);
}

/*! @abstract The four parameters hold the shutter as their default, and the shutter reads back from them. */
- (void)testTheParametersSetTheShutter
{
	FxGripShutter *preset = [FxGripShutter shutterWithLength:0.5 phase:FxGripShutterPhaseCentered offset:0.0 samples:80];
	NSArray<NSDictionary *> *configuration = [preset parametersConfigurationWithFirstID:20 maximumSamples:64];
	XCTAssertEqualObjects([configuration valueForKey:kFxParameterProperty_Id], (@[ @20, @21, @22, @23 ]));
	XCTAssertEqualObjects([configuration valueForKey:kFxParameterProperty_Default], (@[ @0.5, @0, @0.0, @64 ]));
	XCTAssertEqualObjects(configuration[2][kFxParameterProperty_Flags], @[ @"disabled" ]);

	FxGripShutter *custom = [FxGripShutter shutterWithLength:0.5 phase:FxGripShutterPhaseCustom offset:-0.25 samples:8];
	XCTAssertEqualObjects([custom parametersConfigurationWithFirstID:20 maximumSamples:64][2][kFxParameterProperty_Flags], @[]);

	FxGripShutterTestEffect *effect = [FxGripShutterTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	XCTAssertNil([FxGripShutter shutterOfEffect:effect firstID:20 atTime:kCMTimeZero]);
	for (NSDictionary *record in configuration) {
		[effect.notifier postNotificationName:FxGripNotifyAPI_ParameterAddName object:effect userInfo:record];
	}
	FxGripParamClassTestAPIManager *manager = [FxGripParamClassTestAPIManager new];
	FxGripShutterTestRetrievalAPI *retrieval = [FxGripShutterTestRetrievalAPI new];
	retrieval.values = @{ @20: @3.0, @21: @(FxGripShutterPhaseCustom), @22: @-1.0, @23: @3 };
	manager.paramGetAPIv6 = retrieval;
	effect.stubAPIManager = manager;

	FxGripShutter *shutter = [FxGripShutter shutterOfEffect:effect firstID:20 atTime:kCMTimeZero];
	XCTAssertEqualObjects(shutter.sampleOffsets, (@[ @-0.5, @0.5, @1.5 ]));
	XCTAssertNil([FxGripShutter shutterOfEffect:effect firstID:21 atTime:kCMTimeZero], @"the IDs have to hold the four types");
}

@end
