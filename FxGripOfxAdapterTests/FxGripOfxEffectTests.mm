// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripOfxEffectTests.mm
	@brief The parameters, contexts, features and analysis of OfxGrip effects under the rules of an FxPlug host.
*/
#import "FxGripOfxTestHost.h"

#include "FxGripOfxFixtures.hpp"

#include <ofxgrip/core/Scene.hpp>
#include <ofxgrip/ofx/effect/InstanceStateCodec.hpp>
#include <ofxgrip/ofx/features/InstanceTracker.hpp>
#include <ofxgrip/ofx/features/SceneCapture.hpp>

#include <atomic>
#include <cmath>

using namespace ofxgrip;
using fixtures::hooks;
using fixtures::kinds;

namespace {

Class classOf(NSString *name, unsigned major = 1)
{
	return NSClassFromString([NSString stringWithFormat:@"FxGripOfx_com_belisoful_fixture_%@_%u", name, major]);
}

/*! Fills the output with one color. */
void fill(RenderFrame& frame, simd_float4 color)
{
	const RectI& b = frame.output.desc.bounds;
	for (int y = b.y1; y < b.y2; ++y) {
		for (int x = b.x1; x < b.x2; ++x) {
			*reinterpret_cast<simd_float4*>(frame.output.pixel(x, y)) = color;
		}
	}
}

float mean(const ImageView& view)
{
	double sum = 0;
	const RectI& b = view.desc.bounds;
	for (int y = b.y1; y < b.y2; ++y) {
		for (int x = b.x1; x < b.x2; ++x) {
			sum += reinterpret_cast<const float*>(view.pixel(x, y))[0];
		}
	}
	return static_cast<float>(sum / (static_cast<double>(b.width()) * b.height()));
}

}  // namespace

@interface FxGripOfxEffectTests : XCTestCase
@end

@implementation FxGripOfxEffectTests

- (void)tearDown
{
	fixtures::clear();
	[super tearDown];
}

- (FxGripOfxTestHost *)host:(NSString *)name
{
	Class effect = classOf(name);
	XCTAssertTrue([effect isRegisteredPlugIn]);
	return [FxGripOfxTestHost hostWithClass:effect];
}

- (FxGripTilePixels *)render:(FxGripOfxTestHost *)host frame:(double)frame
{
	NSError *error = nil;
	FxGripTilePixels *pixels = [host renderFrame:frame error:&error];
	XCTAssertNotNil(pixels, @"%@", error);
	[self checkRules:host];
	return pixels;
}

- (void)checkRules:(FxGripOfxTestHost *)host
{
	XCTAssertEqualObjects(host.failures, @[]);
	XCTAssertEqual(host.callsInRender, 0);
	XCTAssertEqual(host.refusedWrites, 0);
}

- (void)checkNumbers:(NSArray<NSNumber *> *)want in:(FxGripOfxTestHost *)host of:(NSString *)name
{
	id value = [host parameterNamed:name].value;
	NSArray<NSNumber *> *have = [value isKindOfClass:NSArray.class] ? value : @[ value ?: @(NAN) ];
	XCTAssertEqual(have.count, want.count, @"%@", name);
	for (NSUInteger i = 0; i < MIN(have.count, want.count); i++) {
		XCTAssertEqualWithAccuracy(have[i].doubleValue, want[i].doubleValue, 1e-9, @"%@ %lu", name, (unsigned long)i);
	}
}

#pragma mark - Parameters

- (void)testEachKindOfParameterGetsItsControlAndDefault
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	NSDictionary<NSString *, NSArray *> *want = @{
		@"Number" : @[ @"float", @[ @2 ] ],
		@"Angle" : @[ @"angle", @[ @(M_PI_2) ] ],
		@"Scale" : @[ @"percent", @[ @0.5 ] ],
		@"Position" : @[ @"point", @[ @0.25, @0.75 ] ],
		@"Pixels" : @[ @"point", @[ @0.5, @0.25 ] ],
		@"Pair X" : @[ @"float", @[ @1 ] ],
		@"Pair Y" : @[ @"float", @[ @2 ] ],
		@"Triple Z" : @[ @"float", @[ @3 ] ],
		@"Whole" : @[ @"int", @[ @7 ] ],
		@"Whole 2 Y" : @[ @"int", @[ @5 ] ],
		@"Whole 3 Z" : @[ @"int", @[ @8 ] ],
		@"Color" : @[ @"rgb", @[ @0.1, @0.2, @0.3 ] ],
		@"Color Alpha" : @[ @"rgba", @[ @0.4, @0.5, @0.6, @0.7 ] ],
		@"Toggle" : @[ @"bool", @[ @1 ] ],
		@"Choice" : @[ @"menu", @[ @2 ] ],
		@"Named" : @[ @"menu", @[ @1 ] ],
	};
	for (NSString *name in want) {
		XCTAssertEqualObjects([host parameterNamed:name].kind, want[name][0], @"%@", name);
		[self checkNumbers:want[name][1] in:host of:name];
	}
	XCTAssertEqualObjects([host parameterNamed:@"Number"].range, (@[ @(-10), @10, @0, @5 ]));
	XCTAssertEqualObjects([host parameterNamed:@"Angle"].range, (@[ @(-360), @360, @(-360), @360 ]));
	XCTAssertEqualObjects([host parameterNamed:@"Pair Y"].range, (@[ @0, @9, @0, @9 ]));
	XCTAssertEqualObjects([host parameterNamed:@"Choice"].entries, (@[ @"A", @"B", @"C" ]));
	XCTAssertEqualObjects([host parameterNamed:@"Named"].entries, (@[ @"First", @"Second" ]));
	XCTAssertEqualObjects([host parameterNamed:@"Text"].value, @"Grüße");
	XCTAssertEqualObjects([host parameterNamed:@"Button"].kind, @"button");
	XCTAssertEqual([host parameterNamed:@"Number"].parent, [host idOf:@"Group"]);
	XCTAssertEqual([host idOf:@"Numbered"], 321u);
	const FxParameterFlags numbered = [host parameterNamed:@"Numbered"].flags;
	XCTAssertTrue((numbered & kFxParameterFlag_HIDDEN) != 0 && (numbered & kFxParameterFlag_DISABLED) != 0);
	for (NSString *name in @[ @"Custom", @"Bytes", @"Curve" ]) {
		XCTAssertTrue(([host parameterNamed:name].flags & kFxParameterFlag_HIDDEN) != 0, @"%@", name);
	}
	[self checkRules:host];
}

/*! An OpenFX host hands over the values of the display. */
- (void)testTheEffectAsksForDisplayValues
{
	XCTAssertEqual([self host:@"kinds"].effect.desiredProcessingColorInfo, kFxImageColorInfo_RGB_GAMMA_VIDEO);
}

/*! Canvas y increases upward, so the bar of an L is in the lower half of what is drawn. */
- (void)testTheTextOfAnOverlayIsUpright
{
	FxGripOfxTestHost *host = [self host:@"label"];
	FxGripTilePixels *pixels = [host draw:[host overlay]];
	NSInteger lowest = NSIntegerMax, highest = -1, bar = -1;
	double widest = 0;
	for (NSInteger y = 0; y < 60; y++) {
		double ink = 0;
		for (NSInteger x = 0; x < 80; x++) {
			ink += [pixels pixelAtX:x y:y].w;
		}
		if (ink < 0.5) {
			continue;
		}
		lowest = MIN(lowest, y);
		highest = MAX(highest, y);
		if (ink > widest) {
			widest = ink;
			bar = y;
		}
	}
	XCTAssertGreaterThan(highest - lowest, 4);
	XCTAssertLessThan(bar, (lowest + highest) / 2.0);
}

- (void)testARenderReadsEachKindAtItsFrame
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	[host parameterNamed:@"Number"].keys = @{ @0 : @0, @10 : @5 }.mutableCopy;
	[host set:@"Position" to:@[ @0.5, @0.1 ]];
	[host set:@"Text" to:@"ünï"];
	NSInteger renders = 0;
	hooks("kinds").render = [&](ImageEffect&, RenderFrame& frame) {
		const RenderSnapshot& s = frame.snapshot;
		const fixtures::Kinds& k = kinds();
		XCTAssertEqualWithAccuracy(k.number.in(s), 2, 1e-9);
		XCTAssertEqualWithAccuracy(k.angle.in(s), 90, 1e-9);
		XCTAssertEqual(k.scale.in(s), 0.5);
		XCTAssertEqualWithAccuracy(k.position.in(s).x, 16, 1e-9);
		XCTAssertEqualWithAccuracy(k.position.in(s).y, 2, 1e-9);
		XCTAssertEqualWithAccuracy(k.pixels.in(s).x, 16, 1e-9);
		XCTAssertEqualWithAccuracy(k.pixels.in(s).y, 5, 1e-9);
		XCTAssertTrue(k.pair.in(s) == (Point2D{1, 2}));
		XCTAssertTrue(k.triple.in(s) == (Point3D{1, 2, 3}));
		XCTAssertEqual(k.whole.in(s), 7);
		XCTAssertTrue(k.whole2.in(s) == (Integer2D{4, 5}));
		XCTAssertTrue(k.whole3.in(s) == (Integer3D{6, 7, 8}));
		XCTAssertTrue(k.color.in(s) == (RGB{0.1, 0.2, 0.3}));
		XCTAssertTrue(k.colorAlpha.in(s) == (RGBA{0.4, 0.5, 0.6, 0.7}));
		XCTAssertTrue(k.toggle.in(s));
		XCTAssertEqual(k.choice.in(s), 2);
		XCTAssertTrue(k.named.in(s) == "b");
		XCTAssertTrue(k.text.in(s) == "ünï");
		XCTAssertTrue(k.custom.in(s) == "{}");
		XCTAssertTrue(k.bytes.in(s) == (Bytes{0, 1, 255}));
		XCTAssertEqualWithAccuracy(k.curve.in(s, 0, 0.25), 0.75, 1e-3);
		XCTAssertEqualWithAccuracy(k.curve.in(s, 1, 0.25), 0.25, 1e-3);
		XCTAssertEqual(s.info().time, 4);
		renders++;
		fill(frame, simd_float4{1, 0, 0, 1});
		return Error::none();
	};
	XCTAssertEqual([[self render:host frame:4] pixelAtX:3 y:3].x, 1);
	host.sameObject = YES;
	[self render:host frame:4];
	XCTAssertEqual(renders, 2);
}

- (void)testAChangeReadsAndWritesEachKind
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	[self render:host frame:0];	// The effect knows the size of its image from here on.
	NSInteger changes = 0;
	hooks("kinds").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
		changes++;
		XCTAssertTrue(change.name == "number" && change.reason == ChangeReason::UserEdited && !change.isClip);
		XCTAssertEqual(change.time, 6);
		ParamSet& params = effect.params();
		const fixtures::Kinds& k = kinds();
		XCTAssertEqual(params.get(k.number), 3);
		XCTAssertEqualWithAccuracy(params.get(k.angle), 90, 1e-9);
		XCTAssertTrue(params.get(k.position) == (Point2D{8, 15}));
		XCTAssertTrue(params.get(k.bytes) == (Bytes{0, 1, 255}));
		XCTAssertTrue(params.set(k.angle, 45).ok());
		XCTAssertTrue(params.set(k.scale, 1.5).ok());
		XCTAssertTrue(params.set(k.position, {24, 5}).ok());
		XCTAssertTrue(params.set(k.pair, {3, 4}).ok());
		XCTAssertTrue(params.set(k.triple, {4, 5, 6}).ok());
		XCTAssertTrue(params.set(k.whole, 2).ok());
		XCTAssertTrue(params.set(k.whole3, {9, 8, 7}).ok());
		XCTAssertTrue(params.set(k.color, {0.9, 0.8, 0.7}).ok());
		XCTAssertTrue(params.set(k.colorAlpha, {0.1, 0.2, 0.3, 0.4}).ok());
		XCTAssertTrue(params.set(k.toggle, false).ok());
		XCTAssertTrue(params.set(k.choice, 1).ok());
		XCTAssertTrue(params.set(k.named, "a").ok());
		XCTAssertFalse(params.set(k.named, "z").ok());
		XCTAssertTrue(params.set(k.text, "neu").ok());
		XCTAssertTrue(params.set(k.custom, "{\"a\":1}").ok());
		XCTAssertTrue(params.set(k.bytes, Bytes{9, 8}).ok());
		XCTAssertTrue(params.addCurvePoint(k.curve, 1, 0, {0.5, 0}).ok());
		XCTAssertEqualWithAccuracy(params.get(k.angle), 45, 1e-9);
		XCTAssertTrue(params.get(k.position) == (Point2D{24, 5}));
		XCTAssertTrue(params.get(k.named) == "a");
		XCTAssertTrue(params.get(k.bytes) == (Bytes{9, 8}));
		XCTAssertTrue(params.setLabel(k.whole, "Count").ok());
		XCTAssertTrue(params.setSecret(k.toggle, true).ok());
		XCTAssertTrue(params.setEnabled(k.choice, false).ok());
		XCTAssertTrue(params.setRange(k.number, -1, 20).ok());
		XCTAssertTrue(params.setDisplayRange(k.number, 0, 10).ok());
		XCTAssertTrue(params.setOptions(k.choice, {{"X", {}, {}}, {"Y", {}, {}}}).ok());
	};
	host.playhead = 6;
	[host change:@"Number" to:@3];
	XCTAssertEqual(changes, 1);
	[self checkNumbers:@[ @(M_PI_4) ] in:host of:@"Angle"];
	[self checkNumbers:@[ @1.5 ] in:host of:@"Scale"];
	[self checkNumbers:@[ @0.75, @0.25 ] in:host of:@"Position"];
	[self checkNumbers:@[ @4 ] in:host of:@"Pair Y"];
	[self checkNumbers:@[ @4 ] in:host of:@"Triple X"];
	[self checkNumbers:@[ @2 ] in:host of:@"Count"];
	[self checkNumbers:@[ @8 ] in:host of:@"Whole 3 Y"];
	[self checkNumbers:@[ @0.9, @0.8, @0.7 ] in:host of:@"Color"];
	[self checkNumbers:@[ @0.1, @0.2, @0.3, @0.4 ] in:host of:@"Color Alpha"];
	[self checkNumbers:@[ @0 ] in:host of:@"Toggle"];
	[self checkNumbers:@[ @0 ] in:host of:@"Named"];
	XCTAssertEqualObjects([host parameterNamed:@"Text"].value, @"neu");
	XCTAssertTrue(([host parameterNamed:@"Toggle"].flags & kFxParameterFlag_HIDDEN) != 0);
	XCTAssertTrue(([host parameterNamed:@"Choice"].flags & kFxParameterFlag_DISABLED) != 0);
	XCTAssertEqualObjects([host parameterNamed:@"Choice"].entries, (@[ @"X", @"Y" ]));
	XCTAssertEqualObjects([host parameterNamed:@"Number"].range, (@[ @(-1), @20, @0, @10 ]));
	hooks("kinds").changed = nullptr;
	hooks("kinds").render = [&](ImageEffect&, RenderFrame& frame) {
		XCTAssertTrue(kinds().bytes.in(frame.snapshot) == (Bytes{9, 8}));
		XCTAssertTrue(kinds().custom.in(frame.snapshot) == "{\"a\":1}");
		XCTAssertEqualWithAccuracy(kinds().curve.in(frame.snapshot, 1, 0.5), 0, 5e-3);
		return Error::none();
	};
	[self render:host frame:6];
	// A saved project opens with what the effect wrote.
	[host reopen];
	[self render:host frame:6];
}

- (void)testValuesWrittenAsTheEffectStartsReachTheHost
{
	hooks("kinds").created = [](ImageEffect& effect) {
		ParamSet& params = effect.params();
		XCTAssertTrue(params.set(kinds().number, 7).ok());
		XCTAssertTrue(params.set(kinds().text, "neu").ok());
		XCTAssertEqual(params.get(kinds().number), 7);
	};
	FxGripOfxTestHost *host = [self host:@"kinds"];
	[self checkNumbers:@[ @7 ] in:host of:@"Number"];
	XCTAssertEqualObjects([host parameterNamed:@"Text"].value, @"neu");
}

- (void)testAButtonRunsAndKeysAreWrittenAtTheirFrames
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	host.timeOffset = CMTimeMake(108000 * 5, 30);
	hooks("kinds").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
		XCTAssertTrue(change.name == "button");
		ParamSet& params = effect.params();
		const Time now = change.time;
		XCTAssertTrue(params.set(kinds().number, 1, now).ok());
		XCTAssertTrue(params.set(kinds().number, 9, now + 4).ok());
		XCTAssertEqualWithAccuracy(params.get(kinds().number, now + 1), 3, 1e-9);
		std::vector<Time> times;
		XCTAssertTrue(params.keyTimes(kinds().number, times).ok());
		XCTAssertEqual(times.size(), 2u);
		XCTAssertTrue(params.set(kinds().number, 4, now + 8).ok());
		XCTAssertTrue(params.deleteKey(kinds().number, now + 4).ok());
	};
	host.playhead = 2;
	[host click:@"Button"];
	XCTAssertEqualObjects([host parameterNamed:@"Number"].keys, (@{ @2 : @1, @10 : @4 }));
	[self checkRules:host];
}

/*! A host rounds the times of its frames to its timescale. A coarse timescale is not a rounded one. */
- (void)testARoundedTimeCountsAsItsFrame
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	host.frameDuration = CMTimeMake(1001, 30000);
	Time seen = -1;
	hooks("kinds").render = [&](ImageEffect&, RenderFrame& frame) {
		seen = frame.args.time;
		fill(frame, simd_make_float4(0, 0, 0, 1));
		return Error::none();
	};
	for (int32_t frame = 0; frame < 60; ++frame) {
		const CMTime time = CMTimeConvertScale(CMTimeMultiply(host.frameDuration, frame), 600, kCMTimeRoundingMethod_Default);
		XCTAssertNotNil([host renderTime:time error:NULL]);
		XCTAssertEqual(seen, frame);
	}
	// As Final Cut Pro states the first two frames of a clip.
	XCTAssertNotNil([host renderTime:CMTimeMake(24, 30) error:NULL]);
	XCTAssertEqualWithAccuracy(seen, 23.976, 1e-3);
	XCTAssertNotNil([host renderTime:CMTimeMake(2500, 3000) error:NULL]);
	XCTAssertEqualWithAccuracy(seen, 24.975, 1e-3);
}

- (void)testAnEditWritesOutsideACallback
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	ImageEffect *effect = nullptr;
	hooks("kinds").changed = [&](ImageEffect& each, const InstanceChangedArgs&) { effect = &each; };
	[host click:@"Button"];
	XCTAssertTrue(effect != nullptr);
	XCTAssertEqual(static_cast<int>(effect->params().set(kinds().number, 9).code()), static_cast<int>(ErrorCode::WrongPhase));
	{
		const ParamSet::Edit edit(effect->params(), "Window");
		XCTAssertTrue(effect->params().set(kinds().number, 5).ok());
		XCTAssertEqual(effect->params().get(kinds().number), 5);
	}
	XCTAssertEqual(host.undoGroups, 1);
	[self checkNumbers:@[ @5 ] in:host of:@"Number"];
	[self checkRules:host];
}

- (void)testAWriteOfAnotherThreadReachesTheHost
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	ImageEffect *effect = nullptr;
	hooks("kinds").changed = [&](ImageEffect& each, const InstanceChangedArgs&) { effect = &each; };
	[host click:@"Button"];
	XCTAssertTrue(effect != nullptr);
	XCTestExpectation *done = [self expectationWithDescription:@"written"];
	dispatch_async(dispatch_get_global_queue(0, 0), ^{
		const ParamSet::Edit edit(effect->params(), "Background");
		XCTAssertTrue(effect->params().set(kinds().number, 5).ok());
		XCTAssertTrue(effect->params().set(kinds().number, 6).ok());
		XCTAssertEqual(effect->params().get(kinds().number), 6);
		XCTAssertTrue(effect->params().set(kinds().text, "später").ok());
		[done fulfill];
	});
	[self waitForExpectations:@[ done ] timeout:10];
	[host settle];
	[self checkNumbers:@[ @6 ] in:host of:@"Number"];
	XCTAssertEqualObjects([host parameterNamed:@"Text"].value, @"später");
	[self checkRules:host];
}

- (void)testAnEditIsOneUndoStep
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	hooks("kinds").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		const ParamSet::Edit edit(effect.params(), "Both");
		effect.params().set(kinds().number, 1);
		effect.params().set(kinds().whole, 3);
	};
	[host click:@"Button"];
	XCTAssertEqual(host.undoGroups, 1);
	[self checkNumbers:@[ @3 ] in:host of:@"Whole"];
	[self checkRules:host];
}

- (void)testARenderCannotWrite
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	hooks("kinds").render = [&](ImageEffect& effect, RenderFrame&) {
		XCTAssertEqual(static_cast<int>(effect.params().set(kinds().number, 9).code()), static_cast<int>(ErrorCode::WrongPhase));
		return Error::none();
	};
	host.sameObject = YES;
	[self render:host frame:0];
	[self checkNumbers:@[ @2 ] in:host of:@"Number"];
}

#pragma mark - Registration

- (void)testAnEffectIsRegisteredUnderAStableUUID
{
	NSDictionary *now = [classOf(@"versioned", 2) registeredPlugInInformation:(id)NSNull.null];
	NSDictionary *old = [classOf(@"versioned", 1) registeredPlugInInformation:(id)NSNull.null];
	XCTAssertEqualObjects(now[kProPlugPlugIn_UuidProperty], @"86767904-D6EB-5B13-A2BF-59DE6F5197DB");
	XCTAssertEqualObjects(old[kProPlugPlugIn_UuidProperty], @"B1DE0387-2423-5FC9-BBD3-584EC6673855");
	XCTAssertEqualObjects(now[kProPlugPlugIn_DisplayNameProperty], @"Fixture versioned");
	XCTAssertEqualObjects(old[kProPlugPlugIn_DisplayNameProperty], @"Fixture versioned 1");
	XCTAssertEqualObjects(now[kProPlugPlugIn_ProtocolNamesProperty], @[ @"FxFilter" ]);
	XCTAssertEqualObjects(now[kProPlugPlugInX_RegGroupNameProperty], old[kProPlugPlugInX_RegGroupNameProperty]);
	XCTAssertFalse([classOf(@"versioned", 2) conformsToProtocol:@protocol(FxAnalyzer)]);
}

- (void)testAnEffectThatCannotRunIsNotRegistered
{
	XCTAssertFalse([classOf(@"clash") isRegisteredPlugIn]);
	XCTAssertFalse([classOf(@"integers") isRegisteredPlugIn]);
}

#pragma mark - Contexts

- (void)testAGeneralEffectReadsItsClips
{
	FxGripOfxTestHost *host = [self host:@"general"];
	host.wells[@([host idOf:@"Over"])] = ^simd_float4(double x, double y, double frame) { return simd_make_float4(0, (float)(frame / 10), 0, 1); };
	hooks("general").render = [](ImageEffect& effect, RenderFrame& frame) {
		XCTAssertEqual(static_cast<int>(effect.context()), static_cast<int>(EffectKind::General));
		const InputImage *under = frame.input("Under");
		const InputImage *over = frame.input("Over");
		XCTAssertTrue(under != nullptr && over != nullptr && under->connected);
		const float g = over->connected ? reinterpret_cast<const float*>(over->view.pixel(1, 1))[1] : -1;
		fill(frame, simd_float4{reinterpret_cast<const float*>(under->view.pixel(1, 1))[0], g, 0, 1});
		return Error::none();
	};
	simd_float4 pixel = [[self render:host frame:5] pixelAtX:9 y:9];
	XCTAssertEqualWithAccuracy(pixel.x, 1.5 / 64, 1e-6);
	XCTAssertEqualWithAccuracy(pixel.y, 0.5, 1e-6);
	[host.wells removeAllObjects];
	XCTAssertEqual([[self render:host frame:5] pixelAtX:9 y:9].y, -1);
}

- (void)testARetimerShowsTheFrameOfItsSlider
{
	FxGripOfxTestHost *host = [self host:@"retimer"];
	host.source = ^simd_float4(double, double, double frame) { return simd_make_float4((float)(frame * frame), 0, 0, 1); };
	const auto shown = [&](double frame) { return [[self render:host frame:frame] pixelAtX:3 y:3].x; };
	[host set:@"Source Time" to:@12];
	XCTAssertEqual(shown(0), 144);
	XCTAssertEqual(shown(30), 144);
	[host set:@"Source Time" to:@12.25];
	XCTAssertEqualWithAccuracy(shown(30), 144 + 0.25 * 25, 1e-3);
	// The user animates the time.
	FxGripOfxTestParameter *time = [host parameterNamed:@"Source Time"];
	time.keys = [@{ @0: @20, @10: @0 } mutableCopy];
	XCTAssertEqual(shown(0), 400);
	XCTAssertEqual(shown(10), 0);
}

- (void)testAFailedRenderReportsItsError
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	hooks("kinds").render = [](ImageEffect&, RenderFrame&) { return Error::make(ErrorCode::Failed, "out of paint"); };
	NSError *error = nil;
	XCTAssertNil([host renderFrame:0 error:&error]);
	XCTAssertTrue([error.localizedDescription containsString:@"out of paint"], @"%@", error);
	error = nil;
	hooks("kinds").render = [](ImageEffect&, RenderFrame&) -> Error { throw std::runtime_error("thrown"); };
	XCTAssertNil([host renderFrame:0 error:&error]);
	XCTAssertTrue([error.localizedDescription containsString:@"thrown"], @"%@", error);
}

#pragma mark - Analysis

- (void)testAnalysisRecordsEachFrameAndKeepsThem
{
	FxGripOfxTestHost *host = [self host:@"analysis"];
	XCTAssertTrue([host.effect conformsToProtocol:@protocol(FxAnalyzer)]);
	host.frames = 20;
	host.source = ^simd_float4(double x, double y, double frame) { return simd_make_float4((float)(frame / 100), 0, 0, 1); };
	std::vector<AnalysisResult> results;
	AnalysisRequest request;
	request.first = 4;
	request.last = 12;
	request.step = 2;
	hooks("analysis").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
		if (change.name != "analyze") {
			return;
		}
		results.push_back(fixtures::analysisOf(effect)->run(effect, request, [](const ImageView& frame, Time time, long index, Bytes& record, bool& store) {
			XCTAssertEqual(time, index);
			XCTAssertTrue(frame.desc.bounds == (RectI{0, 0, 32, 20}));
			record = {static_cast<std::uint8_t>(std::lround(mean(frame) * 100))};
			store = index != 8;
			return Error::none();
		}));
	};
	[host click:@"Analyze"];
	XCTAssertEqual(results.size(), 1u);
	XCTAssertTrue(results.front().aborted && results.front().error.ok());
	XCTAssertEqual(host.analysisClip, 0);
	host.analysisScale = 0.5;	// The effect gets a frame in full size.
	NSInteger __block between = 0;
	[host analyzeAtMost:100 between:^(double) {
		// FxPlug asks for the state and renders while an analysis runs.
		between++;
		[self render:host frame:3];
	}];
	XCTAssertEqual(between, 9);
	[host settle];
	XCTAssertEqual(results.size(), 2u);
	XCTAssertFalse(results.back().aborted);
	XCTAssertTrue(results.back().error.ok());
	XCTAssertEqual(results.back().framesAnalyzed, 5);
	XCTAssertEqual(results.back().framesStored, 4);

	hooks("analysis").render = [](ImageEffect& effect, RenderFrame& frame) {
		const std::optional<Bytes> record = fixtures::analysisOf(effect)->recordAt(frame.args.time);
		fill(frame, simd_float4{record ? static_cast<float>(record->front()) : -1.0f, 0, 0, 1});
		return Error::none();
	};
	const auto check = [&] {
		XCTAssertEqual([[self render:host frame:3] pixelAtX:0 y:0].x, -1);
		XCTAssertEqual([[self render:host frame:4] pixelAtX:0 y:0].x, 4);
		XCTAssertEqual([[self render:host frame:9] pixelAtX:0 y:0].x, 6);
		XCTAssertEqual([[self render:host frame:12] pixelAtX:0 y:0].x, 12);
	};
	check();
	host.sameObject = YES;
	check();
	[host reopen];
	check();
}

- (void)testAnAnalysisReadsTheParametersOfTheClick
{
	FxGripOfxTestHost *host = [self host:@"analysis"];
	host.frames = 3;
	[self render:host frame:0];
	[host set:@"Level" to:@3];
	NSInteger passes = 0;
	hooks("analysis").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
		if (change.name != "analyze") {
			return;
		}
		ParamSet& params = effect.params();
		const auto check = [&] {
			XCTAssertEqual(params.get(fixtures::analyzed().level), 3);
			XCTAssertTrue(params.get(fixtures::analyzed().spot) == (Point2D{4, 5}));
			XCTAssertTrue(params.get(fixtures::analyzed().note) == "kept");
		};
		check();
		const AnalysisResult result = fixtures::analysisOf(effect)->run(effect, {}, [&](const ImageView&, Time, long, Bytes&, bool&) {
			passes++;
			check();
			return Error::none();
		});
		if (!result.aborted) {
			// The pass reads what it wrote.
			params.set(fixtures::analyzed().note, "tracked");
			XCTAssertTrue(params.get(fixtures::analyzed().note) == "tracked");
			params.set(fixtures::analyzed().level, 7, 2);
			XCTAssertEqual(params.get(fixtures::analyzed().level, 2.0), 7);
		}
	};
	[host click:@"Analyze"];
	[host analyzeAtMost:100 between:nil];
	[host settle];
	XCTAssertEqual(passes, 3);
	XCTAssertEqualObjects([host parameterNamed:@"Note"].value, @"tracked");
	XCTAssertEqualObjects([host parameterNamed:@"Level"].keys[@2], @7);
	[self checkRules:host];
}

- (void)testAnalysisOfAWellBackwardAndInterrupted
{
	FxGripOfxTestHost *host = [self host:@"analysis"];
	const UInt32 matte = [host idOf:@"Matte"];
	host.frames = 10;
	host.wells[@(matte)] = ^simd_float4(double x, double y, double frame) { return simd_make_float4((float)frame, 0, 0, 1); };
	std::vector<double> seen;
	AnalysisResult result;
	AnalysisRequest request;
	request.clip = "Matte";
	request.backward = true;
	hooks("analysis").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
		if (change.name != "analyze") {
			return;
		}
		result = fixtures::analysisOf(effect)->run(effect, request, [&](const ImageView& frame, Time time, long, Bytes&, bool&) {
			XCTAssertEqual(mean(frame), time);
			seen.push_back(time);
			return seen.size() == 6 ? Error::make(ErrorCode::Failed, "enough") : Error::none();
		});
	};
	[host click:@"Analyze"];
	XCTAssertEqual(host.analysisClip, matte);
	XCTAssertTrue(host.analysisBackward);
	[host analyzeAtMost:3 between:nil];
	XCTAssertTrue(seen == (std::vector<double>{9, 8, 7}));
	XCTAssertTrue(result.aborted);
	XCTAssertEqual(result.framesAnalyzed, 3);

	// An error of the effect ends its pass, and the host still delivers the rest.
	seen.clear();
	[host click:@"Analyze"];
	[host analyzeAtMost:100 between:nil];
	XCTAssertEqual(seen.size(), 6u);
	XCTAssertTrue(result.error.describe().find("enough") != std::string::npos);

	request.clip = "None";
	[host click:@"Analyze"];
	XCTAssertEqual(host.analysisClip, -1);
	XCTAssertEqual(static_cast<int>(result.error.code()), static_cast<int>(ErrorCode::NotFound));
	[host settle];
	[self checkRules:host];
}

- (void)testAnEffectThatEndsDuringAnAnalysisStopsIt
{
	std::atomic<int> ended{0};
	__weak FxGripTileableEffect *gone = nil;
	@autoreleasepool {
		FxGripOfxTestHost *host = [self host:@"analysis"];
		hooks("analysis").changed = [&](ImageEffect& effect, const InstanceChangedArgs& change) {
			if (change.name == "analyze") {
				const AnalysisResult result = fixtures::analysisOf(effect)->run(effect, {}, [](const ImageView&, Time, long, Bytes&, bool&) { return Error::none(); });
				ended += result.aborted && result.framesAnalyzed == 1 ? 1 : 0;
			}
		};
		[host click:@"Analyze"];
		FxGripTileableEffect *effect = host.effect;
		gone = effect;
		id<FxAnalyzer> analyzer = (id<FxAnalyzer>)effect;
		XCTAssertTrue([analyzer setupAnalysisForTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(5, 30)) frameDuration:CMTimeMake(1, 30) error:NULL]);
		FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){0, 0, 4, 4} pixelFormat:kCVPixelFormatType_128RGBAFloat device:MTLCreateSystemDefaultDevice()];
		XCTAssertTrue([analyzer analyzeFrame:tile atTime:kCMTimeZero error:NULL]);
		[host removeEffect];
	}
	XCTAssertNil(gone);
	XCTAssertEqual(ended.load(), 1);
}

#pragma mark - Features

- (void)testAnOlderProjectIsMigrated
{
	FxGripOfxTestHost *host = [FxGripOfxTestHost hostWithClass:classOf(@"versioned", 2)];
	XCTAssertTrue(fixtures::migrations().empty());
	XCTAssertGreaterThan([[host parameterNamed:@"State"].value length], 0u);	// The new instance recorded its version.
	const std::string state = encodeInstanceState({{std::string(Versioning::kPersistenceKey), Versioning::encode({1, Version{1, 0, 0}})}});
	[host set:@"State" to:@(state.c_str())];
	[host set:@"Brightness" to:@4];
	[host reopen];
	NSInteger renders = 0;
	hooks("versioned").render = [&](ImageEffect& effect, RenderFrame& frame) {
		renders++;
		XCTAssertEqual(frame.snapshot.number(effect.params().handle("gain").id), 4);
		return Error::none();
	};
	[self render:host frame:0];
	[host settle];
	[self checkNumbers:@[ @4 ] in:host of:@"Gain"];
	XCTAssertTrue(fixtures::migrations() == (std::vector<std::pair<unsigned, unsigned>>{{1, 2}}));
	XCTAssertFalse([[host parameterNamed:@"State"].value isEqual:@(state.c_str())]);
	[host reopen];
	[self render:host frame:0];
	XCTAssertEqual(fixtures::migrations().size(), 1u);
	XCTAssertEqual(renders, 2);
}

- (void)testRulesHideAndDisableParameters
{
	FxGripOfxTestHost *host = [self host:@"rules"];
	const auto hidden = [&](NSString *name) { return ([host parameterNamed:name].flags & kFxParameterFlag_HIDDEN) != 0; };
	const auto disabled = [&](NSString *name) { return ([host parameterNamed:name].flags & kFxParameterFlag_DISABLED) != 0; };
	[host settle];
	XCTAssertTrue(hidden(@"Softness"));
	XCTAssertFalse(disabled(@"Amount"));
	[host change:@"Mode" to:@1];
	XCTAssertFalse(hidden(@"Softness"));
	[host change:@"Bypass" to:@YES];
	XCTAssertTrue(disabled(@"Amount"));
	XCTAssertFalse(hidden(@"Amount"));
	[host change:@"Bypass" to:@NO];
	XCTAssertFalse(disabled(@"Amount"));
	[self checkRules:host];
}

- (void)testABakeMadeInARenderIsKept
{
	FxGripOfxTestHost *host = [self host:@"bake"];
	NSInteger simulated = 0;
	hooks("bake").render = [&](ImageEffect& effect, RenderFrame& frame) {
		SimulationStore& store = fixtures::bakeOf(effect)->store();
		const long step = std::lround(frame.args.time);
		store.invalidateIfSignatureChanged("world");
		if (!store.transformsAt(step, "world")) {
			simulated++;
			store.setTransforms(step, {{"body", Float4x4{}}}, "world");
		}
		return Error::none();
	};
	host.sameObject = YES;
	[self render:host frame:3];
	XCTAssertEqual(simulated, 1);
	[self render:host frame:3];
	XCTAssertEqual(simulated, 1);
	[host settle];
	[host reopen];
	[self render:host frame:3];
	XCTAssertEqual(simulated, 1);
	// An object that has no parameters reads the bake from the plug-in state.
	host.sameObject = NO;
	[self render:host frame:3];
	XCTAssertEqual(simulated, 1);
	[self render:host frame:5];
	XCTAssertEqual(simulated, 2);
}

- (void)testTheSceneReachesARender
{
	FxGripOfxTestHost *host = [self host:@"scene"];
	hooks("scene").render = [](ImageEffect&, RenderFrame& frame) {
		const std::optional<SceneSnapshot> scene = sceneFrom(frame.snapshot);
		XCTAssertTrue(scene.has_value());
		fill(frame, simd_float4{scene ? static_cast<float>(scene->lights.size()) : -1.0f, 0, 0, 1});
		return Error::none();
	};
	XCTAssertEqual([[self render:host frame:0] pixelAtX:0 y:0].x, 0);
	FxGripOfxTestParameter *kind = nil;
	for (NSNumber *key in host.order) {
		if (kind == nil && [host.parameters[key].kind isEqualToString:@"menu"]) {
			kind = host.parameters[key];
		}
	}
	XCTAssertNotNil(kind);
	kind.value = @1;
	XCTAssertEqual([[self render:host frame:0] pixelAtX:0 y:0].x, 1);
}

- (void)testLabelsMenusAndTextAreLocalized
{
	FxGripOfxTestHost *host = [self host:@"localized"];
	XCTAssertEqualObjects([host parameterNamed:@"Betrag"].kind, @"float");
	XCTAssertEqualObjects([host parameterNamed:@"Modus"].entries, (@[ @"Eins", @"Zwei" ]));
	XCTAssertEqualObjects([host parameterNamed:@"Text"].value, @"Hallo");
	hooks("localized").changed = [](ImageEffect& effect, const InstanceChangedArgs&) {
		ParamSet& params = effect.params();
		Value text;
		XCTAssertTrue(params.read(params.handle("text").id, std::nullopt, text).ok());
		XCTAssertTrue(text.toText() == "text.hello");
		XCTAssertTrue(params.setLabel(params.handle("amount"), "label.other").ok());
	};
	[host change:@"Modus" to:@1];
	XCTAssertNotNil([host parameterNamed:@"Anderer Betrag"]);
	[self checkRules:host];
}

- (void)testAnUnlicensedStoreEffectMarksItsFramesAndItsMenusWork
{
	const std::size_t before = InstanceRegistry::shared().count("fixtures");
	FxGripOfxTestHost *host = [self host:@"store"];
	XCTAssertEqual(InstanceRegistry::shared().count("fixtures"), before + 1);
	hooks("store").render = [](ImageEffect&, RenderFrame& frame) {
		fill(frame, simd_float4{0.25f, 0.25f, 0.25f, 1});
		return Error::none();
	};
	host.size = CGSizeMake(320, 200);
	const auto marked = [&] {
		FxGripTilePixels *pixels = [self render:host frame:0];
		NSInteger other = 0;
		for (NSInteger y = 0; y < 200; y++) {
			for (NSInteger x = 0; x < 320; x++) {
				other += [pixels pixelAtX:x y:y].x != 0.25f ? 1 : 0;
			}
		}
		return other;
	};
	NSString *about = nil;
	NSString *debug = nil;
	for (NSNumber *key in host.order) {
		FxGripOfxTestParameter *each = host.parameters[key];
		about = [each.entries containsObject:@"Made for a test"] ? each.name : about;
		debug = [each.entries containsObject:@"License: force Licensed"] ? each.name : debug;
	}
	XCTAssertNotNil(about);
	XCTAssertNotNil(debug);
	const auto pick = [&](NSString *menu, NSString *entry) {
		const NSUInteger index = [[host parameterNamed:menu].entries indexOfObject:entry];
		XCTAssertNotEqual(index, NSNotFound, @"%@", entry);
		[host change:menu to:@(index)];
		[host settle];
		[self checkNumbers:@[ @0 ] in:host of:menu];	// The menu returns to its first row.
	};
	pick(debug, @"License: force Unlicensed");
	XCTAssertGreaterThan(marked(), 100);
	pick(debug, @"License: force Licensed");
	XCTAssertEqual(marked(), 0);
	XCTAssertTrue(([host parameterNamed:@"Hidden"].flags & kFxParameterFlag_HIDDEN) != 0);
	pick(debug, @"Reveal hidden parameters");
	XCTAssertFalse(([host parameterNamed:@"Hidden"].flags & kFxParameterFlag_HIDDEN) != 0);
	pick(about, @"Version 1");
	[self checkRules:host];
}

#pragma mark - Windows

- (void)waitUntil:(BOOL (^)(void))done line:(int)line
{
	for (int i = 0; i < 200 && !done(); i++) {
		[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
	}
	XCTAssertTrue(done(), @"line %d", line);
}

- (void)testAWindowOfTheHostHoldsTheEffectsView
{
	FxGripOfxTestHost *host = [self host:@"window"];
	NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
	EffectWindow *window = nullptr;
	const auto closed = std::make_shared<int>(0);
	WindowSize least{200, 100};
	std::optional<WindowSize> most;
	hooks("window").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		window = fixtures::windowOf(effect);
		window->setContentView(retainNativeView((__bridge void*)view));
		window->onClosed = [closed] { ++*closed; };
		XCTAssertTrue((most ? window->present(least, *most) : window->present(least)).ok());
	};
	[host click:@"Open"];
	XCTAssertTrue(window->presented());
	[self waitUntil:^{ return (BOOL)(view.window != nil); } line:__LINE__];
	XCTAssertEqual(view.window, host.window);
	// The host's view is wider than the window asked for.
	XCTAssertTrue(NSEqualRects([view convertRect:view.bounds toView:nil], NSMakeRect(0, 0, 200, 100)), @"%@", NSStringFromRect(view.frame));
	XCTAssertTrue(CGSizeEqualToSize(host.largestWindow, CGSizeZero));

	least = {240, 120};
	most = WindowSize{480, 360};
	[host click:@"Open"];
	[self waitUntil:^{ return NSEqualSizes(view.frame.size, host.window.contentView.bounds.size); } line:__LINE__];
	XCTAssertEqual(host.largestWindow.width, 480);
	XCTAssertEqual(host.windowsMade, 1);
	[host.window setContentSize:NSMakeSize(300, 200)];
	XCTAssertTrue(NSEqualSizes(view.frame.size, NSMakeSize(300, 200)));

	[host userClosesWindow];
	[self waitUntil:^{ return (BOOL)(*closed == 1); } line:__LINE__];
	XCTAssertFalse(window->presented());
	XCTAssertEqual(host.windowsClosed, 0);
	[host click:@"Open"];
	[self waitUntil:^{ return (BOOL)(view.window != nil); } line:__LINE__];
	XCTAssertEqual(host.windowsMade, 2);
	XCTAssertTrue(window->close());
	XCTAssertNil(view.window);
	XCTAssertEqual(host.windowsClosed, 1);
	[host settle];
	XCTAssertEqual(*closed, 1);
}

- (void)testAClosedWindowCanOpenAgainFromItsHandler
{
	FxGripOfxTestHost *host = nil;
	EffectWindow *window = nullptr;
	hooks("window").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		window = fixtures::windowOf(effect);
		window->onClosed = [&] { XCTAssertTrue(window->present({50, 50}).ok()); };
		XCTAssertTrue(window->present({60, 60}).ok());
	};
	@autoreleasepool {
		host = [self host:@"window"];
		[host click:@"Open"];
		[self waitUntil:^{ return (BOOL)(host.window != nil); } line:__LINE__];
		[host settle];
		[host userClosesWindow];
		[self waitUntil:^{ return (BOOL)(host.window != nil); } line:__LINE__];
		XCTAssertEqual(host.windowsMade, 2);
		XCTAssertEqual(NSHeight(host.window.contentView.bounds), 50);
		[host settle];
		XCTAssertEqual(host.windowsClosed, 0);
		[host removeEffect];
	}
	// The window ends with the effect.
	[self waitUntil:^{ return (BOOL)(host.windowsClosed == 1); } line:__LINE__];
}

- (void)testAHostWithoutAWindowSaysSo
{
	FxGripOfxTestHost *host = [self host:@"window"];
	EffectWindow *window = nullptr;
	Error error;
	hooks("window").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		window = fixtures::windowOf(effect);
		error = window->present({60, 60});
	};
	host.withoutWindows = YES;
	[host click:@"Open"];
	XCTAssertEqual(static_cast<int>(error.code()), static_cast<int>(ErrorCode::Unsupported));
	XCTAssertFalse(window->presented());
	// A refused window opens at the next click.
	host.withoutWindows = NO;
	host.refusesWindows = YES;
	[host click:@"Open"];
	XCTAssertTrue(error.ok());
	[NSThread sleepForTimeInterval:0.05];
	[host settle];
	XCTAssertNil(host.window);
	host.refusesWindows = NO;
	[host click:@"Open"];
	[self waitUntil:^{ return (BOOL)(host.window != nil); } line:__LINE__];
	// A window the effect closes before the host has made it does not stay.
	hooks("window").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		static_cast<void>(fixtures::windowOf(effect)->present({60, 60}));
		XCTAssertTrue(fixtures::windowOf(effect)->close());
	};
	[host click:@"Open"];
	[self waitUntil:^{ return (BOOL)(host.window == nil); } line:__LINE__];
}

#pragma mark - Instances

- (void)testAnEffectObjectEndsWithItsHost
{
	__weak FxGripTileableEffect *gone = nil;
	__weak FxGripTileableEffect *plain = nil;
	@autoreleasepool {
		FxGripOfxTestHost *host = [self host:@"kinds"];
		gone = host.effect;
		FxGripOfxTestHost *other = [FxGripOfxTestHost hostWithClass:FxGripTileableEffect.class];
		plain = other.effect;
		[host removeEffect];
		[other removeEffect];
	}
	XCTAssertNil(plain);
	XCTAssertNil(gone);
}

- (void)testACopyOfAnEffectHasItsOwnState
{
	FxGripOfxTestHost *first = [self host:@"kinds"];
	FxGripOfxTestHost *second = [self host:@"kinds"];
	ImageEffect *seen[2] = {};
	int count = 0;
	hooks("kinds").changed = [&](ImageEffect& effect, const InstanceChangedArgs&) {
		seen[count++ % 2] = &effect;
		effect.params().set(kinds().whole, count + 1);
	};
	[first click:@"Button"];
	[second click:@"Button"];
	XCTAssertTrue(seen[0] != seen[1]);
	[self checkNumbers:@[ @2 ] in:first of:@"Whole"];
	[self checkNumbers:@[ @3 ] in:second of:@"Whole"];
}

- (void)testTilesOfOneFrameRenderAtOnce
{
	FxGripOfxTestHost *host = [self host:@"kinds"];
	host.sameObject = YES;
	std::atomic<int> renders{0};
	hooks("kinds").render = [&](ImageEffect&, RenderFrame& frame) {
		renders++;
		fill(frame, simd_float4{static_cast<float>(kinds().number.in(frame.snapshot)), 0, 0, 1});
		return Error::none();
	};
	NSError *error = nil;
	NSData *state = nil;
	XCTAssertTrue([host.effect pluginState:&state atTime:kCMTimeZero quality:kFxQuality_HIGH error:&error]);
	id<MTLDevice> device = MTLCreateSystemDefaultDevice();
	std::atomic<int> wrong{0};
	std::atomic<int> *failed = &wrong;
	dispatch_apply(32, dispatch_get_global_queue(0, 0), ^(size_t i) {
		const FxRect bounds = {.left = 0, .bottom = (SInt32)i, .right = 32, .top = (SInt32)i + 1};
		FxImageTile *source = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:device];
		FxImageTile *destination = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:device];
		const BOOL done = [host.effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:kCMTimeZero error:NULL];
		*failed += !done || [[FxGripTilePixels pixelsOfTile:destination error:NULL] pixelAtX:5 y:(NSInteger)i].x != 2 ? 1 : 0;
	});
	XCTAssertEqual(wrong.load(), 0);
	XCTAssertEqual(renders.load(), 32);
}

@end
