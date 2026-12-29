// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FeatureEffects.hpp"

using namespace aegrip;

@interface SpaceTests : XCTestCase
@end

@implementation SpaceTests {
	AETestHost *_host;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_host.imageSize = CGSizeMake(200, 100);
	_host.painter = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { *pixel = simd_make_float4(static_cast<float>(x) / 200, static_cast<float>(y) / 100, 0.5F, 1); };
}

- (void)testTheLayerFillsTheFrameAtFirst
{
	FxGripTileableEffect *effect = [_host addEffect:@"Staged"];
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	XCTAssertNil(_host.lastError);
	AEAssertImage(out, 0.006, ^(NSInteger x, NSInteger y) { return simd_make_float4(static_cast<float>(x) / 200, static_cast<float>(y) / 100, 0.5F, 1); });
	XCTAssertTrue(fixtures::lastScene().lights.empty());
}

- (void)testTheParametersMakeTheScene
{
	FxGripTileableEffect *effect = [_host addEffect:@"Staged"];
	const std::vector<SceneParameter> list = sceneParameters(2);
	const auto identifierOf = [&](const std::string &key) {
		UInt32 identifier = 100;
		for (const SceneParameter &each : list) {
			if (each.key == key) {
				return identifier;
			}
			identifier += each.form == SceneParameter::Form::Group ? 2 : 1;
		}
		XCTFail(@"%s", key.c_str());
		return identifier;
	};
	const UInt32 place = identifierOf("cameraPositionX");
	_host[place].keys[[NSValue valueWithCMTime:[_host timeOfFrame:0]]] = @[ @0 ];
	_host[place].keys[[NSValue valueWithCMTime:[_host timeOfFrame:10]]] = @[ @1 ];
	// The menu counts from 0 in FxPlug, and the fourth entry is a spot.
	_host[identifierOf("light2Kind")].value = @[ @4 ];
	_host[identifierOf("light2Color")].value = @[ @0.25, @0.5, @0.75 ];
	XCTAssertNotNil([_host renderEffect:effect frame:5]);
	const SceneSnapshot scene = fixtures::lastScene();
	XCTAssertEqualWithAccuracy(scene.camera.cameraToWorld.translationPart().x, 0.5, 1e-5);
	XCTAssertTrue(scene.previousCamera && scene.nextCamera);
	XCTAssertEqualWithAccuracy(scene.previousCamera->translationPart().x, 0.4, 1e-5);
	XCTAssertEqualWithAccuracy(scene.cameraMotion().linearVelocity.x, 3, 1e-3);
	XCTAssertEqual(scene.lights.size(), 1u);
	if (scene.lights.empty()) {
		return;
	}
	XCTAssertEqual(scene.lights.front().kind, LightKind::Spot);
	XCTAssertEqualWithAccuracy(scene.lights.front().color.b, 0.75, 1e-6);
}

- (void)testTheHostsCameraAndLights
{
	_host.lights = @[ [NSColor colorWithSRGBRed:0.25 green:0.5 blue:0.75 alpha:1] ];
	FxGripTileableEffect *effect = [_host addEffect:@"Staged"];
	XCTAssertEqualObjects(_host[100].type, @"toggle");
	_host[100].value = @[ @YES ];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	SceneSnapshot scene = fixtures::lastScene();
	// The height of the image is 1. The camera is 100 pixels in front of its center, and sees a tenth of it there.
	const Float3 eye = scene.camera.cameraToWorld.translationPart();
	XCTAssertEqualWithAccuracy(eye.x, 0, 1e-5);
	XCTAssertEqualWithAccuracy(eye.y, 0, 1e-5);
	XCTAssertEqualWithAccuracy(eye.z, 1, 1e-5);
	XCTAssertEqualWithAccuracy(scene.camera.focalLength, 240, 1e-3);
	XCTAssertEqual(scene.lights.size(), 1u);
	if (scene.lights.empty()) {
		return;
	}
	const SceneLight light = scene.lights.front();
	XCTAssertEqual(light.kind, LightKind::Spot);
	XCTAssertEqualWithAccuracy(light.position.x, 0.01, 1e-5);
	XCTAssertEqualWithAccuracy(light.position.y, 0.02, 1e-5);
	XCTAssertEqualWithAccuracy(light.position.z, 0.3, 1e-5);
	XCTAssertEqualWithAccuracy(light.direction.z, -1, 1e-5);
	XCTAssertEqualWithAccuracy(light.coneAngle, 45, 1e-3);
	XCTAssertEqualWithAccuracy(light.falloffAngle, 45, 1e-3);
	XCTAssertEqualWithAccuracy(light.color.g, 0.5, 1e-3);
	XCTAssertEqualWithAccuracy(light.intensity, 0.5, 1e-6);

	_host.lights = @[];
	FxGripTilePixels *out = [_host renderEffect:effect frame:0];
	XCTAssertNil(_host.lastError);
	AEAssertImage(out, 0.002, ^(NSInteger x, NSInteger y) {
		return simd_make_float4(static_cast<float>(99.5 + (static_cast<double>(x) - 99.5) / 10) / 200, static_cast<float>(49.5 + (static_cast<double>(y) - 49.5) / 10) / 100, 0.5F, 1);
	});

	_host[100].value = @[ @NO ];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	XCTAssertEqualWithAccuracy(fixtures::lastScene().camera.focalLength, 50, 1e-6);
}

/*! A project from a host with a scene opens in one without, so the switch is there in both. */
- (void)testAHostWithoutASceneUsesTheParameters
{
	FxGripTileableEffect *effect = [_host addEffect:@"Staged"];
	XCTAssertEqualObjects(_host[100].type, @"toggle");
	_host[100].value = @[ @YES ];
	XCTAssertNotNil([_host renderEffect:effect frame:0]);
	XCTAssertEqualWithAccuracy(fixtures::lastScene().camera.focalLength, 50, 1e-6);
}

@end
