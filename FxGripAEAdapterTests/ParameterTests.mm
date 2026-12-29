// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FixtureEffects.hpp"

using namespace aegrip;
using fixtures::Kind;

@interface ParameterTests : XCTestCase
@end

@implementation ParameterTests {
	AETestHost *_host;
	FxGripTileableEffect *_effect;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_host.imageSize = CGSizeMake(200, 100);
	_host.painter = ^(simd_float4 *pixel, NSInteger, NSInteger) { *pixel = simd_make_float4(0.5F, 0.5F, 0.5F, 1); };
	fixtures::onClick = {};
	fixtures::onUpdate = {};
}

- (void)tearDown
{
	fixtures::onClick = {};
	fixtures::onUpdate = {};
}

- (void)addEveryKind
{
	_effect = [_host addEffect:@"Every Kind"];
	XCTAssertNil(_host.lastError);
}

- (fixtures::Seen)render
{
	XCTAssertNotNil([_host renderEffect:_effect frame:0]);
	XCTAssertNil(_host.lastError);
	return fixtures::seen();
}

- (void)testDeclarationsBecomeHostParameters
{
	[self addEveryKind];
	NSDictionary<NSNumber *, NSString *> *types = @{ @(Kind::Number) : @"float", @(Kind::Whole) : @"int", @(Kind::Checked) : @"toggle", @(Kind::Angle) : @"angle", @(Kind::Menu) : @"popup", @(Kind::Color) : @"color",
		@(Kind::Point) : @"point", @(Kind::Point3D) : @"point", @(Kind::Point3D + 5000) : @"percent", @(Kind::Layer) : @"image", @(Kind::Path) : @"path", @(Kind::Pair) : @"custom", @(Kind::Button) : @"button",
		@(Kind::Topic) : @"group", @(Kind::InTopic) : @"float", @(Kind::Percent) : @"percent" };
	for (NSNumber *identifier in types) {
		XCTAssertEqualObjects(_host.parameters[identifier].type, types[identifier], @"%@", identifier);
	}
	// The group holds its parameter: start, parameter, end.
	const NSUInteger start = [_host.order indexOfObject:@(Kind::Topic)];
	XCTAssertEqualObjects(([_host.order subarrayWithRange:NSMakeRange(start, 3)]), (@[ @(Kind::Topic), @(Kind::InTopic), @0 ]));
	XCTAssertEqualObjects(_host[Kind::Number].configuration[@"min"], @-10);
	XCTAssertEqualObjects(_host[Kind::Percent].configuration[@"max"], @2);
	// A quarter from the left and three quarters down, in the host's y up.
	XCTAssertEqualObjects(_host[Kind::Point].value, (@[ @0.25, @0.25 ]));
	XCTAssertEqualWithAccuracy([_host[Kind::Angle].value[0] doubleValue], -45, 1e-9);
}

- (void)testRenderReadsTheDeclaredValues
{
	[self addEveryKind];
	const auto seen = [self render];
	XCTAssertEqual(seen.number, 1.5);
	XCTAssertEqual(seen.whole, 3);
	XCTAssertTrue(seen.checked);
	XCTAssertEqualWithAccuracy(seen.angle, 45, 1e-9);
	XCTAssertEqual(seen.entry, "b");
	XCTAssertTrue(seen.color == (RGB{0.1, 0.2, 0.3}));
	XCTAssertEqualWithAccuracy(seen.point.x, 50, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point.y, 75, 1e-9);
	XCTAssertEqual(seen.pair, 102);
	XCTAssertEqualWithAccuracy(seen.percent, 100, 1e-9);
	XCTAssertTrue(seen.path.empty());
	XCTAssertEqual(seen.info.layerWidth, 200);
	XCTAssertEqual(seen.info.layerHeight, 100);
	XCTAssertEqual(seen.info.time.seconds(), 0);
}

- (void)testRenderReadsChangedValues
{
	[self addEveryKind];
	_host[Kind::Number].value = @[ @-3.25 ];
	_host[Kind::Whole].value = @[ @7 ];
	_host[Kind::Checked].value = @[ @NO ];
	_host[Kind::Angle].value = @[ @400 ];
	_host[Kind::Menu].value = @[ @2 ];
	_host[Kind::Color].value = @[ @1, @0, @0.5 ];
	_host[Kind::Point].value = @[ @0.1, @0.8 ];
	_host[Kind::Point3D].value = @[ @0.5, @0.25 ];
	_host[Kind::Point3D + 5000].value = @[ @-0.3 ];
	_host[Kind::InTopic].value = @[ @0.75 ];
	_host[Kind::Percent].value = @[ @1.25 ];
	const auto seen = [self render];
	XCTAssertEqual(seen.number, -3.25);
	XCTAssertEqual(seen.whole, 7);
	XCTAssertFalse(seen.checked);
	XCTAssertEqualWithAccuracy(seen.angle, -400, 1e-9);
	XCTAssertEqual(seen.entry, "c");
	XCTAssertTrue(seen.color == (RGB{1, 0, 0.5}));
	XCTAssertEqualWithAccuracy(seen.point.x, 20, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point.y, 20, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point3D.x, 100, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point3D.y, 75, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point3D.z, -30, 1e-9);
	XCTAssertEqual(seen.inTopic, 0.75);
	XCTAssertEqualWithAccuracy(seen.percent, 125, 1e-9);
}

- (void)testPointsAndPathsShrinkWithTheRender
{
	[self addEveryKind];
	_host.scale = 0.5;
	_host.pathPoints = @[ [NSValue valueWithPoint:NSMakePoint(10, 90)], [NSValue valueWithPoint:NSMakePoint(50, 90)], [NSValue valueWithPoint:NSMakePoint(50, 40)] ];
	const auto seen = [self render];
	XCTAssertEqualWithAccuracy(seen.info.downsample.x, 0.5, 1e-9);
	XCTAssertEqual(seen.info.layerWidth, 100);
	XCTAssertEqualWithAccuracy(seen.point.x, 25, 1e-9);
	XCTAssertEqualWithAccuracy(seen.point.y, 37.5, 1e-9);
	XCTAssertTrue(seen.path.closed());
	XCTAssertEqual(seen.path.vertices().size(), 3u);
	XCTAssertEqualWithAccuracy(seen.path.vertices()[0].location.x, 5, 1e-9);
	XCTAssertEqualWithAccuracy(seen.path.vertices()[0].location.y, 5, 1e-9);
	XCTAssertEqualWithAccuracy(seen.path.vertices()[2].location.y, 30, 1e-9);
}

- (void)testAClickWritesValuesOfEveryKind
{
	[self addEveryKind];
	(void)[self render];
	_host.reportsWrites = YES;
	Error failed = Error::make(ErrorCode::Value, "The hook did not run");
	Error *result = &failed;
	fixtures::onClick = [result](ParamChange &change) {
		*result = Error::none();
		const auto check = [result](Error error) {
			if (error) {
				*result = error;
			}
		};
		check(change.write(Kind::Number, {Value(4.5), nullptr}));
		check(change.write(Kind::Whole, {Value(8), nullptr}));
		check(change.write(Kind::Checked, {Value(false), nullptr}));
		check(change.write(Kind::Angle, {Value(90.0), nullptr}));
		check(change.write(Kind::Menu, {Value(1), nullptr}));
		check(change.write(Kind::Color, {Value(RGB{0.9, 0.8, 0.7}), nullptr}));
		check(change.write(Kind::Point, {Value(Point2D{150, 10}), nullptr}));
		check(change.write(Kind::Point3D, {Value(Point3D{40, 30, 20}), nullptr}));
		check(change.write(Kind::Percent, {Value(50.0), nullptr}));
		check(fixtures::setPair(change, 7, 8));
		// The hook reads what it wrote.
		if (change.read(Kind::Angle).value.toDouble() < 89.999) {
			*result = Error::make(ErrorCode::Value, "The angle did not arrive");
		}
		return Error::none();
	};
	AEClick(_host, Kind::Button);
	XCTAssertFalse(failed, @"%s", failed.describe().c_str());
	XCTAssertEqualObjects(_host[Kind::Number].value, @[ @4.5 ]);
	XCTAssertEqualObjects(_host[Kind::Whole].value, @[ @8 ]);
	XCTAssertEqualObjects(_host[Kind::Checked].value, @[ @NO ]);
	XCTAssertEqualWithAccuracy([_host[Kind::Angle].value[0] doubleValue], -90, 1e-9);
	XCTAssertEqualObjects(_host[Kind::Menu].value, @[ @0 ]);
	XCTAssertEqualObjects(_host[Kind::Color].value, (@[ @0.9, @0.8, @0.7 ]));
	XCTAssertEqualWithAccuracy([_host[Kind::Point].value[0] doubleValue], 0.75, 1e-9);
	XCTAssertEqualWithAccuracy([_host[Kind::Point].value[1] doubleValue], 0.9, 1e-9);
	XCTAssertEqualWithAccuracy([_host[Kind::Point3D + 5000].value[0] doubleValue], 0.2, 1e-9);
	XCTAssertEqualObjects(_host[Kind::Percent].value, @[ @0.5 ]);
	XCTAssertEqual([self render].pair, 708);
}

- (void)testAnArbitraryValueIsInterpolated
{
	[self addEveryKind];
	(void)[self render];
	fixtures::onClick = [](ParamChange &change) { return fixtures::setPair(change, 5, 10); };
	NSArray *first = _host[Kind::Pair].value;
	AEClick(_host, Kind::Button);
	_host[Kind::Pair].keys[[NSValue valueWithCMTime:[_host timeOfFrame:0]]] = first;
	_host[Kind::Pair].keys[[NSValue valueWithCMTime:[_host timeOfFrame:4]]] = _host[Kind::Pair].value;
	XCTAssertNotNil([_host renderEffect:_effect frame:1]);
	XCTAssertEqualWithAccuracy(fixtures::seen().pair, 204, 1e-9);
}

- (void)testAClickEditsKeyframes
{
	[self addEveryKind];
	(void)[self render];
	_host[Kind::Number].keys[[NSValue valueWithCMTime:[_host timeOfFrame:9]]] = @[ @9 ];
	std::vector<HostTime> found;
	std::vector<HostTime> *times = &found;
	Error failed;
	Error *result = &failed;
	fixtures::onClick = [times, result](ParamChange &change) {
		*times = change.keyTimes(Kind::Number).value();
		const auto at = [](int frame) { return HostTime(frame, 30); };
		*result = change.setKeys(FloatSliderParam{Kind::Number}, {{at(0), 1.0}, {at(3), 4.0}});
		if (*result) {
			return Error::none();
		}
		*result = change.setKeys(ColorParam{Kind::Color}, {{at(0), RGB{0, 0, 0}}, {at(10), RGB{1, 0.5, 0.25}}});
		if (*result) {
			return Error::none();
		}
		*result = change.editKeys(Kind::Color, {false, {at(0)}, {}});
		return Error::none();
	};
	AEClick(_host, Kind::Button);
	XCTAssertFalse(failed, @"%s", failed.describe().c_str());
	XCTAssertTrue(found == (std::vector<HostTime>{HostTime(9, 30)}));
	XCTAssertEqual(_host[Kind::Number].keys.count, 2u);
	XCTAssertEqualObjects(_host[Kind::Number].keys[[NSValue valueWithCMTime:[_host timeOfFrame:3]]], @[ @4 ]);
	XCTAssertNotNil([_host renderEffect:_effect frame:2]);
	XCTAssertEqualWithAccuracy(fixtures::seen().number, 3, 1e-9);
	XCTAssertEqual(_host[Kind::Color].keys.count, 1u);
	XCTAssertEqualObjects(_host[Kind::Color].keys[[NSValue valueWithCMTime:[_host timeOfFrame:10]]], (@[ @1, @0.5, @0.25 ]));
}

/*! A host rounds the times of its frames to its timescale, so half of them are before their frame starts. */
- (void)testARoundedTimeCountsAsItsFrame
{
	[self addEveryKind];
	_host.frameDuration = CMTimeMake(1001, 30000);
	_host.timescale = 600;
	// A layer that starts at a whole second, and one whose start is a rounded frame time.
	for (const CMTime start : {CMTimeMake(3600, 1), CMTimeMake(20, 600), CMTimeMake(60, 600)}) {
		_host.start = start;
		for (NSInteger frame = 0; frame < 60; ++frame) {
			XCTAssertNotNil([_host renderEffect:_effect frame:frame]);
			XCTAssertEqual(fixtures::seen().info.frame(), frame);
			XCTAssertTrue(fixtures::seen().info.time == *HostTime::ofFrame(frame, {30000, 1001}));
			// The host gets its own time back.
			XCTAssertEqual(CMTimeCompare(_host.lastRequests.firstObject.requestTime, [_host timeOfFrame:frame]), 0);
		}
	}
	// A time between two frames stays as it is.
	_host.start = CMTimeMake(3600, 1);
	_host.now = CMTimeMake(3600 * 600 + 10, 600);
	HostTime between;
	HostTime *time = &between;
	fixtures::onClick = [time](ParamChange &change) {
		*time = change.currentTime();
		return Error::none();
	};
	AEClick(_host, Kind::Button);
	XCTAssertTrue(between == HostTime(10, 600));
}

- (void)testAKeyframeAtARoundedTimeIsEditedInPlace
{
	[self addEveryKind];
	(void)[self render];
	_host.frameDuration = CMTimeMake(1001, 30000);
	_host.timescale = 600;
	NSValue *place = [NSValue valueWithCMTime:[_host timeOfFrame:9]];
	NSValue *other = [NSValue valueWithCMTime:[_host timeOfFrame:12]];
	_host[Kind::Number].keys[place] = @[ @9 ];
	_host[Kind::Number].keys[other] = @[ @12 ];
	const Rational rate{30000, 1001};
	std::vector<HostTime> found;
	std::vector<HostTime> *times = &found;
	fixtures::onClick = [times, rate](ParamChange &change) {
		*times = change.keyTimes(Kind::Number).value();
		const Error failed = change.setKeys(FloatSliderParam{Kind::Number}, {{*HostTime::ofFrame(9, rate), 5.0}});
		return failed ? failed : change.editKeys(Kind::Number, {false, {*HostTime::ofFrame(12, rate)}, {}});
	};
	AEClick(_host, Kind::Button);
	XCTAssertTrue(found == (std::vector<HostTime>{*HostTime::ofFrame(9, rate), *HostTime::ofFrame(12, rate)}));
	XCTAssertEqualObjects(_host[Kind::Number].keys, (@{ place : @[ @5 ] }));
}

- (void)testWhatTheHostCannotDoIsRefused
{
	[self addEveryKind];
	(void)[self render];
	bool refused = false;
	bool progress = false;
	bool *isRefused = &refused;
	bool *hasProgress = &progress;
	fixtures::onClick = [isRefused, hasProgress](ParamChange &change) {
		*isRefused = !change.effectStarts().ok() && !change.clip();
		*hasProgress = change.startProgress("Working") != nullptr;
		return change.movePlayhead(HostTime(15, 30));
	};
	AEClick(_host, Kind::Button);
	XCTAssertTrue(refused);
	XCTAssertTrue(progress);
	XCTAssertEqual(CMTimeCompare(_host.playhead, [_host timeOfFrame:15]), 0);
}

- (void)testAnErrorOfAClickReachesTheUser
{
	[self addEveryKind];
	AEInterface user;
	fixtures::onClick = [](ParamChange &) { return Error::make(ErrorCode::Value, "It did not work."); };
	AEClick(_host, Kind::Button);
	XCTAssertEqual(user.messages.size(), 1u);
	XCTAssertEqual(user.messages.front(), "Every Kind: It did not work.");
}

- (void)testThePanelFollowsTheEffect
{
	fixtures::onUpdate = [](ParamAppearance &params) {
		const bool isAdvanced = params.value(CheckboxParam{Kind::Checked});
		if (Error error = params.hide(Kind::Number, isAdvanced)) {
			return error;
		}
		if (Error error = params.enable(Kind::Point3D, !isAdvanced)) {
			return error;
		}
		if (Error error = params.rename(Kind::Whole, isAdvanced ? "Many" : "Few")) {
			return error;
		}
		return params.setEntries(PopupParam{Kind::Menu}, {{"x", isAdvanced ? "X" : "Y"}, {"y", "Z"}, {"z", "W"}});
	};
	[self addEveryKind];
	XCTAssertTrue((_host[Kind::Number].flags & kFxParameterFlag_HIDDEN) != 0);
	XCTAssertTrue((_host[Kind::Point3D].flags & kFxParameterFlag_DISABLED) != 0);
	XCTAssertTrue((_host[Kind::Point3D + 5000].flags & kFxParameterFlag_DISABLED) != 0);
	XCTAssertEqualObjects(_host[Kind::Whole].name, @"Many");
	XCTAssertEqualObjects(_host[Kind::Menu].entries, (@[ @"X", @"Z", @"W" ]));
	AEChange(_host, Kind::Checked, @[ @NO ]);
	XCTAssertTrue((_host[Kind::Number].flags & kFxParameterFlag_HIDDEN) == 0);
	XCTAssertTrue((_host[Kind::Point3D + 5000].flags & kFxParameterFlag_DISABLED) == 0);
	XCTAssertEqualObjects(_host[Kind::Whole].name, @"Few");
	XCTAssertEqualObjects(_host[Kind::Menu].entries[0], @"Y");
}

- (void)testNamesFollowOnceTheHostOffersThem
{
	fixtures::onUpdate = [](ParamAppearance &params) { return params.rename(Kind::Whole, "Later"); };
	_host.takesValuesEarly = YES;
	[self addEveryKind];
	XCTAssertEqualObjects(_host[Kind::Whole].name, @"Later");
}

- (void)testSupervisorFollowsItsMenus
{
	_effect = [_host addEffect:@"Supervisor (AEGrip)"];
	_host.reportsWrites = YES;
	for (const UInt32 advanced : {3u, 4u, 5u}) {
		XCTAssertTrue((_host[advanced].flags & kFxParameterFlag_HIDDEN) != 0);
	}
	XCTAssertEqualObjects(_host[2].entries, (@[ @"Chocolate", @"Strawberry", @"Sherbet" ]));
	AEChange(_host, 2, @[ @1 ]);
	XCTAssertEqualObjects(_host[3].value, (@[ @0.9, @0.35, @0.45 ]));
	AEChange(_host, 1, @[ @1 ]);
	XCTAssertEqualObjects(_host[2].value, @[ @0 ]);
	XCTAssertEqualObjects(_host[3].value, (@[ @0.6, @0.8, @0.45 ]));
	XCTAssertEqualObjects(_host[2].entries, (@[ @"Pistachio", @"Blueberry", @"Licorice", @"Lemon" ]));
	for (const UInt32 advanced : {3u, 4u, 5u}) {
		XCTAssertTrue((_host[advanced].flags & kFxParameterFlag_HIDDEN) == 0);
	}
	XCTAssertEqualObjects(_host[4].value, @[ @28 ]);
	AEChange(_host, 5, @[ @YES ]);
	XCTAssertEqualObjects(_host[4].value, @[ @50 ]);
	XCTAssertEqualObjects(_host[5].value, @[ @NO ]);
}

- (void)testButtonsOfTheExamplesTellTheUser
{
	AEInterface user;
	_effect = [_host addEffect:@"Paramarama (AEGrip)"];
	XCTAssertEqualObjects(_host[8].name, @"Press Me");
	AEClick(_host, 8);
	_host = [[AETestHost alloc] init];
	_effect = [_host addEffect:@"Portable (AEGrip)"];
	XCTAssertEqualObjects(_host[2].name, @"Which Application?");
	AEClick(_host, 2);
	_host = [[AETestHost alloc] init];
	_effect = [_host addEffect:@"Checkout (AEGrip)"];
	XCTAssertEqualObjects(_host[9992].name, @"More...");
	AEClick(_host, 9992);
	XCTAssertEqual(user.messages.size(), 3u);
	XCTAssertEqual(user.messages[0], "Paramarama (AEGrip): The button was pressed.");
	XCTAssertEqual(user.messages[1], "Portable (AEGrip): This is Unknown.");
	XCTAssertEqual(user.messages[2], "Checkout (AEGrip): An effect can open a window of its own here.");
}

- (void)testAClashOfIdentifiersStopsTheEffect
{
	XCTAssertEqualObjects([AETestHost registrationOfEffect:@"Clashing"], @{});
	Class made = NSClassFromString(@"FxGripAE_FixtureEffects_Clashing");
	XCTAssertNotNil(made);
	XCTAssertNil([[made alloc] initWithAPIManager:_host]);
}

@end
