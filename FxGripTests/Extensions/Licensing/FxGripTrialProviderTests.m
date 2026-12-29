/*!
	@file       FxGripTrialProviderTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTrialProviderTests
	@abstract   Tests of the trial provider, the settings a provider gets, and the held status.
	@discussion The first use lies in user defaults of its own, so a test sets its date.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>

@interface FxGripTrialTestEffect : FxGripTileableEffect
@property (nonatomic, strong) id licensingRecord;
@end

@implementation FxGripTrialTestEffect

- (NSDictionary<NSString *, id> *)pluginProperties
{
	return self.licensingRecord != nil ? @{kProPlugPlugInX_LicensingProperty: self.licensingRecord} : @{};
}

@end

@interface FxGripTrialProviderTests : XCTestCase
@property (nonatomic, strong) NSUserDefaults *defaults;
@property (nonatomic, copy) NSString *suite;
@end

@implementation FxGripTrialProviderTests

- (void)setUp
{
	[super setUp];
	self.suite = [@"FxGripTrialProviderTests." stringByAppendingString:NSUUID.UUID.UUIDString];
	self.defaults = [[NSUserDefaults alloc] initWithSuiteName:self.suite];
}

- (void)tearDown
{
	[self.defaults removePersistentDomainForName:self.suite];
	[super tearDown];
}

- (void)setDaysAgo:(double)days forKey:(NSString *)key
{
	[self.defaults setObject:[NSDate dateWithTimeIntervalSinceNow:-days * 86400] forKey:key];
}

/*! @abstract A trial starts with the first question and ends after its days. */
- (void)testATrialEndsAfterItsDays
{
	FxGripTrialProvider *provider = [[FxGripTrialProvider alloc] initWithDays:10 defaults:self.defaults];
	XCTAssertEqual([provider licenseStatusForProduct:@"p"], FxGripLicenseStatusTrial);
	XCTAssertEqualWithAccuracy([provider remainingDaysForProduct:@"p"], 10, 0.01);
	[self setDaysAgo:9 forKey:@"FxGripTrialFirstUse-p"];
	XCTAssertEqual([provider licenseStatusForProduct:@"p"], FxGripLicenseStatusTrial);
	XCTAssertEqualWithAccuracy([provider entitlementForProduct:@"p"].expiresAt.timeIntervalSinceNow, 86400, 60);
	[self setDaysAgo:11 forKey:@"FxGripTrialFirstUse-p"];
	XCTAssertEqual([provider licenseStatusForProduct:@"p"], FxGripLicenseStatusExpired);
	XCTAssertEqual([provider remainingDaysForProduct:@"p"], 0);
	XCTAssertEqual([provider licenseStatusForProduct:@"other"], FxGripLicenseStatusTrial);
}

/*! @abstract A clock that is set back does not give days back. */
- (void)testAClockSetBackDoesNotExtendATrial
{
	FxGripTrialProvider *provider = [[FxGripTrialProvider alloc] initWithDays:10 defaults:self.defaults];
	[self setDaysAgo:2 forKey:@"FxGripTrialFirstUse-p"];
	[self setDaysAgo:-20 forKey:@"FxGripTrialLastSeen-p"];
	XCTAssertEqual([provider licenseStatusForProduct:@"p"], FxGripLicenseStatusExpired);
}

/*! @abstract The record's settings reach the provider, and a record that names it alone has the default. */
- (void)testTheRecordSetsTheDays
{
	FxGripTrialTestEffect *effect = [[FxGripTrialTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.licensingRecord = @{kFxGripLicensingProperty_Provider: @"trial", kFxGripLicensingProperty_TrialDays: @30};
	FxGripTrialProvider *provider = (FxGripTrialProvider *)[effect newLicensingExtension].provider;
	XCTAssertTrue([provider isKindOfClass:FxGripTrialProvider.class]);
	XCTAssertEqual(provider.days, 30);
	effect.licensingRecord = @"trial";
	provider = (FxGripTrialProvider *)[effect newLicensingExtension].provider;
	XCTAssertEqual(provider.days, kFxGripTrialDefaultDays);
}

/*! @abstract The debug menu's status stands in place of the provider's until it is taken away. */
- (void)testAHeldStatusStandsForTheProviders
{
	FxGripTrialProvider *provider = [[FxGripTrialProvider alloc] initWithDays:10 defaults:self.defaults];
	FxGripTrialTestEffect *effect = [[FxGripTrialTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	FxGripLicensing *licensing = [[FxGripLicensing alloc] initWithProvider:provider];
	[licensing extLoadWithEffect:(id)effect];
	XCTAssertEqual(licensing.licenseStatus, FxGripLicenseStatusTrial);
	XCTAssertTrue([licensing setDebugStatus:@(FxGripLicenseStatusExpired)]);
	XCTAssertEqual(licensing.licenseStatus, FxGripLicenseStatusExpired);
	XCTAssertTrue([licensing setDebugStatus:nil]);
	XCTAssertEqual(licensing.licenseStatus, FxGripLicenseStatusTrial);
}

@end
