/*!
	@file       FxGripDeclaredTypeTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripDeclaredTypeTests
	@abstract   Tests that a parameter keeps the type and the value its record declares.
	@discussion Introduced in FxGrip 0.1.0. The tests run an effect in a host that keeps parameters in memory. They cover the parameter class of controls FxPlug reports as another type, on creation, on reopening, and with the stored records of older projects; own parameter types by name; and presets of custom values.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>
#import <FxGrip/FxGripAnalyzerParameter.h>
#import <FxGrip/FxGripPresetsParameter.h>
#import <FxGrip/FxGripStatusParameter.h>
#import <FxGrip/FxGripCurveSetData.h>
#import <FxGrip/FxGripPresetsAPI_v1.h>
#import <FxGrip/FxGripPreset.h>
#import <FxGrip/FxGripCustomParameter.h>
#import <FxGrip/FxGripTileableEffect+Analyze.h>
#import "FxGripMemoryHost.h"

static const FxParameterId kTypePresets = 1;
static const FxParameterId kTypeAnalyzer = 2;
static const FxParameterId kTypePercent = 3;
static const FxParameterId kTypeStatus = 4;
static const FxParameterId kTypeOwn = 5;
static const FxParameterId kTypeMenu = 6;
static const FxParameterId kTypeCurves = 7;
static const FxParameterId kTypeAdded = 8;

/*! A type of a plug-in's own. */
@interface FxGripDeclaredTypeParameter : FxGripCustomParameter
@end

@implementation FxGripDeclaredTypeParameter

+ (NSString *)parameterTypeString { return @"declaredTypeTest"; }
+ (FxParameterType)parameterType { return 5001; }
+ (NSSet<Class> *)customValueClasses { return [NSSet setWithObjects:NSMutableDictionary.class, NSDictionary.class, NSString.class, NSNumber.class, nil]; }

@end

/*! A type of a plug-in's own whose value is a curve set. */
@interface FxGripDeclaredCurvesParameter : FxGripCustomParameter
@end

@implementation FxGripDeclaredCurvesParameter

+ (NSString *)parameterTypeString { return @"declaredCurvesTest"; }
+ (FxParameterType)parameterType { return 5002; }
+ (NSSet<Class> *)customValueClasses { return [NSSet setWithObject:FxGripCurveSetData.class]; }

+ (NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(NSDictionary *)parameter
{
	return [[FxGripCurveSetData alloc] init];
}

@end

@interface FxGripDeclaredTypeEffect : FxGripTileableEffect
@property (nonatomic, assign) NSUInteger analyses;
@end

@implementation FxGripDeclaredTypeEffect

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		[self registerParameterType:FxGripDeclaredTypeParameter.class];
		[self registerParameterType:FxGripDeclaredCurvesParameter.class];
	}
	return self;
}

- (NSDictionary<NSString *, id> *)pluginProperties
{
	return @{
		kProPlugPlugIn_UuidProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F01",
		kProPlugPlugIn_ClassNameProperty: @"FxGripDeclaredTypeEffect",
		kProPlugPlugIn_GroupUUIDProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F02",
		kProPlugPlugInX_ManagedParameterDataProperty: @YES,
	};
}

- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	return [@[
		@{@"id": @(kTypePresets), @"type": kFxParameterType_Presets, @"name": @"Presets", @"presets": @"look"},
		@{@"id": @(kTypeAnalyzer), @"type": kFxParameterType_Analyzer, @"name": @"Analyze"},
		@{@"id": @(kTypePercent), @"type": kFxParameterType_Percent, @"name": @"Amount", @"default": @0.5},
		@{@"id": @(kTypeStatus), @"type": kFxParameterType_Status, @"name": @"Status"},
		@{@"id": @(kTypeOwn), @"type": @"declaredTypeTest", @"name": @"Own", @"default": @{@"size": @{@"x": @1, @"y": @2}, @"name": @"first"}},
		@{@"id": @(kTypeMenu), @"type": kFxParameterType_Menu, @"name": @"Menu", @"items": @[@"A", @"B"]},
		@{@"id": @(kTypeCurves), @"type": @"declaredCurvesTest", @"name": @"Curves"},
	] mutableCopy];
}

- (BOOL)hasAnalysis
{
	return YES;
}

- (BOOL)startForwardAnalysisAtLocation:(FxAnalysisLocation)location error:(NSError **)error
{
	self.analyses += 1;
	return YES;
}

@end

@interface FxGripDeclaredTypeTests : XCTestCase
@end

@implementation FxGripDeclaredTypeTests

- (void)checkClassesOf:(FxGripTileableEffect *)effect
{
	NSDictionary<NSNumber *, Class> *classes = @{
		@(kTypePresets): FxGripPresetsParameter.class,
		@(kTypeAnalyzer): FxGripAnalyzerParameter.class,
		@(kTypePercent): FxGripPercentParameter.class,
		@(kTypeStatus): FxGripStatusParameter.class,
		@(kTypeOwn): FxGripDeclaredTypeParameter.class,
		@(kTypeMenu): FxGripMenuParameter.class,
		@(kTypeCurves): FxGripDeclaredCurvesParameter.class,
	};
	for (NSNumber *pid in classes) {
		XCTAssertEqualObjects([(NSObject *)effect[pid.integerValue] class], classes[pid], @"parameter %@", pid);
	}
}

#pragma mark Declared types

/*! @abstract The host reports a presets menu as a menu and an analyzer as a button; the parameter objects have the declared classes. */
- (void)testCreatedParametersHaveTheirDeclaredClass
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	[self checkClassesOf:host.effect];
	XCTAssertEqualObjects(host.records[@(kTypePresets)].kind, @"popup");
	XCTAssertEqualObjects(host.records[@(kTypeAnalyzer)].kind, @"button");
}

/*! @abstract A click on the analyzer button of an added parameter starts the analysis. */
- (void)testTheAnalyzerButtonStartsAnAnalysis
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	SEL selector = NSSelectorFromString([host valueOf:kTypeAnalyzer]);
	XCTAssertTrue([host.effect respondsToSelector:selector]);
	void (*click)(id, SEL) = (void (*)(id, SEL))[host.effect methodForSelector:selector];
	click(host.effect, selector);
	XCTAssertEqual(((FxGripDeclaredTypeEffect *)host.effect).analyses, 1u);
}

/*! @abstract A reopened instance builds the same classes from the records the first one stored. */
- (void)testReopenedParametersHaveTheirDeclaredClass
{
	FxGripMemoryHost *first = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	// A change writes the records, those of the add pass included.
	[first.effect.parameterData setObject:@1 forKey:@"note" toParameter:kTypeMenu];
	[first.effect.notifier postNotificationName:FxGripTileableEffectFlushName object:first.effect];
	XCTAssertGreaterThan([[first valueOf:kFxParameterId_ParameterData] count], 0u);

	FxGripMemoryHost *second = [FxGripMemoryHost hostWithEffect:FxGripDeclaredTypeEffect.class reopening:first];
	[self checkClassesOf:second.effect];
}

/*! @abstract Records of an older project carry the types of the host controls and still load. */
- (void)testStoredRecordsWithHostTypesLoad
{
	FxGripMemoryHost *first = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	first.records[@(kFxParameterId_ParameterData)].value = @{
		@(kTypePresets): @{@"id": @(kTypePresets), @"type": kFxParameterType_Menu, @"name": @"Presets"},
		@(kTypeAnalyzer): @{@"id": @(kTypeAnalyzer), @"type": kFxParameterType_PushButton, @"name": @"Analyze"},
		@(kTypePercent): @{@"id": @(kTypePercent), @"type": kFxParameterType_Percent, @"name": @"Amount"},
		@(kTypeStatus): @{@"id": @(kTypeStatus), @"type": kFxParameterType_Custom, @"name": @"Status"},
		@(kTypeOwn): @{@"id": @(kTypeOwn), @"type": kFxParameterType_Custom, @"name": @"Own"},
		@(kTypeMenu): @{@"id": @(kTypeMenu), @"type": kFxParameterType_Menu, @"name": @"Menu"},
		@(kTypeCurves): @{@"id": @(kTypeCurves), @"type": kFxParameterType_Custom, @"name": @"Curves"},
	};
	FxGripMemoryHost *second = [FxGripMemoryHost hostWithEffect:FxGripDeclaredTypeEffect.class reopening:first];
	[self checkClassesOf:second.effect];
}

/*! @abstract A control added while the effect runs keeps its FxGrip class, also after a reopening. */
- (void)testAControlAddedAtRuntimeKeepsItsClass
{
	FxGripMemoryHost *first = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	XCTAssertTrue([first.effect.apiManager.customCreationAPIv1 addStatusWithName:@"Added" parameterID:kTypeAdded state:1 label:@"Ready" parameterFlags:kFxParameterFlag_DEFAULT]);
	XCTAssertEqualObjects([(NSObject *)first.effect[(NSInteger)kTypeAdded] class], FxGripStatusParameter.class);

	[first.effect.notifier postNotificationName:FxGripTileableEffectFlushName object:first.effect];
	FxGripMemoryHost *second = [FxGripMemoryHost hostWithEffect:FxGripDeclaredTypeEffect.class reopening:first];
	XCTAssertEqualObjects([(NSObject *)second.effect[(NSInteger)kTypeAdded] class], FxGripStatusParameter.class);
}

/*! @abstract A registered type's name in a record creates the parameter, with the record's default. */
- (void)testAnOwnTypeNameCreatesItsParameter
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	XCTAssertEqualObjects(host.records[@(kTypeOwn)].kind, @"custom");
	XCTAssertEqualObjects([host valueOf:kTypeOwn], (@{@"size": @{@"x": @1, @"y": @2}, @"name": @"first"}));
	XCTAssertEqualObjects([host valueOf:kTypeCurves], [[FxGripCurveSetData alloc] init]);
	XCTAssertEqualObjects([[host valueOf:kTypeCurves] class], FxGripCurveSetData.class);
}

#pragma mark Presets of custom values

- (FxGripPreset *)presetWithValues:(NSDictionary *)values
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.parameterValues = values;
	return preset;
}

- (nullable NSError *)apply:(FxGripPreset *)preset to:(FxGripMemoryHost *)host
{
	return [host.effect.apiManager.presetsAPIv1 setPreset:preset options:kFxParameterPreset_IgnoreCompatibility atTime:kCMTimeZero];
}

/*! @abstract A preset reaches a parameter of an own class, and merges a part of its value. */
- (void)testAPresetMergesIntoAnOwnTypesValue
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	XCTAssertNil([self apply:[self presetWithValues:@{@"5": @{@"size": @{@"x": @9}}}] to:host]);
	XCTAssertEqualObjects([host valueOf:kTypeOwn], (@{@"size": @{@"x": @9, @"y": @2}, @"name": @"first"}));
}

/*! @abstract A preset that replaces leaves nothing of the old value. */
- (void)testAReplacingPresetReplacesTheValue
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	FxGripPreset *preset = [self presetWithValues:@{@"5": @{@"size": @{@"x": @9}}}];
	preset.replacesCustomValues = YES;
	XCTAssertNil([self apply:preset to:host]);
	XCTAssertEqualObjects([host valueOf:kTypeOwn], (@{@"size": @{@"x": @9}}));

	FxGripPreset *read = [[FxGripPreset alloc] initWithPresetDictionary:preset.presetDictionary];
	XCTAssertTrue(read.replacesCustomValues, @"the file keeps the setting");
}

/*! @abstract The value keeps its class through a merge and a replacement. */
- (void)testAPresetKeepsTheClassOfTheValue
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	XCTAssertNil([self apply:[self presetWithValues:@{@"7": @{@"note": @1}}] to:host]);
	XCTAssertEqualObjects([[host valueOf:kTypeCurves] class], FxGripCurveSetData.class);

	FxGripPreset *preset = [self presetWithValues:@{@"7": @{@"other": @2}}];
	preset.replacesCustomValues = YES;
	XCTAssertNil([self apply:preset to:host]);
	XCTAssertEqualObjects([[host valueOf:kTypeCurves] class], FxGripCurveSetData.class);
	XCTAssertNil([host valueOf:kTypeCurves][@"note"]);
	XCTAssertEqualObjects([host valueOf:kTypeCurves][@"other"], @2);
}

/*! @abstract A captured preset holds the values of own types, none of the framework's records, and restores them whole. */
- (void)testAGeneratedPresetRestoresTheValues
{
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripDeclaredTypeEffect.class];
	FxGripPreset *preset = nil;
	XCTAssertNil([host.effect.apiManager.presetsAPIv1 generatePreset:&preset fromLabel:@"Saved"]);
	XCTAssertEqualObjects(preset.parameterValues[@"5"], (@{@"size": @{@"x": @1, @"y": @2}, @"name": @"first"}));
	XCTAssertEqualObjects(preset.parameterValues[@"3"], @0.5);
	XCTAssertNil(preset.parameterValues[@"9998"]);
	XCTAssertNil(preset.parameterValues[@"4"], @"a status only shows");
	XCTAssertTrue(preset.replacesCustomValues);
	XCTAssertTrue([NSPropertyListSerialization propertyList:preset.presetDictionary isValidForFormat:NSPropertyListXMLFormat_v1_0]);

	host.records[@(kTypeOwn)].value = [@{@"extra": @YES} mutableCopy];
	XCTAssertNil([self apply:preset to:host]);
	XCTAssertEqualObjects([host valueOf:kTypeOwn], (@{@"size": @{@"x": @1, @"y": @2}, @"name": @"first"}));
}

@end
