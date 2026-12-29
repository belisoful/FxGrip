/*!
	@file       FxGripReservedParameterTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-29
	@header     FxGripReservedParameterTests
	@abstract   Tests that the parameters FxGrip adds on its own do not share a number.
	@discussion Introduced in FxGrip 0.1.0. An effect with licensing and an About menu runs in a host that keeps parameters in memory.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>
#import <FxGrip/FxGripAboutMenu.h>
#import <FxGrip/FxGripLicensing.h>
#import <FxGrip/FxGripMLClip.h>
#import <FxGrip/FxGripPhysicsBake.h>
#import "FxGripMemoryHost.h"

static NSString *const kReservedTestProvider = @"reservedParameterTest";

/*! A store that offers everything that adds a parameter. */
@interface FxGripReservedTestProvider : NSObject <FxGripLicensingProvider>
@end

static NSMutableArray<NSString *> *FxGripReservedTestActions;
static FxGripLicenseStatus FxGripReservedTestStatus;

@implementation FxGripReservedTestProvider
- (NSString *)providerName { return kReservedTestProvider; }
- (BOOL)isAvailable { return YES; }
- (FxGripLicenseStatus)licenseStatusForProduct:(NSString *)productID { return FxGripReservedTestStatus; }
- (void)startObservingProduct:(NSString *)productID handler:(FxGripLicenseStatusHandler)handler { handler(FxGripReservedTestStatus); }
- (void)stopObservingProduct:(NSString *)productID {}
- (BOOL)showLicenseEntryForProduct:(NSString *)productID { [FxGripReservedTestActions addObject:@"enter"]; return YES; }
- (void)deactivateLicenseForProduct:(NSString *)productID completion:(void (^)(FxGripLicenseStatus status, NSError *error))completion
{
	[FxGripReservedTestActions addObject:@"deactivate"];
}
@end

@interface FxGripReservedTestEffect : FxGripTileableEffect
@end

@implementation FxGripReservedTestEffect

- (NSDictionary<NSString *, id> *)pluginProperties
{
	return @{
		kProPlugPlugIn_UuidProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F11",
		kProPlugPlugIn_ClassNameProperty: @"FxGripReservedTestEffect",
		kProPlugPlugIn_GroupUUIDProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F12",
		kProPlugPlugInX_LicensingProperty: @{ kFxGripLicensingProperty_Provider: kReservedTestProvider, kFxGripLicensingProperty_ProductID: @YES },
		kProPlugPlugInX_AboutMenuProperty: @{
			FxGripAboutMenuNameKey: @"About",
			FxGripAboutMenuItemsKey: @[ @{ FxGripAboutEntryLabelKey: @"Version 1", FxGripAboutEntryKindKey: FxGripAboutEntryKindText },
										@{ FxGripAboutEntryLabelKey: @"Made with FxGrip", FxGripAboutEntryKindKey: FxGripAboutEntryKindText } ],
		},
	};
}

- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	return [@[ @{@"id": @1, @"type": kFxParameterType_Percent, @"name": @"Amount", @"default": @0.5} ] mutableCopy];
}

@end

/*! Saves a clip and a simulation too, as the ML and physics effects do. */
@interface FxGripReservedDataTestEffect : FxGripReservedTestEffect
@end

@implementation FxGripReservedDataTestEffect

- (NSMutableArray<id<FxGripExtension>> *)loadExtensions
{
	NSMutableArray<id<FxGripExtension>> *extensions = [super loadExtensions];
	[extensions addObject:self.newMLClipExtension];
	[extensions addObject:self.newPhysicsBakeExtension];
	return extensions;
}

@end

@interface FxGripReservedParameterTests : XCTestCase
@end

@implementation FxGripReservedParameterTests

- (void)setUp
{
	[super setUp];
	FxGripReservedTestActions = [NSMutableArray array];
	FxGripReservedTestStatus = FxGripLicenseStatusLicensed;
	[FxGripLicensing registerProviderClass:FxGripReservedTestProvider.class forName:kReservedTestProvider];
}

/*! @abstract The numbers of the licensing parameters end before the first number of another extension. */
- (void)testTheLicensingNumbersAreItsOwn
{
	NSDictionary<NSNumber *, NSString *> *others = @{
		@(kFxParameterId_MLClip): @"the clip of an ML effect", @(kFxParameterId_AboutMenu): @"the About menu",
		@(kFxParameterId_PhysicsBake): @"the physics bake", @(kFxParameterId_MLCache): @"the ML cache",
		@(kFxParameterId_AnalysisData): @"the analysis data", @(kFxParameterId_InstanceMeta): @"the metadata",
		@(kFxParameterId_DebugActivator): @"the debug activator", @(kFxParameterId_DebugMenu): @"the debug menu",
		@(kFxParameterId_ParameterData): @"the parameter data", @(kFxParameterId_ApplePluginData): @"Apple's data",
	};
	for (NSInteger offset = 0; offset <= kParameterLicensingWatermarkTrialOffset; offset++) {
		XCTAssertNil(others[@(kFxParameterId_Licensing + offset)], @"licensing offset %ld", (long)offset);
	}
}

/*! @abstract Each parameter of an effect with licensing and an About menu has a number of its own. */
- (void)testLicensingAndTheAboutMenuFitIntoOneEffect
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripReservedTestEffect.class];
	NSArray<NSString *> *names = [host.records.allValues valueForKey:@"name"];
	XCTAssertTrue([names containsObject:@"About"]);
	XCTAssertTrue([names containsObject:@"Deactivate This Machine"]);
}

/*! @abstract A choice in the About menu does not give the license of this machine back. */
- (void)testAChoiceInTheAboutMenuLeavesTheLicenseAlone
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripReservedTestEffect.class];
	[host changeValue:@1 of:kFxParameterId_AboutMenu];
	XCTAssertEqualObjects(FxGripReservedTestActions, @[]);
}

/*! @abstract The About menu stays visible while the product has no license. */
- (void)testTheAboutMenuShowsWithoutALicense
{
	FxGripReservedTestStatus = FxGripLicenseStatusUnlicensed;
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripReservedTestEffect.class];
	XCTAssertEqual(host.records[@(kFxParameterId_AboutMenu)].flags & kFxParameterFlag_HIDDEN, 0u);
}

/*! @abstract An effect that saves a clip and a simulation keeps all of its licensing parameters. */
- (void)testLicensingFitsBesideSavedClipsAndSimulations
{
	FxGripReservedTestStatus = FxGripLicenseStatusUnlicensed;
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripReservedDataTestEffect.class];
	NSArray<NSString *> *names = [host.records.allValues valueForKey:@"name"];
	for (NSString *name in @[ @"About", @"Enter License\u2026", @"Deactivate This Machine", @"Trial Watermark" ]) {
		XCTAssertTrue([names containsObject:name], @"%@", name);
	}
	XCTAssertEqualObjects(host.records[@(kFxParameterId_MLClip)].kind, @"custom");
	XCTAssertEqualObjects(host.records[@(kFxParameterId_PhysicsBake)].kind, @"custom");
	XCTAssertNotEqual(host.records[@(kFxParameterId_MLClip)].flags & kFxParameterFlag_HIDDEN, 0u);
}

@end
