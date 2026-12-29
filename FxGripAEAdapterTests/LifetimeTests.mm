// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

/*! An effect without the adapter. */
@interface LifetimeTestsPlainEffect : FxGripTileableEffect
@end

@implementation LifetimeTestsPlainEffect

- (BOOL)addParametersWithError:(NSError **)error
{
	[self.apiManager.paramCreateAPIv5 addFloatSliderWithName:@"Amount" parameterID:1 defaultValue:1 parameterMin:0 parameterMax:1 sliderMin:0 sliderMax:1 delta:0.1 parameterFlags:0];
	return [super addParametersWithError:error];
}

@end

@interface LifetimeTests : XCTestCase
@end

@implementation LifetimeTests

- (BOOL)staysAlive:(Class)effectClass addingParameters:(BOOL)addsParameters
{
	AETestHost *host = [[AETestHost alloc] init];
	__weak FxGripTileableEffect *kept = nil;
	@autoreleasepool {
		FxGripTileableEffect *effect = [[effectClass alloc] initWithAPIManager:host];
		kept = effect;
		host.effect = effect;
		NSError *error = nil;
		XCTAssertTrue(!addsParameters || [effect addParametersWithError:&error]);
		AEWait();
	}
	AEWait();
	return kept != nil;
}

- (void)testAnEffectGoesAwayWithItsHost
{
	Class adapted = [AETestHost classOfEffect:@"Skeleton (AEGrip)"];
	XCTAssertFalse([self staysAlive:LifetimeTestsPlainEffect.class addingParameters:NO]);
	XCTAssertFalse([self staysAlive:adapted addingParameters:NO]);
	XCTAssertFalse([self staysAlive:LifetimeTestsPlainEffect.class addingParameters:YES]);
	XCTAssertFalse([self staysAlive:adapted addingParameters:YES]);
}

@end
