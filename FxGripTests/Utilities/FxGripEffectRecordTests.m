/*!
	@file       FxGripEffectRecordTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripEffectRecordTests
	@abstract   Tests of effects written as their record alone, on a host kept in memory.
	@discussion Each effect declares parameters, and the tests read them as a host, a render, and a custom view do.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>
#import <FxGrip/FxGripRegression.h>
#import "FxGripMemoryHost.h"

@interface FxGripRecordEffect : FxGripTileableEffect <FxCustomParameterViewHost_v2>
@end

static NSArray<NSDictionary *> *gRecords = nil;

@implementation FxGripRecordEffect

- (NSDictionary<NSString *, id> *)pluginProperties
{
	return @{
		kProPlugPlugIn_UuidProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F01",
		kProPlugPlugIn_ClassNameProperty: self.className,
		kProPlugPlugIn_GroupUUIDProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F02",
	};
}

- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	return [gRecords mutableCopy];
}

@end

@interface FxGripManagedRecordEffect : FxGripRecordEffect
@end

@implementation FxGripManagedRecordEffect

- (NSDictionary<NSString *, id> *)pluginProperties
{
	NSMutableDictionary *properties = [super.pluginProperties mutableCopy];
	properties[kProPlugPlugInX_ManagedParameterDataProperty] = @YES;
	return properties;
}

@end

@interface FxGripEffectRecordTests : XCTestCase
@end

@implementation FxGripEffectRecordTests

- (FxGripMemoryHost *)hostWithRecords:(NSArray<NSDictionary *> *)records
{
	gRecords = records;
	return [FxGripMemoryHost hostWithNewEffect:FxGripRecordEffect.class];
}

- (NSCoder *)stateOf:(FxGripMemoryHost *)host
{
	NSData *state = nil;
	NSError *error = nil;
	XCTAssertTrue([host.effect pluginState:&state atTime:kCMTimeZero quality:kFxQuality_HIGH error:&error], @"%@", error);
	NSKeyedUnarchiver *coder = [NSKeyedUnarchiver.alloc initForReadingFromData:state error:&error];
	XCTAssertNotNil(coder, @"%@", error);
	coder.requiresSecureCoding = NO;
	return coder;
}

#pragma mark What the host refuses

/*! @abstract The parameter data comes before the end of a group, which has the same ID in FxPlug. */
- (void)testTheParameterDataComesBeforeTheEndOfAGroup
{
	gRecords = @[
		@{@"id": @1, @"type": kFxParameterType_Group, @"name": @"Group"},
		@{@"id": @2, @"type": kFxParameterType_Float, @"name": @"Amount", @"parentid": @1},
	];
	FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripManagedRecordEffect.class];
	XCTAssertEqualObjects([host.parameterIDs subarrayWithRange:NSMakeRange(0, 3)], (@[@(kFxParameterId_ParameterData), @1, @2]));
}

/*! @abstract A slider reaches a default outside the range its record names. */
- (void)testASliderReachesItsDefault
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_Float, @"name": @"Above", @"default": @4, @"maximum": @100, @"slidermin": @0, @"slidermax": @2},
		@{@"id": @2, @"type": kFxParameterType_Integer, @"name": @"Below", @"default": @1, @"maximum": @100, @"slidermin": @5, @"slidermax": @20},
		@{@"id": @3, @"type": kFxParameterType_Percent, @"name": @"Percent", @"default": @2, @"maximum": @10, @"slidermin": @0, @"slidermax": @1},
	]];
	XCTAssertEqualObjects([host valueOf:1], @4);
	XCTAssertEqualObjects([host valueOf:2], @1);
	XCTAssertEqualObjects([host valueOf:3], @2);
}

#pragma mark Record problems

/*! @abstract Each key FxGrip does not read is named, and a correct record has no problem. */
- (void)testRecordProblems
{
	NSDictionary *good = @{@"id": @1, @"type": kFxParameterType_Float, @"name": @"A", @"default": @1, @"minimum": @0, @"maximum": @2};
	XCTAssertEqualObjects([FxGripParameterUtility problemsOfParameter:good], @[]);

	NSMutableDictionary *record = [good mutableCopy];
	record[@"defualt"] = @1;
	XCTAssertEqual([FxGripParameterUtility problemsOfParameter:record].count, 1u);

	record = [good mutableCopy];
	record[@"Maximum"] = @1;
	NSString *problem = [FxGripParameterUtility problemsOfParameter:record].firstObject;
	XCTAssertTrue([problem containsString:@"\"maximum\""], @"%@", problem);

	record = [good mutableCopy];
	record[@"items"] = @[@"a"];
	XCTAssertEqual([FxGripParameterUtility problemsOfParameter:record].count, 1u);

	NSDictionary *color = @{@"id": @1, @"type": kFxParameterType_RGB, @"name": @"A", @"default": @"green"};
	XCTAssertEqual([FxGripParameterUtility problemsOfParameter:color].count, 1u);
}

/*! @abstract A warning is logged the first time only. */
- (void)testAWarningIsLoggedOnce
{
	NSString *warning = NSUUID.UUID.UUIDString;
	XCTAssertTrue([FxGripParameterUtility logOnce:warning]);
	XCTAssertFalse([FxGripParameterUtility logOnce:warning]);
}

/*! @abstract A color takes a default as channels, as an array, and as a string, like a point. */
- (void)testColorDefaultShapes
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_RGB, @"name": @"Array", @"default": @[@0.1, @0.2, @0.3]},
		@{@"id": @2, @"type": kFxParameterType_RGBA, @"name": @"String", @"default": @"0.1, 0.2, 0.3, 0.4"},
		@{@"id": @3, @"type": kFxParameterType_RGBA, @"name": @"Channels", @"default": @{@"red": @0.1, @"green": @0.2, @"blue": @0.3, @"alpha": @0.4}},
	]];
	for (FxParameterId pid = 1; pid <= 3; pid++) {
		NSArray<NSNumber *> *value = [host valueOf:pid];
		XCTAssertGreaterThanOrEqual(value.count, 3u, @"%d", pid);
		XCTAssertEqualWithAccuracy(value[0].doubleValue, 0.1, 1e-6, @"%d", pid);
		XCTAssertEqualWithAccuracy(value[1].doubleValue, 0.2, 1e-6, @"%d", pid);
		XCTAssertEqualWithAccuracy(value[2].doubleValue, 0.3, 1e-6, @"%d", pid);
		if (pid > 1) {
			XCTAssertEqualWithAccuracy(value[3].doubleValue, 0.4, 1e-6, @"%d", pid);
		}
	}
}

/*! @abstract The regression pass finds wrong and double IDs, records without a name, and parents that are no group. */
- (void)testRegressionNamesProblemsOfTheRecords
{
	NSArray<NSDictionary *> *good = @[
		@{@"id": @1, @"type": kFxParameterType_Group, @"name": @"Group"},
		@{@"id": @2, @"type": kFxParameterType_Float, @"name": @"Float", @"parentid": @1},
	];
	XCTAssertEqualObjects([FxGripRegression problemsOfParameters:good], @[]);
	XCTAssertEqual([FxGripRegression problemsOfParameters:[good arrayByAddingObject:good[1]]].count, 1u);
	XCTAssertEqual(([FxGripRegression problemsOfParameters:@[@{@"id": @0, @"type": kFxParameterType_Float, @"name": @"A"}]].count), 1u);
	XCTAssertEqual(([FxGripRegression problemsOfParameters:@[@{@"id": @3, @"type": kFxParameterType_Float}]].count), 1u);
	XCTAssertEqual(([FxGripRegression problemsOfParameters:[good arrayByAddingObject:@{@"id": @3, @"type": kFxParameterType_Float, @"name": @"A", @"parentid": @2}]].count), 1u);
}

#pragma mark Custom values

/*! @abstract A plain custom record has the default it names. */
- (void)testAPlainCustomRecordHasItsDefault
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Custom, @"name": @"A", @"default": @{@"size": @3}}]];
	XCTAssertEqualObjects([host valueOf:1], @{@"size": @3});
}

/*! @abstract A write tells whether the host took the value. */
- (void)testAWriteTellsItsSuccess
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Custom, @"name": @"A"}]];
	FxGripCustomParameter *parameter = (id)host.effect[1];
	XCTAssertTrue([parameter writeValue:@{@"a": @1} atTime:kCMTimeZero]);
	XCTAssertEqualObjects([host valueOf:1], @{@"a": @1});
	host.accepts = NO;
	XCTAssertFalse([parameter writeValue:@{@"a": @2} atTime:kCMTimeZero]);
	host.accepts = YES;
	XCTAssertTrue([parameter writeValue:@{@"a": @3} atTime:kCMTimeZero]);
}

/*! @abstract A drag in a view is one undo group with every value inside it. */
- (void)testAnEditIsOneUndoGroup
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Custom, @"name": @"Box"}]];
	FxGripCustomParameter *parameter = (id)host.effect[1];
	[host.calls removeAllObjects];
	XCTAssertTrue([parameter beginEditNamed:@"Move Box"]);
	XCTAssertFalse([parameter beginEditNamed:@"Again"]);
	XCTAssertTrue([parameter editValue:@{@"x": @1}]);
	XCTAssertTrue([parameter editValue:@{@"x": @2}]);
	[parameter endEdit];
	[parameter endEdit];
	XCTAssertEqualObjects([host valueOf:1], @{@"x": @2});
	NSArray<NSString *> *calls = host.calls;
	NSUInteger undo = [calls indexOfObject:@"undo Move Box"];
	NSUInteger undoEnd = [calls indexOfObject:@"undo end"];
	XCTAssertEqual([calls indexOfObject:@"start"], 0u, @"%@", calls);
	XCTAssertEqualObjects(calls.lastObject, @"end", @"%@", calls);
	XCTAssertLessThan(undo, [calls indexOfObject:@"set 1"], @"%@", calls);
	XCTAssertGreaterThan(undoEnd, [calls indexOfObjectWithOptions:NSEnumerationReverse passingTest:^BOOL(NSString *call, NSUInteger index, BOOL *stop) {
		return [call isEqualToString:@"set 1"];
	}], @"%@", calls);
	XCTAssertEqual([calls filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'undo '"]].count, 2u, @"%@", calls);
}

/*! @abstract A view that goes in the middle of an edit does not leave the host's action open. */
- (void)testAnEditEndsWithItsParameter
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Custom, @"name": @"Box"}]];
	__weak FxGripTileableEffect *weakEffect = host.effect;
	@autoreleasepool {
		XCTAssertTrue([(FxGripCustomParameter *)host.effect[1] beginEditNamed:nil]);
		[(FxGripCustomParameter *)host.effect[1] endEdit];
		[host dropEffect];
	}
	XCTAssertNil(weakEffect);
}

#pragma mark The state

/*! @abstract The render reads a point, a color, and a histogram by their IDs. */
- (void)testTypedReadsFromTheState
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_Point, @"name": @"Point", @"default": @[@0.25, @0.75]},
		@{@"id": @2, @"type": kFxParameterType_RGB, @"name": @"Color", @"default": @[@0.1, @0.2, @0.3]},
		@{@"id": @3, @"type": kFxParameterType_RGBA, @"name": @"Alpha", @"default": @[@0.1, @0.2, @0.3, @0.4]},
		@{@"id": @4, @"type": kFxParameterType_Histogram, @"name": @"Levels"},
	]];
	NSCoder *coder = [self stateOf:host];
	FxGripPoint point = {0};
	XCTAssertTrue([coder decodePoint:&point atIndex:1]);
	XCTAssertEqual(point.x, 0.25);
	XCTAssertEqual(point.y, 0.75);
	FxGripColor color = {0};
	XCTAssertTrue([coder decodeColor:&color atIndex:2]);
	XCTAssertEqualWithAccuracy(color.blue, 0.3, 1e-6);
	XCTAssertEqual(color.alpha, 0, @"a color without alpha has the parameter's");
	XCTAssertTrue([coder decodeColor:&color atIndex:3]);
	XCTAssertEqualWithAccuracy(color.alpha, 0.4, 1e-6);
	FxGripHistogram histogram = {0};
	XCTAssertTrue([coder decodeHistogram:&histogram atIndex:4]);
	XCTAssertFalse([coder decodePoint:&point atIndex:99]);
	XCTAssertFalse([coder decodeColor:&color atIndex:1]);
	XCTAssertFalse([coder decodeHistogram:&histogram atIndex:99]);
	XCTAssertEqual(point.x, 0.25, @"a failed read leaves the value");
}

#pragma mark Paths

- (NSArray<NSValue *> *)triangle
{
	FxVertex vertices[3] = {0};
	const CGPoint points[3] = {{10, 10}, {90, 10}, {50, 90}};
	NSMutableArray<NSValue *> *values = [NSMutableArray array];
	for (int i = 0; i < 3; i++) {
		vertices[i].location.x = points[i].x;
		vertices[i].location.y = points[i].y;
		[values addObject:[NSValue valueWithBytes:&vertices[i] objCType:@encode(FxVertex)]];
	}
	return values;
}

/*! @abstract A path the user drew reaches the render, which has no path API. */
- (void)testAHostPathReachesTheRender
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_PathID, @"name": @"Mask"}]];
	XCTAssertNil([[self stateOf:host] decodePathAtIndex:1], @"no path is chosen");
	NSNumber *number = @7;
	host.paths[number] = [self triangle];
	[host changeValue:number of:1];
	FxGripPathData *path = [[self stateOf:host] decodePathAtIndex:1];
	XCTAssertEqual(path.vertexCount, 3u);
	XCTAssertTrue(path.closed);
	XCTAssertTrue(CGPointEqualToPoint([path locationAtIndex:2], CGPointMake(50, 90)));
	[host.openPaths addObject:number];
	XCTAssertFalse([[self stateOf:host] decodePathAtIndex:1].closed);
}

/*! @abstract A `pathdata` record starts with its path, and the render reads it. */
- (void)testAPathDataParameterHasItsDefault
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_PathData, @"name": @"Path", @"default": @{@"points": @[@[@0.2, @0.2], @[@0.8, @0.2, @-0.1, @0, @0.1, @0], @[@0.5, @0.9]], @"closed": @NO}},
		@{@"id": @2, @"type": kFxParameterType_PathData, @"name": @"Empty"},
	]];
	NSCoder *coder = [self stateOf:host];
	FxGripPathData *path = [coder decodePathAtIndex:1];
	XCTAssertEqual(path.vertexCount, 3u);
	XCTAssertFalse(path.closed);
	XCTAssertEqual([path locationAtIndex:1].x, 0.8);
	path = [coder decodePathAtIndex:2];
	XCTAssertEqual(path.vertexCount, 0u);
	XCTAssertTrue(path.closed);
	XCTAssertEqualObjects([host.effect[1] class], FxGripPathDataParameter.class);
	NSDictionary *list = [FxGripPathDataParameter propertyListWithCustomValue:[host valueOf:1]];
	XCTAssertEqualObjects([FxGripPathDataParameter customValueWithPropertyList:list], [host valueOf:1]);
}

/*! @abstract A `curves` record has its channels, default, and editor. */
- (void)testACurveSetParameterHasItsDefaultAndEditor
{
	NSDictionary *record = @{@"id": @1, @"type": kFxParameterType_Curves, @"name": @"Curves",
		@"channels": @[@{@"key": @"luma"}, @{@"key": @"hueVsSat", @"title": @"Hue vs Sat", @"role": @(FxGripCurveRoleMultiplierHalf), @"domain": @(FxGripCurveDomainCircular)}],
		@"default": @{@"luma": @[@[@0, @0.1], @[@1, @0.9]]}};
	NSMutableDictionary *other = [record mutableCopy];
	other[@"default"] = @{@"hueVsSat": @[@[@0, @0.2], @[@0.5, @0.7]]};
	FxGripCurveData *hue = [(FxGripCurveSetData *)[FxGripCurveSetParameter defaultCustomValueForParameter:other] curveForKey:@"hueVsSat"];
	XCTAssertEqual(hue.role, FxGripCurveRoleMultiplierHalf, @"bare points have the channel's role");
	XCTAssertEqual(hue.domain, FxGripCurveDomainCircular);
	FxGripMemoryHost *host = [self hostWithRecords:@[record]];
	FxGripCurveSetData *curves = [[self stateOf:host] decodeObjectOfClass:FxGripCurveSetData.class atIndex:1];
	XCTAssertTrue(CGPointEqualToPoint([[curves curveForKey:@"luma"] pointAtIndex:0], CGPointMake(0, 0.1)));
	XCTAssertNil([curves curveForKey:@"hueVsSat"], @"a channel without a curve is neutral");
	FxGripCurveSetEditorView *view = (FxGripCurveSetEditorView *)[host.effect createViewForParameterID:1];
	XCTAssertTrue([view isKindOfClass:FxGripCurveSetEditorView.class]);
	XCTAssertEqual(view.editors.count, 2u);
	XCTAssertGreaterThan(NSHeight(view.frame), 100);
	NSDictionary *list = [FxGripCurveSetParameter propertyListWithCustomValue:[host valueOf:1]];
	XCTAssertEqualObjects([FxGripCurveSetParameter customValueWithPropertyList:list], [host valueOf:1]);
}

/*! @abstract A curve is flattened to lines, and a straight side stays one line. */
- (void)testFlattening
{
	const CGPoint corners[] = {{0, 0}, {4, 0}, {4, 4}, {0, 4}};
	FxGripPathData *square = [FxGripPathData pathWithLocations:corners count:4 closed:YES];
	NSData *points = [square flattenedPointsWithSteps:16];
	XCTAssertEqual(points.length / sizeof(CGPoint), 4u);
	XCTAssertEqual([[FxGripPathData emptyPathClosed:YES] flattenedPointsWithSteps:16].length, 0u);
	FxVertex vertex = [square vertexAtIndex:0];
	vertex.interpStyle = kFxPathStyle_Bezier;
	vertex.outTangent.x = 1;
	vertex.outTangent.y = 2;
	points = [[square byReplacingVertexAtIndex:0 withVertex:vertex] flattenedPointsWithSteps:16];
	XCTAssertGreaterThan(points.length / sizeof(CGPoint), 4u);
}

/*! @abstract The coverage is one inside, zero outside, a half on the edge, and even-odd where the outline crosses. */
- (void)testCoverage
{
	const CGPoint square[] = {{2, 2}, {8, 2}, {8, 8}, {2, 8}};
	float coverage[100];
	FxGripPathFillCoverage(square, 4, CGSizeMake(1, 1), 0, 0, 10, 10, coverage);
	float sum = 0;
	for (int i = 0; i < 100; i++) {
		sum += coverage[i];
	}
	XCTAssertEqualWithAccuracy(sum, 36, 1e-3, @"the area of the square");
	XCTAssertEqual(coverage[55], 1);
	XCTAssertEqual(coverage[0], 0);
	const CGPoint half[] = {{2.5, 0}, {9, 0}, {9, 10}, {2.5, 10}};
	FxGripPathFillCoverage(half, 4, CGSizeMake(4, 4), 0, 0, 10, 10, coverage);
	XCTAssertEqualWithAccuracy(coverage[52], 0.5, 1e-5);
	XCTAssertGreaterThan(coverage[53], coverage[52]);
	XCTAssertGreaterThan(coverage[51], 0);
	const CGPoint twice[] = {{0, 0}, {10, 0}, {10, 10}, {0, 10}, {0, 0}, {3, 3}, {3, 7}, {7, 7}, {7, 3}, {3, 3}};
	FxGripPathFillCoverage(twice, 10, CGSizeZero, 0, 0, 10, 10, coverage);
	XCTAssertEqual(coverage[55], 0, @"the hole");
	XCTAssertEqual(coverage[51], 1);
	FxGripPathFillCoverage(square, 2, CGSizeZero, 0, 0, 10, 10, coverage);
	XCTAssertEqual(coverage[55], 0, @"two points cover nothing");
}

#pragma mark Showing by a value

/*! @abstract A toggle and a menu enable and show other parameters from the record alone. */
- (void)testAToggleAndAMenuEnableAndShowOthers
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_Toggle, @"name": @"Use", @"default": @NO,
		  @"targetpreset": @{@"0": @{@"flags": @{@"2": @"+disabled"}}, @"1": @{@"flags": @{@"2": @"-disabled"}}}},
		@{@"id": @2, @"type": kFxParameterType_Float, @"name": @"Amount"},
		@{@"id": @3, @"type": kFxParameterType_Menu, @"name": @"Mode", @"items": @[@"A", @"B"],
		  @"targetpreset": @{@"0": @{@"flags": @{@"4": @"+hidden"}}, @"1": @{@"flags": @{@"4": @"-hidden"}}}},
		@{@"id": @4, @"type": kFxParameterType_Float, @"name": @"B only"},
	]];
	XCTAssertTrue(host.records[@2].flags & kFxParameterFlag_DISABLED);
	XCTAssertTrue(host.records[@4].flags & kFxParameterFlag_HIDDEN);
	host.records[@2].flags |= kFxParameterFlag_NOT_ANIMATABLE;
	[host changeValue:@YES of:1];
	XCTAssertFalse(host.records[@2].flags & kFxParameterFlag_DISABLED);
	XCTAssertTrue(host.records[@2].flags & kFxParameterFlag_NOT_ANIMATABLE, @"the other flags stay");
	[host changeValue:@1 of:3];
	XCTAssertFalse(host.records[@4].flags & kFxParameterFlag_HIDDEN);
	[host changeValue:@NO of:1];
	XCTAssertTrue(host.records[@2].flags & kFxParameterFlag_DISABLED);
}

#pragma mark Displays

/*! @abstract A status takes a text, and is not written again with the same one. */
- (void)testAStatusTakesAText
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Status, @"name": @"Status"}]];
	FxGripStatusParameter *status = (id)host.effect[1];
	XCTAssertTrue([status setText:@"Ready" state:1]);
	XCTAssertTrue([[[host valueOf:1] description] containsString:@"Ready"], @"%@", [host valueOf:1]);
	[host.calls removeAllObjects];
	XCTAssertTrue([status setText:@"Ready" state:1]);
	XCTAssertFalse([host.calls containsObject:@"set 1"]);
	host.accepts = NO;
	XCTAssertFalse([status setText:@"Busy" state:2]);
}

#pragma mark Records of a test

/*! @abstract An effect without a record in the bundle finds the one a test gives. */
- (void)testATestGivesTheRecord
{
	NSString *uuid = @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F09";
	XCTAssertNil([FxGripPluginInfo pluginPropertiesByUUID:uuid][kProPlugPlugIn_UuidProperty]);
	FxGripPluginInfo.testRegistrations = @[@{kProPlugPlugIn_UuidProperty: uuid, kProPlugPlugIn_ClassNameProperty: @"FxGripRecordEffect"}];
	XCTAssertEqualObjects([FxGripPluginInfo pluginPropertiesByUUID:uuid][kProPlugPlugIn_ClassNameProperty], @"FxGripRecordEffect");
	XCTAssertEqualObjects([FxGripPluginInfo pluginPropertiesByClassName:@"FxGripRecordEffect"][kProPlugPlugIn_UuidProperty], uuid);
	FxGripPluginInfo.testRegistrations = nil;
	XCTAssertNil([FxGripPluginInfo pluginPropertiesByUUID:uuid][kProPlugPlugIn_UuidProperty]);
}

#pragma mark Values in views

/*! Lets the main queue run what the view host left for after its call. */
- (void)runMainQueue
{
	XCTestExpectation *ran = [self expectationWithDescription:@"main queue"];
	dispatch_async(dispatch_get_main_queue(), ^{ [ran fulfill]; });
	[self waitForExpectations:@[ran] timeout:5];
}

- (NSControlStateValue)stateOfSwitch:(NSView *)view
{
	return ((NSSwitch *)view).state;
}

/*! @abstract A reopened project shows its saved value and not the declared default. */
- (void)testAViewOfAReopenedProjectShowsTheStoredValue
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	FxGripDictionary *on = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @YES}];
	[host changeValue:on of:1];
	FxGripMemoryHost *reopened = [FxGripMemoryHost hostWithEffect:FxGripRecordEffect.class reopening:host];
	NSView *view = [reopened.effect createViewForParameterID:1];
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOff, @"the read waits for the end of the host's call");
	[self runMainQueue];
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOn);
}

/*! @abstract A view shows a value the user or Undo changed, and one the effect wrote, from any thread. */
- (void)testAViewShowsEachNewValue
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	NSView *view = [host.effect createViewForParameterID:1];
	[self runMainQueue];
	FxGripDictionary *on = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @YES}];
	FxGripDictionary *off = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @NO}];
	[host changeValue:on of:1];
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOn);
	XCTAssertTrue([host.effect.apiManager.paramSetAPIv5 setCustomParameterValue:off toParameter:1 atTime:kCMTimeZero]);
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOff);

	dispatch_queue_t queue = dispatch_queue_create("value", DISPATCH_QUEUE_SERIAL);
	dispatch_async(queue, ^{
		XCTAssertTrue([host.effect.apiManager.paramSetAPIv5 setCustomParameterValue:on toParameter:1 atTime:kCMTimeZero]);
	});
	dispatch_barrier_sync(queue, ^{});
	[self runMainQueue];
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOn);
}

/*! @abstract A refused value leaves the view as it is. */
- (void)testARefusedValueIsNotShown
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	NSView *view = [host.effect createViewForParameterID:1];
	[self runMainQueue];
	host.accepts = NO;
	FxGripDictionary *on = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @YES}];
	XCTAssertFalse([host.effect.apiManager.paramSetAPIv5 setCustomParameterValue:on toParameter:1 atTime:kCMTimeZero]);
	XCTAssertEqual([self stateOfSwitch:view], NSControlStateValueOff);
}

/*! @abstract The host asks for a second view when it shows the inspector again, and values reach that one. */
- (void)testASecondViewTakesThePlaceOfTheFirst
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO},
		@{@"id": @2, @"type": kFxParameterType_Divider, @"name": @"", @"default": @{}},
	]];
	NSView *first = [host.effect createViewForParameterID:1];
	NSView *second = [host.effect createViewForParameterID:1];
	XCTAssertNotEqual(first, second);
	XCTAssertEqual([(FxGripParameter *)host.effect[1] customView], second);
	NSView *container = [host.effect createViewForParameterID:2];
	container = [host.effect createViewForParameterID:2];
	NSView *box = [(FxGripParameter *)host.effect[2] customView];
	XCTAssertNotEqual(box, container, @"a divider attaches its box, not the container");
	XCTAssertTrue([box isDescendantOf:container]);
	[self runMainQueue];
}

/*! @abstract The view in the inspector and the one in the plug-in's window both show a new value, from any thread. */
- (void)testEveryViewOfAParameterShowsANewValue
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	NSView *inspector = [host.effect createViewForParameterID:1];
	NSView *window = [host.effect createViewForParameterID:1];
	[self runMainQueue];
	NSSet *views = [NSSet setWithObjects:inspector, window, nil];
	XCTAssertEqualObjects([NSSet setWithArray:[(FxGripParameter *)host.effect[1] customViews]], views);

	FxGripDictionary *on = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @YES}];
	FxGripDictionary *off = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @NO}];
	[host changeValue:on of:1];
	XCTAssertEqual([self stateOfSwitch:inspector], NSControlStateValueOn);
	XCTAssertEqual([self stateOfSwitch:window], NSControlStateValueOn);

	dispatch_queue_t queue = dispatch_queue_create("value", DISPATCH_QUEUE_SERIAL);
	dispatch_async(queue, ^{
		XCTAssertTrue([host.effect.apiManager.paramSetAPIv5 setCustomParameterValue:off toParameter:1 atTime:kCMTimeZero]);
	});
	dispatch_barrier_sync(queue, ^{});
	[self runMainQueue];
	XCTAssertEqual([self stateOfSwitch:inspector], NSControlStateValueOff);
	XCTAssertEqual([self stateOfSwitch:window], NSControlStateValueOff);
}

/*! Runs the main queue long enough for an open window to look at the host's time. */
- (void)letTheWindowLook
{
	const CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 0.35;
	while (CFAbsoluteTimeGetCurrent() < end) {
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
	}
}

/*! @abstract A control in the plug-in's window follows the playhead over keyframes, until the window closes. */
- (void)testAControlInTheWindowFollowsThePlayhead
{
	FxGripMemoryHost *host = [self hostWithRecords:@[
		@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO},
		@{@"id": @2, @"type": kFxParameterType_Switch, @"name": @"T", @"default": @NO},
	]];
	FxGripDictionary *on = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @YES}];
	FxGripDictionary *off = [FxGripDictionary dictionaryWithDictionary:@{kCustomAPI_BoolKey: @NO}];
	host.windowParentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
	FxGripWindow *window = [host.effect newWindowExtension];
	[window extLoadWithEffect:(id)host.effect];
	NSView *inspector = [host.effect createViewForParameterID:1];
	NSView *elsewhere = [host.effect createViewForParameterID:2];
	NSView *content = [host.effect createViewForParameterID:1];
	window.contentView = content;
	[window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	XCTAssertTrue(window.isWindowPresented);
	[self letTheWindowLook];

	// The host changes the value with the time, and tells nobody.
	[host.calls removeAllObjects];
	host.records[@1].value = on;
	host.records[@2].value = on;
	[self letTheWindowLook];
	XCTAssertEqual([self stateOfSwitch:content], NSControlStateValueOff, @"the time is the same");
	host.playheadTime = CMTimeMake(1, 1);
	[self letTheWindowLook];
	XCTAssertEqual([self stateOfSwitch:content], NSControlStateValueOn);
	XCTAssertEqual([self stateOfSwitch:inspector], NSControlStateValueOn);
	XCTAssertEqual([self stateOfSwitch:elsewhere], NSControlStateValueOff, @"no view of it is in the window");
	NSCountedSet<NSString *> *calls = [NSCountedSet setWithArray:host.calls];
	XCTAssertEqual([calls countForObject:@"start"], [calls countForObject:@"end"]);
	XCTAssertEqual(host.calls.count, 2 * [calls countForObject:@"start"], @"nothing is set and no undo group opens");

	[window noteWindowClosed];
	[host.calls removeAllObjects];
	host.records[@1].value = off;
	host.playheadTime = CMTimeMake(2, 1);
	[self letTheWindowLook];
	XCTAssertEqualObjects(host.calls, @[]);
	XCTAssertEqual([self stateOfSwitch:content], NSControlStateValueOn, @"the window is closed");

	window.contentView = content;
	[window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	[self letTheWindowLook];
	XCTAssertEqual([self stateOfSwitch:content], NSControlStateValueOff, @"a window opened again starts over");
}

/*! @abstract The host is left alone while the window shows no parameter. */
- (void)testAWindowWithoutAParameterAsksTheHostNothing
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	host.windowParentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
	FxGripWindow *window = [host.effect newWindowExtension];
	[window extLoadWithEffect:(id)host.effect];
	NSView *inspector = [host.effect createViewForParameterID:1];
	window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
	[window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	[self letTheWindowLook];
	[host.calls removeAllObjects];
	host.playheadTime = CMTimeMake(1, 1);
	[self letTheWindowLook];
	XCTAssertEqualObjects(host.calls, @[]);
	XCTAssertNotNil(inspector);
}

/*! @abstract An open window does not keep its extension or its effect. */
- (void)testAnOpenWindowHoldsNoEffect
{
	__weak FxGripTileableEffect *goneEffect = nil;
	__weak FxGripWindow *goneWindow = nil;
	@autoreleasepool {
		FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
		host.windowParentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
		FxGripWindow *window = [host.effect newWindowExtension];
		[window extLoadWithEffect:(id)host.effect];
		[window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
		goneEffect = host.effect;
		goneWindow = window;
		[self letTheWindowLook];
		[host dropEffect];
	}
	[self letTheWindowLook];
	XCTAssertNil(goneWindow);
	XCTAssertNil(goneEffect);
}

/*! @abstract A parameter keeps only its latest view alive, and lists none after it is detached. */
- (void)testAParameterForgetsAViewThatEnds
{
	FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
	FxGripParameter *parameter = (FxGripParameter *)host.effect[1];
	XCTAssertEqualObjects(parameter.customViews, @[]);
	__weak NSView *gone = nil;
	@autoreleasepool {
		gone = [host.effect createViewForParameterID:1];
		(void)[host.effect createViewForParameterID:1];
		[self runMainQueue];
	}
	XCTAssertNil(gone);
	@autoreleasepool {
		XCTAssertEqualObjects(parameter.customViews, @[parameter.customView]);
	}
	[parameter attachCustomView:nil];
	XCTAssertNil(parameter.customView);
	XCTAssertEqualObjects(parameter.customViews, @[]);
}

/*! @abstract A control whose value is its configuration opens with what the plug-in declares today. */
- (void)testConfigurationControlsKeepTheirDeclaration
{
	for (Class parameterClass in @[FxGripSectionParameter.class, FxGripDividerParameter.class, FxGripBannerParameter.class, FxGripCapsuleParameter.class,
								   FxGripWebViewParameter.class, FxGripVideoViewParameter.class, FxGripLiveImageParameter.class]) {
		XCTAssertFalse([parameterClass viewShowsStoredValue], @"%@", parameterClass);
	}
	for (Class parameterClass in @[FxGripSwitchParameter.class, FxGripRandomParameter.class, FxGripStatusParameter.class, FxGripProgressParameter.class,
								   FxGripCurveSetParameter.class, FxGripObjectTrackerParameter.class]) {
		XCTAssertTrue([parameterClass viewShowsStoredValue], @"%@", parameterClass);
	}
}

/*! @abstract A view that ends before the read, and an effect that ends before it, are left alone. */
- (void)testAnEffectThatEndsBeforeTheReadIsNotHeld
{
	__weak FxGripTileableEffect *gone = nil;
	@autoreleasepool {
		FxGripMemoryHost *host = [self hostWithRecords:@[@{@"id": @1, @"type": kFxParameterType_Switch, @"name": @"S", @"default": @NO}]];
		gone = host.effect;
		(void)[host.effect createViewForParameterID:1];
		[host dropEffect];
	}
	[self runMainQueue];
	XCTAssertNil(gone);
}

@end
