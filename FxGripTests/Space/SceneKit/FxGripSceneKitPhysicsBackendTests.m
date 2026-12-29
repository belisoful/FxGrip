/*!
	@file       FxGripSceneKitPhysicsBackendTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripSceneKitPhysicsBackendTests
	@abstract   Tests for FxGripSceneKitPhysicsBackend, the render backend that simulates SceneKit physics to a target time.
	@discussion Introduced in FxGrip 0.1.0. The tests confirm the backend identity, the reproducible catch-up simulation of a freely falling body, the recompute mode that re-simulates on every render, and the session cache that replays a memoized pose without further simulation steps.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripParticleSystem.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import <FxGrip/FxGripSceneKitPhysicsBackend.h>

@interface FxGripSceneKitPhysicsBackendTests : XCTestCase
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxGripSceneKitPhysicsBackendTests

- (void)setUp
{
	[super setUp];
	self.device = MTLCreateSystemDefaultDevice();
}

- (id<MTLTexture>)tinyTarget
{
	MTLTextureDescriptor *descriptor =
		[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:8 height:8 mipmapped:NO];
	descriptor.usage = MTLTextureUsageRenderTarget;
	descriptor.storageMode = MTLStorageModeShared;
	return [self.device newTextureWithDescriptor:descriptor];
}

// A fresh scene each call: a freely falling dynamic sphere (no floor, no collisions) plus a camera.
- (SCNScene *)fallingSceneWithBall:(SCNNode **)outBall pointOfView:(SCNNode **)outPOV
{
	SCNScene *scene = [SCNScene scene];

	SCNNode *ball = [SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:1.0]];
	ball.name = @"ball"; // the session cache keys body transforms by node name
	ball.position = SCNVector3Make(0.0, 10.0, 0.0);
	ball.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:nil];
	[scene.rootNode addChildNode:ball];

	SCNNode *cameraNode = [SCNNode node];
	cameraNode.camera = [SCNCamera camera];
	cameraNode.position = SCNVector3Make(0.0, 5.0, 30.0);
	[scene.rootNode addChildNode:cameraNode];

	if (outBall != NULL) { *outBall = ball; }
	if (outPOV != NULL) { *outPOV = cameraNode; }
	return scene;
}

- (float)ballHeightAfterSimulatingTo:(CFTimeInterval)seconds withBackend:(FxGripSceneKitPhysicsBackend *)backend
{
	SCNNode *ball = nil;
	SCNNode *pov = nil;
	SCNScene *scene = [self fallingSceneWithBall:&ball pointOfView:&pov];

	NSError *error = nil;
	BOOL ok = [backend renderScene:scene pointOfView:pov toTexture:[self tinyTarget] atTime:seconds error:&error];
	XCTAssertTrue(ok, @"render failed: %@", error);

	return ball.presentationNode.simdWorldPosition.y;
}

/*! @abstract A backend reports itself ready and identifies as "scenekit-metal-physics". */
- (void)testIdentity
{
	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	XCTAssertTrue(backend.isReady);
	XCTAssertEqualObjects(backend.backendIdentifier, @"scenekit-metal-physics");
}

/*! @abstract Simulating to a target time reproduces the same ball height across fresh scenes, the ball falls under gravity, and a shorter time falls less. */
- (void)testCatchUpSimulationIsReproducibleAndAdvances
{
	if (self.device == nil) {
		XCTSkip(@"No Metal device available");
	}

	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	backend.timeStep = 1.0 / 120.0;

	// Same target time, two independent fresh scenes: the result must reproduce.
	float halfFirst = [self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	float halfSecond = [self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	XCTAssertEqualWithAccuracy(halfFirst, halfSecond, 1e-3, @"the same frame reproduces the same result");

	// Physics actually ran: the ball fell from its start height.
	XCTAssertLessThan(halfFirst, 10.0f, @"the ball fell under gravity");

	// A shorter time falls less, and rendering the earlier time after the later one is unaffected.
	float quarter = [self ballHeightAfterSimulatingTo:0.25 withBackend:backend];
	XCTAssertGreaterThan(quarter, halfFirst, @"less time simulated means the ball has fallen less");
}

/*! @abstract In the default recompute mode, a second render of the same time doubles the total simulation steps. */
- (void)testRecomputeModeReSimulatesEveryRender
{
	if (self.device == nil) {
		XCTSkip(@"No Metal device available");
	}

	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	backend.timeStep = 1.0 / 120.0; // Recompute is the default mode

	[self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	NSUInteger afterFirst = backend.totalSimulationSteps;
	[self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	NSUInteger afterSecond = backend.totalSimulationSteps;

	XCTAssertGreaterThan(afterFirst, 0u);
	XCTAssertEqual(afterSecond, afterFirst * 2, @"recompute mode simulates again on the second render");
}

/*! @abstract In session-cache mode, a re-rendered time and an earlier memoized time add no simulation steps and replay the computed pose. */
- (void)testSessionCacheHitSkipsSimulationAndMatchesTheComputedResult
{
	if (self.device == nil) {
		XCTSkip(@"No Metal device available");
	}

	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	backend.timeStep = 1.0 / 120.0;
	backend.simulationMode = FxGripPhysicsSimulationModeSessionCache;

	float first = [self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	NSUInteger afterFirst = backend.totalSimulationSteps;
	XCTAssertGreaterThan(afterFirst, 0u, @"the first render simulated the trajectory");

	float second = [self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	NSUInteger afterSecond = backend.totalSimulationSteps;

	XCTAssertEqual(afterSecond, afterFirst, @"a cache hit runs no further simulation steps");
	XCTAssertEqualWithAccuracy(second, first, 1e-4, @"the replayed pose equals the computed pose");

	// An earlier step was memoized during the first render, so it is a hit too.
	[self ballHeightAfterSimulatingTo:0.25 withBackend:backend];
	XCTAssertEqual(backend.totalSimulationSteps, afterFirst, @"an earlier memoized step also hits");
}

#pragma mark Replayed frames

- (NSData *)pixelsOfScene:(SCNScene *)scene pointOfView:(SCNNode *)pointOfView atTime:(CFTimeInterval)seconds withBackend:(FxGripSceneKitPhysicsBackend *)backend
{
	enum { kSize = 128 };
	MTLTextureDescriptor *descriptor =
		[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:kSize height:kSize mipmapped:NO];
	descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
	descriptor.storageMode = MTLStorageModeShared;
	id<MTLTexture> texture = [self.device newTextureWithDescriptor:descriptor];
	NSError *error = nil;
	XCTAssertTrue([backend renderScene:scene pointOfView:pointOfView toTexture:texture atTime:seconds error:&error], @"%@", error);
	NSMutableData *pixels = [NSMutableData dataWithLength:kSize * kSize * 4];
	[texture getBytes:pixels.mutableBytes bytesPerRow:kSize * 4 fromRegion:MTLRegionMake2D(0, 0, kSize, kSize) mipmapLevel:0];
	return pixels;
}

- (NSData *)fallingBallPixelsAtTime:(CFTimeInterval)seconds withBackend:(FxGripSceneKitPhysicsBackend *)backend configure:(void (^)(SCNScene *scene, SCNNode *ball))configure
{
	SCNNode *ball = nil, *pointOfView = nil;
	SCNScene *scene = [self fallingSceneWithBall:&ball pointOfView:&pointOfView];
	ball.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
	ball.geometry.firstMaterial.diffuse.contents = NSColor.whiteColor;
	pointOfView.position = SCNVector3Make(0.0, 5.0, 12.0);
	if (configure != nil) {
		configure(scene, ball);
	}
	return [self pixelsOfScene:scene pointOfView:pointOfView atTime:seconds withBackend:backend];
}

- (FxGripSceneKitPhysicsBackend *)cachingBackend
{
	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	backend.simulationMode = FxGripPhysicsSimulationModeSessionCache;
	backend.clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
	return backend;
}

/*! @abstract A frame drawn from the cache has the pixels of the frame that simulated, also between two steps. */
- (void)testAReplayedFrameHasThePixelsOfTheSimulatedOne
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	FxGripSceneKitPhysicsBackend *backend = [self cachingBackend];
	for (NSNumber *time in @[ @0.8, @(0.8 + 0.4 / 60.0) ]) {
		[backend resetSimulationCache];
		NSData *simulated = [self fallingBallPixelsAtTime:time.doubleValue withBackend:backend configure:nil];
		const NSUInteger steps = backend.totalSimulationSteps;
		NSData *replayed = [self fallingBallPixelsAtTime:time.doubleValue withBackend:backend configure:nil];
		XCTAssertEqual(backend.totalSimulationSteps, steps);
		XCTAssertEqualObjects(simulated, replayed, @"time %@", time);

		FxGripSceneKitPhysicsBackend *still = [self cachingBackend];
		XCTAssertNotEqualObjects(replayed, [self fallingBallPixelsAtTime:0.0 withBackend:still configure:nil], @"the ball has left its start");
	}
}

/*! @abstract A draw gives the scene's bodies and world back as it found them. */
- (void)testADrawLeavesTheBodyTypeAndTheWorldSpeed
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	FxGripSceneKitPhysicsBackend *backend = [self cachingBackend];
	for (int pass = 0; pass < 2; pass++) {
		__block SCNScene *drawn = nil;
		__block SCNNode *body = nil;
		[self fallingBallPixelsAtTime:0.3 withBackend:backend configure:^(SCNScene *scene, SCNNode *ball) {
			drawn = scene;
			body = ball;
		}];
		XCTAssertEqual(drawn.physicsWorld.speed, 1.0);
		XCTAssertEqual(body.physicsBody.type, SCNPhysicsBodyTypeDynamic);
	}
}

/*! @abstract A dynamic body without a name of its own has no stored pose, so its scene simulates every time. */
- (void)testABodyWithoutItsOwnNameIsSimulatedEveryTime
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	for (NSString *name in @[ @"", @"ball" ]) {
		FxGripSceneKitPhysicsBackend *backend = [self cachingBackend];
		void (^addSecond)(SCNScene *, SCNNode *) = ^(SCNScene *scene, SCNNode *ball) {
			SCNNode *second = [ball copy];
			second.physicsBody = [SCNPhysicsBody bodyWithType:SCNPhysicsBodyTypeDynamic shape:nil];
			second.name = name;
			second.position = SCNVector3Make(3.0, 10.0, 0.0);
			[scene.rootNode addChildNode:second];
		};
		NSData *first = [self fallingBallPixelsAtTime:0.5 withBackend:backend configure:addSecond];
		const NSUInteger steps = backend.totalSimulationSteps;
		XCTAssertEqualObjects(first, [self fallingBallPixelsAtTime:0.5 withBackend:backend configure:addSecond]);
		XCTAssertEqual(backend.totalSimulationSteps, steps * 2, @"name '%@'", name);
	}
}

/*! @abstract The cache holds no particles, so a scene with a particle system draws them on every render. */
- (void)testParticlesShowInEveryFrameWithTheCacheOn
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	FxGripSceneKitPhysicsBackend *backend = [self cachingBackend];
	void (^addParticles)(SCNScene *, SCNNode *) = ^(SCNScene *scene, SCNNode *ball) {
		FxGripParticleSystem *particles = [FxGripParticleSystem.alloc init];
		particles.birthRate = 200.0;
		particles.loops = YES;
		particles.particleLifeSpan = 2.0;
		particles.particleSize = 0.3;
		particles.particleVelocity = 4.0;
		particles.emittingDirection = SCNVector3Make(-1.0, 0.0, 0.0);
		SCNNode *emitter = [SCNNode node];
		emitter.position = SCNVector3Make(0.0, 5.0, 0.0);
		[emitter addParticleSystem:particles];
		[scene.rootNode addChildNode:emitter];
	};
	NSData *first = [self fallingBallPixelsAtTime:0.5 withBackend:backend configure:addParticles];
	NSData *second = [self fallingBallPixelsAtTime:0.5 withBackend:backend configure:addParticles];
	XCTAssertEqualObjects(first, second);
	XCTAssertNotEqualObjects(first, [self fallingBallPixelsAtTime:0.5 withBackend:backend configure:nil]);
}

#pragma mark What the scene states

/*! @abstract A simulation that starts hours in takes the steps of its own length and gives the pose of one from zero. */
- (void)testTheScenesStartGoesBeforeTheBackends
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	FxGripSceneKitPhysicsBackend *backend = [FxGripSceneKitPhysicsBackend backend];
	const float fromZero = [self ballHeightAfterSimulatingTo:0.5 withBackend:backend];
	const NSUInteger steps = backend.totalSimulationSteps;

	SCNNode *ball = nil, *pointOfView = nil;
	SCNScene *scene = [self fallingSceneWithBall:&ball pointOfView:&pointOfView];
	scene.fxg_simulationStartTime = @7200.0;
	XCTAssertTrue([backend renderScene:scene pointOfView:pointOfView toTexture:[self tinyTarget] atTime:7200.5 error:NULL]);
	XCTAssertEqual(backend.totalSimulationSteps, steps * 2);
	XCTAssertEqualWithAccuracy(ball.presentationNode.simdWorldPosition.y, fromZero, 1e-3f);
}

/*! @abstract Frames with different signatures keep their own steps, and going back to the first simulates nothing. */
- (void)testEachSignatureKeepsItsSteps
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	FxGripSceneKitPhysicsBackend *backend = [self cachingBackend];
	NSData *(^render)(double) = ^(double gravity) {
		return [self fallingBallPixelsAtTime:0.8 withBackend:backend configure:^(SCNScene *scene, SCNNode *ball) {
			scene.physicsWorld.gravity = SCNVector3Make(0.0, -gravity, 0.0);
			scene.fxg_simulationSignature = [NSString stringWithFormat:@"%a", gravity];
		}];
	};
	NSData *weak = render(3.0), *strong = render(12.0);
	const NSUInteger steps = backend.totalSimulationSteps;
	XCTAssertNotEqualObjects(weak, strong);
	XCTAssertEqualObjects(render(3.0), weak);
	XCTAssertEqualObjects(render(12.0), strong);
	XCTAssertEqual(backend.totalSimulationSteps, steps);
}

/*! @abstract A simulation takes the same course from every start, and is at rest at the start itself. */
- (void)testTheCourseDoesNotDependOnTheStartTime
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	const CFTimeInterval step = 1.0 / 60.0;
	for (NSNumber *count in @[ @0, @1, @2, @10 ]) {
		NSMutableArray<NSNumber *> *heights = [NSMutableArray array];
		for (NSNumber *start in @[ @0.0, @0.7, @-4.0, @1000.3, @36000.0 ]) {
			FxGripSceneKitPhysicsBackend *backend = [[FxGripSceneKitPhysicsBackend alloc] init];
			backend.timeStep = step;
			backend.simulationStartTime = start.doubleValue;
			const float height = [self ballHeightAfterSimulatingTo:start.doubleValue + count.doubleValue * step withBackend:backend];
			[heights addObject:@(height)];
		}
		// Each step adds to the speed and then moves the ball by it, so a fall of n steps is a sum of n speeds.
		const float expected = 10.0 - 9.8 * step * step * count.doubleValue * (count.doubleValue + 1.0) / 2.0;
		for (NSNumber *height in heights) {
			XCTAssertEqualWithAccuracy(height.floatValue, expected, 2e-3, @"after %@ steps", count);
			XCTAssertEqualWithAccuracy(height.floatValue, heights[1].floatValue, 1e-4, @"after %@ steps", count);
		}
	}
}

/*! @abstract A renderer that drew another time before gives the same course. */
- (void)testARendererThatDrewAnotherTimeStartsAnew
{
	XCTSkipIf(self.device == nil, @"No Metal device available");
	const CFTimeInterval step = 1.0 / 60.0;
	FxGripSceneKitPhysicsBackend *fresh = [[FxGripSceneKitPhysicsBackend alloc] init];
	const float expected = [self ballHeightAfterSimulatingTo:20.0 * step withBackend:fresh];
	FxGripSceneKitPhysicsBackend *backend = [[FxGripSceneKitPhysicsBackend alloc] init];
	for (NSNumber *start in @[ @0.0, @36000.0, @0.7, @7200.0, @0.0, @-4.0, @90000.0 ]) {
		backend.simulationStartTime = start.doubleValue;
		const float height = [self ballHeightAfterSimulatingTo:start.doubleValue + 20.0 * step withBackend:backend];
		XCTAssertEqualWithAccuracy(height, expected, 1e-4, @"from %@", start);
	}
}

@end
