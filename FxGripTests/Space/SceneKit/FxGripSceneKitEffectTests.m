/*!
	@file       FxGripSceneKitEffectTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripSceneKitEffectTests
	@abstract   Tests for FxGripSceneKitEffect, the SceneKit engine subclass that builds a per-render scene and delegates to a space backend.
	@discussion Introduced in FxGrip 0.1.0. The tests cover the default and replaceable backend, the per-render scene and camera, the apply hook, the physics-bake backend upgrade, the scene-template round trip, and the per-render installation of inter-particle forces. Stub and hook subclasses stand in for a plugin's own space effect.
*/

#import <XCTest/XCTest.h>
#import <SceneKit/SceneKit.h>
#import <FxGrip/FxGripSceneKitEffect.h>
#import <FxGrip/FxGripSceneKitBackend.h>
#import <FxGrip/FxGripSceneKitPhysicsBackend.h>
#import <FxGrip/FxGripPhysicsSimulationStore.h>
#import <FxGrip/FxGripPhysicsBake.h>
#import <FxGrip/FxGripParticleInteraction.h>
#import <FxGrip/SCNParticleSystem+FxGripInteraction.h>
#import <FxGrip/SCNScene+FxGripInteraction.h>
#import <FxGrip/SCNPhysicsField+FxGripInteraction.h>
#import <FxGrip/NSCoder+FxPlug.h>
#import <CoreVideo/CoreVideo.h>
#import <Metal/Metal.h>
#import "FxPlugStub.h"

#pragma mark - Stub backend

@interface FxGripSpaceStubBackend : NSObject <FxGripSceneKitBackend>
@end

@implementation FxGripSpaceStubBackend
- (BOOL)isReady { return YES; }
- (NSString *)backendIdentifier { return @"stub"; }
- (BOOL)renderScene:(SCNScene *)scene
		pointOfView:(SCNNode *)pointOfView
		  toTexture:(id<MTLTexture>)texture
			 atTime:(CFTimeInterval)seconds
			  error:(NSError **)error { return YES; }
@end

#pragma mark - Seam subclass

@interface FxGripSpaceSeamEffect : FxGripSceneKitEffect
@property (nonatomic, assign) BOOL seamCalled;
@end

@implementation FxGripSpaceSeamEffect
- (BOOL)encodeSceneParametersIntoCoder:(NSCoder *)coder atTime:(CMTime)renderTime error:(NSError **)error
{
	self.seamCalled = YES;
	[coder encodeInteger:42 forKey:@"customValue"];
	return YES;
}
@end

#pragma mark - Apply-hook subclass

@interface FxGripSpaceApplyEffect : FxGripSceneKitEffect
@property (nonatomic, weak) SCNNode *receivedCameraNode;
@property (nonatomic, assign) BOOL applyCalled;
@end

@implementation FxGripSpaceApplyEffect
- (void)updateSceneContents:(SCNScene *)scene
				 cameraNode:(SCNNode *)cameraNode
				  fromCoder:(NSCoder *)coder
					 atTime:(CMTime)renderTime
			   cameraMotion:(FxGripCameraMotion)cameraMotion
{
	self.applyCalled = YES;
	self.receivedCameraNode = cameraNode;
}
@end

#pragma mark - Emitter subclass

// Adds one particle system in the apply hook, so the scene-wide interaction has a system to reach.
@interface FxGripSpaceEmitterEffect : FxGripSceneKitEffect
@property (nonatomic, strong) SCNParticleSystem *emittedSystem;
@property (nonatomic, strong) SCNNode *emitterNode;
@property (nonatomic, strong, nullable) FxGripParticleInteraction *systemInteraction;
@end

@implementation FxGripSpaceEmitterEffect
- (void)updateSceneContents:(SCNScene *)scene
				 cameraNode:(SCNNode *)cameraNode
				  fromCoder:(NSCoder *)coder
					 atTime:(CMTime)renderTime
			   cameraMotion:(FxGripCameraMotion)cameraMotion
{
	self.emittedSystem = [SCNParticleSystem particleSystem];
	self.emittedSystem.particleInteraction = self.systemInteraction;
	self.emitterNode = [SCNNode node];
	self.emitterNode.name = @"emitter";
	[self.emitterNode addParticleSystem:self.emittedSystem];
	[scene.rootNode addChildNode:self.emitterNode];
}
@end

#pragma mark - Template subclass

@interface FxGripSpaceTemplateEffect : FxGripSceneKitEffect
@property (nonatomic, strong) SCNNode *templateNode;
@end

@implementation FxGripSpaceTemplateEffect
- (SCNNode *)sceneTemplateNodeAtTime:(CMTime)renderTime { return self.templateNode; }
@end

#pragma mark - Tests

@interface FxGripSceneKitEffectTests : XCTestCase
@property (nonatomic, strong) FxGripSceneKitEffect *effect;
@end

@implementation FxGripSceneKitEffectTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripSceneKitEffect.alloc initWithAPIManager:(id _Nonnull)nil];
}

/*! @abstract A fresh effect's space backend and default backend both identify as "scenekit-metal". */
- (void)testDefaultBackendIsSceneKitMetal
{
	XCTAssertEqualObjects(self.effect.spaceBackend.backendIdentifier, @"scenekit-metal");
	XCTAssertEqualObjects([self.effect defaultSpaceBackend].backendIdentifier, @"scenekit-metal");
}

/*! @abstract Setting a backend replaces the default, and setting it to nil restores the "scenekit-metal" default. */
- (void)testBackendCanBeSetAndResetToDefault
{
	self.effect.spaceBackend = [FxGripSpaceStubBackend.alloc init];
	XCTAssertEqualObjects(self.effect.spaceBackend.backendIdentifier, @"stub");

	self.effect.spaceBackend = nil;
	XCTAssertEqualObjects(self.effect.spaceBackend.backendIdentifier, @"scenekit-metal");
}

- (NSCoder *)emptyDecoder
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract Each -buildSceneWithCoder: call returns its own scene and point-of-view camera node, parented to that scene's root with a camera container and lights but no source plane. */
- (void)testBuildSceneReturnsIndependentScenesEachWithACamera
{
	SCNNode *pov1 = nil;
	SCNScene *scene1 = [self.effect buildSceneWithCoder:[self emptyDecoder] sourceTile:nil atTime:kCMTimeZero pointOfView:&pov1];
	SCNNode *pov2 = nil;
	SCNScene *scene2 = [self.effect buildSceneWithCoder:[self emptyDecoder] sourceTile:nil atTime:kCMTimeZero pointOfView:&pov2];

	XCTAssertNotNil(scene1);
	XCTAssertNotNil(scene2);
	XCTAssertNotEqual(scene1, scene2, @"each render must get its own scene, not a shared instance");
	XCTAssertNotEqual(pov1, pov2);

	XCTAssertNotNil(pov1.camera);
	XCTAssertEqualObjects(pov1.parentNode, scene1.rootNode);
	// camera node + lights container; no plane because there is no source tile
	XCTAssertEqual(scene1.rootNode.childNodes.count, 2u);
}

/*! @abstract The update-scene apply hook fires during -buildSceneWithCoder: and receives the render point-of-view camera node. */
- (void)testApplyHookReceivesThePointOfViewCameraNode
{
	FxGripSpaceApplyEffect *effect = [FxGripSpaceApplyEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	SCNNode *pov = nil;
	[effect buildSceneWithCoder:[self emptyDecoder] sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];

	XCTAssertTrue(effect.applyCalled);
	XCTAssertNotNil(effect.receivedCameraNode.camera);
	XCTAssertEqualObjects(effect.receivedCameraNode, pov, @"the hook's camera node is the render point of view");
}

/*! @abstract -pluginCoder: calls the scene-parameters seam, whose encoded value is recoverable from the plugin state. */
- (void)testCaptureInvokesSceneParametersSeamAndEncodesIntoState
{
	FxGripSpaceSeamEffect *effect = [FxGripSpaceSeamEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	NSKeyedArchiver *coder = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];

	NSError *error = nil;
	BOOL ok = [effect pluginCoder:coder atTime:kCMTimeZero quality:(FxQuality)kFxQuality_HIGH error:&error];
	XCTAssertTrue(ok);
	XCTAssertTrue(effect.seamCalled, @"pluginCoder: must call the scene-parameters seam");

	[coder finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:coder.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	XCTAssertEqual([decoder decodeIntegerForKey:@"customValue"], 42);
}

/*! @abstract Physics bake is off by default, so the backend is the plain "scenekit-metal" backend and not the physics subclass. */
- (void)testPhysicsBakeDisabledByDefaultUsesPlainMetalBackend
{
	XCTAssertFalse(self.effect.physicsBakeEnabled);
	XCTAssertFalse([self.effect.spaceBackend isKindOfClass:FxGripSceneKitPhysicsBackend.class]);
	XCTAssertEqualObjects(self.effect.spaceBackend.backendIdentifier, @"scenekit-metal");
}

/*! @abstract Enabling physics bake upgrades the default backend to FxGripSceneKitPhysicsBackend. */
- (void)testEnablingPhysicsBakeUpgradesTheDefaultBackend
{
	self.effect.physicsBakeEnabled = YES;
	XCTAssertTrue([self.effect.spaceBackend isKindOfClass:FxGripSceneKitPhysicsBackend.class]);
}

/*! @abstract The engine-neutral store seam installs on a physics backend and switches it to
	session-cache mode, which is how FxGripPhysicsBake reaches the engine without naming it. */
- (void)testInstallingASimulationStoreReachesThePhysicsBackend
{
	self.effect.physicsBakeEnabled = YES;
	FxGripPhysicsMemoryStore *store = [FxGripPhysicsMemoryStore.alloc init];

	XCTAssertTrue([self.effect installPhysicsSimulationStore:store]);

	FxGripSceneKitPhysicsBackend *backend = (FxGripSceneKitPhysicsBackend *)self.effect.spaceBackend;
	XCTAssertEqualObjects(backend.simulationStore, store);
	XCTAssertEqual(backend.simulationMode, FxGripPhysicsSimulationModeSessionCache);
}

/*! @abstract A backend that does not simulate refuses the store, which leaves the bake inert. */
- (void)testInstallingASimulationStoreRefusesOnAPlainBackend
{
	XCTAssertFalse(self.effect.physicsBakeEnabled);
	FxGripPhysicsMemoryStore *store = [FxGripPhysicsMemoryStore.alloc init];
	XCTAssertFalse([self.effect installPhysicsSimulationStore:store]);
}

/*! @abstract Enabling physics bake leaves a plugin's own explicitly set backend in place. */
- (void)testEnablingPhysicsBakeKeepsAUserSetBackend
{
	FxGripSpaceStubBackend *stub = [FxGripSpaceStubBackend.alloc init];
	self.effect.spaceBackend = stub;
	self.effect.physicsBakeEnabled = YES;
	XCTAssertEqualObjects(self.effect.spaceBackend, stub, @"a plugin's own backend is not replaced");
}

/*! @abstract A scene template captured into plugin state is recreated in the per-render scene as an independent copy that keeps its child geometry. */
- (void)testSceneTemplateSerializesAndRecreatesAnIndependentCopy
{
	FxGripSpaceTemplateEffect *effect = [FxGripSpaceTemplateEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	SCNNode *content = [SCNNode node];
	content.name = @"authored";
	SCNNode *box = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1.0 height:1.0 length:1.0 chamferRadius:0.0]];
	box.name = @"box";
	[content addChildNode:box];
	effect.templateNode = content;

	// Capture archives the template into plugin state.
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	NSError *error = nil;
	XCTAssertTrue([effect pluginCoder:archiver atTime:kCMTimeZero quality:(FxQuality)kFxQuality_HIGH error:&error]);
	[archiver finishEncoding];

	// Render recreates it in the per-render scene.
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:decoder sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];

	SCNNode *recreated = [scene.rootNode childNodeWithName:@"authored" recursively:YES];
	XCTAssertNotNil(recreated, @"the authored template is recreated in the render scene");
	XCTAssertNotEqual(recreated, content, @"the recreated node is an independent copy");
	XCTAssertNotNil([scene.rootNode childNodeWithName:@"box" recursively:YES], @"the child geometry survived");
}

#pragma mark Scene-wide particle interaction

// Runs the capture pass on `effect` and returns a decoder over the plugin state it produced.
- (NSCoder *)decoderForCaptureOfEffect:(FxGripSceneKitEffect *)effect
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	NSError *error = nil;
	XCTAssertTrue([effect pluginCoder:archiver atTime:kCMTimeZero quality:(FxQuality)kFxQuality_HIGH error:&error], @"%@", error);
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract The scene-wide interaction travels through plugin state and reaches the rendered scene. */
- (void)testParticleInteractionRoundTripsIntoTheRenderedScene
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	FxGripParticleInteraction *interaction = [FxGripParticleInteraction gravityWithStrength:1.5];
	interaction.softening = 0.3;
	effect.particleInteraction = interaction;
	XCTAssertEqualWithAccuracy(effect.particleInteraction.gravityStrength, 1.5, 1e-9);

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertNotNil(scene.particleInteraction, @"the scene carries the decoded default");
	XCTAssertEqualWithAccuracy(scene.particleInteraction.gravityStrength, 1.5, 1e-9);
	XCTAssertNotNil(effect.emittedSystem.particleInteraction, @"the reconciliation reached the emitter");
	XCTAssertEqualWithAccuracy(effect.emittedSystem.particleInteraction.softening, 0.3, 1e-9);
}

/*! @abstract An effect with no interaction leaves the scene and its particle systems untouched. */
- (void)testNoParticleInteractionLeavesTheSceneBare
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	XCTAssertNil(effect.particleInteraction);

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertNil(scene.particleInteraction);
	XCTAssertNil(effect.emittedSystem.particleInteraction);
}

/*! @abstract A system that carries its own interaction keeps it against the scene-wide default. */
- (void)testSystemInteractionOverridesTheSceneDefault
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.particleInteraction = [FxGripParticleInteraction gravityWithStrength:1.5];
	FxGripParticleInteraction *own = [FxGripParticleInteraction gravityWithStrength:9.0];
	effect.systemInteraction = own;

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertEqualWithAccuracy(scene.particleInteraction.gravityStrength, 1.5, 1e-9);
	XCTAssertEqualWithAccuracy(effect.emittedSystem.particleInteraction.gravityStrength, 9.0, 1e-9);
}

/*! @abstract A declared interaction field is recreated each render on its named node, with its sources bound. */
- (void)testParticleInteractionFieldIsInstalledOnItsNamedNode
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	FxGripParticleInteraction *interaction = [FxGripParticleInteraction gravityWithStrength:2.0];
	effect.particleInteractionFields = @{ @"emitter": interaction };

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertNotNil(scene);
	SCNPhysicsField *field = effect.emitterNode.physicsField;
	XCTAssertNotNil(field, @"the named node carries a field");
	XCTAssertEqualWithAccuracy(field.particleInteraction.gravityStrength, 2.0, 1e-9);
	XCTAssertEqual(effect.emittedSystem.boundInteractionField, field, @"the emitter feeds the field");
	XCTAssertTrue(effect.emittedSystem.affectedByPhysicsFields);
}

/*! @abstract A field entry naming a node the scene does not contain is skipped. */
- (void)testUnknownFieldNodeNameIsSkipped
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.particleInteractionFields = @{ @"nosuchnode": [FxGripParticleInteraction gravityWithStrength:2.0] };

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertNotNil(scene);
	XCTAssertNil(effect.emitterNode.physicsField);
	XCTAssertNil(effect.emittedSystem.boundInteractionField);
}

/*! @abstract A system bound to a field is left alone by the scene-wide default. */
- (void)testFieldBoundSystemIsSkippedByTheSceneDefault
{
	FxGripSpaceEmitterEffect *effect = [FxGripSpaceEmitterEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.particleInteractionFields = @{ @"emitter": [FxGripParticleInteraction gravityWithStrength:2.0] };
	effect.particleInteraction = [FxGripParticleInteraction gravityWithStrength:7.0];

	SCNNode *pov = nil;
	SCNScene *scene = [effect buildSceneWithCoder:[self decoderForCaptureOfEffect:effect]
									   sourceTile:nil atTime:kCMTimeZero pointOfView:&pov];
	XCTAssertEqualWithAccuracy(scene.particleInteraction.gravityStrength, 7.0, 1e-9,
							   @"the scene still carries its default");
	XCTAssertNotNil(effect.emittedSystem.boundInteractionField);
	XCTAssertNil(effect.emittedSystem.particleInteraction,
				 @"the default does not displace the field's force");
}

@end

#pragma mark - The render dispatch

/*! Records the scene, point of view, and time the effect hands the backend, and can refuse readiness. */
@interface FxGripSceneKitRecordingBackend : NSObject <FxGripSceneKitBackend>
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, assign) BOOL renderSucceeds;
@property (nonatomic, assign) NSUInteger renderCount;
@property (nonatomic, strong, nullable) SCNScene *lastScene;
@property (nonatomic, strong, nullable) SCNNode *lastPointOfView;
@property (nonatomic, assign) CFTimeInterval lastSeconds;
@end

@implementation FxGripSceneKitRecordingBackend

- (instancetype)init
{
	self = [super init];
	if (self) {
		_ready = YES;
		_renderSucceeds = YES;
		_lastSeconds = -1.0;
	}
	return self;
}

- (BOOL)isReady { return self.ready; }
- (NSString *)backendIdentifier { return @"recording"; }

- (BOOL)renderScene:(SCNScene *)scene
		pointOfView:(SCNNode *)pointOfView
		  toTexture:(id<MTLTexture>)texture
			 atTime:(CFTimeInterval)seconds
			  error:(NSError **)error
{
	self.renderCount += 1;
	self.lastScene = scene;
	self.lastPointOfView = pointOfView;
	self.lastSeconds = seconds;
	return self.renderSucceeds;
}

@end

/*!
	Drives renderSceneFromCoder:sourceTile:toTexture:atTime:error:, which needs a destination Metal
	texture and, for the layer plane, a source FxImageTile. The FxPlugStub test framework supplies
	the tile class that FxPlug's binary-less SDK does not.
*/
@interface FxGripSceneKitEffectRenderTests : XCTestCase
@property (nonatomic, strong) FxGripSceneKitEffect *effect;
@property (nonatomic, strong) FxGripSceneKitRecordingBackend *backend;
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxGripSceneKitEffectRenderTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripSceneKitEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	self.backend = [FxGripSceneKitRecordingBackend.alloc init];
	self.effect.spaceBackend = self.backend;
	self.device = MTLCreateSystemDefaultDevice();
}

- (void)tearDown
{
	self.effect = nil;
	self.backend = nil;
	self.device = nil;
	[super tearDown];
}

- (NSCoder *)emptyCoder
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

- (id<MTLTexture>)destinationTexture
{
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
																						  width:16 height:16 mipmapped:NO];
	descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
	return [self.device newTextureWithDescriptor:descriptor];
}

/*! @abstract A ready backend receives the built scene, its camera as the point of view, and the render time in seconds. */
- (void)testAReadyBackendReceivesTheSceneAndItsCamera
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	NSError *error = nil;

	BOOL rendered = [self.effect renderSceneFromCoder:[self emptyCoder]
										   sourceTile:nil
											toTexture:[self destinationTexture]
											   atTime:CMTimeMake(3, 2)
												error:&error];

	XCTAssertTrue(rendered);
	XCTAssertNil(error);
	XCTAssertEqual(self.backend.renderCount, (NSUInteger)1);
	XCTAssertNotNil(self.backend.lastScene);
	XCTAssertNotNil(self.backend.lastPointOfView, @"the camera node is the point of view");
	XCTAssertEqualWithAccuracy(self.backend.lastSeconds, 1.5, 1e-9);
}

/*! @abstract An invalid render time reaches the backend as zero seconds. */
- (void)testAnInvalidRenderTimeReachesTheBackendAsZero
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	NSError *error = nil;

	XCTAssertTrue([self.effect renderSceneFromCoder:[self emptyCoder]
										 sourceTile:nil
										  toTexture:[self destinationTexture]
											 atTime:kCMTimeInvalid
											  error:&error]);

	XCTAssertEqualWithAccuracy(self.backend.lastSeconds, 0.0, 1e-9);
}

/*! @abstract A backend that is not ready is bypassed for the base class's passthrough. */
- (void)testAnUnreadyBackendFallsBackToThePassthrough
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.backend.ready = NO;
	NSError *error = nil;

	BOOL rendered = [self.effect renderSceneFromCoder:[self emptyCoder]
										   sourceTile:nil
											toTexture:[self destinationTexture]
											   atTime:kCMTimeZero
												error:&error];

	XCTAssertTrue(rendered, @"the base passthrough succeeds with no source");
	XCTAssertNil(error);
	XCTAssertEqual(self.backend.renderCount, (NSUInteger)0);
}

/*! @abstract A backend that refuses the frame reports the refusal to the caller. */
- (void)testABackendThatRefusesTheFrameReportsFailure
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.backend.renderSucceeds = NO;
	NSError *error = nil;

	XCTAssertFalse([self.effect renderSceneFromCoder:[self emptyCoder]
										  sourceTile:nil
										   toTexture:[self destinationTexture]
											  atTime:kCMTimeZero
											   error:&error]);

	XCTAssertEqual(self.backend.renderCount, (NSUInteger)1);
}

/*! @abstract A source tile becomes a layer plane node in the scene handed to the backend. */
- (void)testASourceTileBecomesALayerPlaneInTheScene
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 16, 16 })
												  pixelFormat:kCVPixelFormatType_64RGBAHalf
													   device:self.device];
	NSError *error = nil;

	XCTAssertTrue([self.effect renderSceneFromCoder:[self emptyCoder]
										 sourceTile:source
										  toTexture:[self destinationTexture]
											 atTime:kCMTimeZero
											  error:&error]);

	__block BOOL foundPlane = NO;
	[self.backend.lastScene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
		if ([node.geometry isKindOfClass:SCNPlane.class]) {
			foundPlane = YES;
			*stop = YES;
		}
	}];
	XCTAssertTrue(foundPlane, @"the source tile is presented as a plane");
}

/*! @abstract Each render builds an independent scene rather than reusing the one before it. */
- (void)testEachRenderBuildsAnIndependentScene
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	id<MTLTexture> texture = [self destinationTexture];

	[self.effect renderSceneFromCoder:[self emptyCoder] sourceTile:nil toTexture:texture atTime:kCMTimeZero error:NULL];
	SCNScene *first = self.backend.lastScene;
	[self.effect renderSceneFromCoder:[self emptyCoder] sourceTile:nil toTexture:texture atTime:kCMTimeZero error:NULL];
	SCNScene *second = self.backend.lastScene;

	XCTAssertEqual(self.backend.renderCount, (NSUInteger)2);
	XCTAssertNotNil(first);
	XCTAssertNotNil(second);
	XCTAssertNotEqual(first, second);
}

@end

#pragma mark - The rendered pixels

/*! Adds a green square to the frame: 16 units wide, 24 units above the center of the view. */
@interface FxGripSceneKitSquareEffect : FxGripSceneKitEffect
@end

@implementation FxGripSceneKitSquareEffect

- (void)updateSceneContents:(SCNScene *)scene cameraNode:(SCNNode *)cameraNode fromCoder:(NSCoder *)coder
					 atTime:(CMTime)renderTime cameraMotion:(FxGripCameraMotion)cameraMotion
{
	SCNPlane *plane = [SCNPlane planeWithWidth:16.0 height:16.0];
	plane.firstMaterial.lightingModelName = SCNLightingModelConstant;
	plane.firstMaterial.diffuse.contents = NSColor.greenColor;
	SCNNode *node = [SCNNode nodeWithGeometry:plane];
	node.position = SCNVector3Make(0.0, 24.0, 0.0);
	[scene.rootNode addChildNode:node];
}

@end

/*! Records what the layer hook receives, and states a start and a signature. */
@interface FxGripSceneKitLayerEffect : FxGripSceneKitEffect
@property (nonatomic, strong, nullable) SCNNode *layerNode;
@property (nonatomic, strong, nullable) SCNScene *scene;
@property (nonatomic, assign) CGSize size;
@property (nonatomic, assign) CGSize signedSize;
@property (nonatomic, assign) CMTime start;
@property (nonatomic, copy, nullable) NSString *signature;
@end

@implementation FxGripSceneKitLayerEffect

- (CMTime)inputStartTime { return self.start; }

- (nullable NSString *)simulationSignatureFromCoder:(NSCoder *)coder layerSize:(CGSize)layerSize
{
	self.signedSize = layerSize;
	return self.signature;
}

- (void)updateLayerContents:(SCNNode *)layerNode inScene:(SCNScene *)scene size:(CGSize)size fromCoder:(NSCoder *)coder atTime:(CMTime)renderTime
{
	self.layerNode = layerNode;
	self.scene = scene;
	self.size = size;
	scene.physicsWorld.gravity = [layerNode convertVector:SCNVector3Make(0.0, -size.height, 0.0) toNode:nil];
}

@end

@interface FxGripSceneKitBakingEffect : FxGripSceneKitEffect
@end

@implementation FxGripSceneKitBakingEffect

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		self.physicsBakeEnabled = YES;
	}
	return self;
}

@end

#pragma mark - A filter's tiles, as Motion hands them over

/*! The matrices of a layer that is turned, tilted and moved, seen by a camera one project pixel from each texel of a 64 by 64 frame. */
static void FxGripTurnedLayerMatrices(Matrix44Data model, Matrix44Data view, Matrix44Data projection)
{
	const double scale = 2.4142, turn = 0.5, tilt = 0.2;
	const Matrix44Data m = { { cos(turn), sin(turn) * sin(tilt), sin(turn) * cos(tilt), 4.0 },
							 { 0.0, cos(tilt), -sin(tilt), -3.0 },
							 { -sin(turn), cos(turn) * sin(tilt), cos(turn) * cos(tilt), -6.0 },
							 { 0.0, 0.0, 0.0, 1.0 } };
	const Matrix44Data v = { { 1, 0, 0, 0 }, { 0, 1, 0, 0 }, { 0, 0, 1, -32.0 * scale }, { 0, 0, 0, 1 } };
	const Matrix44Data p = { { scale, 0, 0, 0 }, { 0, scale, 0, 0 }, { 0, 0, -1.001001, -1.001001 }, { 0, 0, -1, 0 } };
	memcpy(model, m, sizeof(m)); memcpy(view, v, sizeof(v)); memcpy(projection, p, sizeof(p));
}

/*! The pixel transform Motion reports for that layer: layer point to pixel, with the frame at (0, 0) and the third row and column empty. */
static FxMatrix44 *FxGripTurnedLayerPixelTransform(void)
{
	Matrix44Data model, view, projection, clip = { { 0 } }, result = { { 0 } };
	FxGripTurnedLayerMatrices(model, view, projection);
	for (int r = 0; r < 4; r++) for (int c = 0; c < 4; c++) for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
		clip[r][c] += projection[r][i] * view[i][j] * model[j][c];
	}
	for (int c = 0; c < 4; c++) {
		if (c == 2) { continue; }
		result[0][c] = 32.0 * clip[0][c] + 32.0 * clip[3][c];
		result[1][c] = 32.0 * clip[1][c] + 32.0 * clip[3][c];
		result[3][c] = clip[3][c];
	}
	return [[FxMatrix44 alloc] initWithMatrix44Data:result];
}

static NSCoder *FxGripTurnedLayerCoder(void)
{
	Matrix44Data model, view, projection;
	FxGripTurnedLayerMatrices(model, view, projection);
	const double scale = 2.4142;
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	NSString *(^key)(NSString *) = ^(NSString *name) { return [FxGrip3DCoderCurrentTimeKey stringByAppendingString:name]; };
	[archiver encodeMatrix44Data:&model forKey:key(FxGrip3DCoderModelMatrixKey)];
	[archiver encodeMatrix44Data:&view forKey:key(FxGrip3DCoderViewMatrixKey)];
	[archiver encodeMatrix44Data:&projection forKey:key(FxGrip3DCoderProjectionMatrixKey)];
	[archiver encodeDouble:43.456 forKey:key(FxGrip3DCoderFocalLengthKey)];
	[archiver encodeDouble:-1.0 / scale forKey:key(FxGrip3DCoderFrustumLeftKey)];
	[archiver encodeDouble:1.0 / scale forKey:key(FxGrip3DCoderFrustumRightKey)];
	[archiver encodeDouble:-1.0 / scale forKey:key(FxGrip3DCoderFrustumBottomKey)];
	[archiver encodeDouble:1.0 / scale forKey:key(FxGrip3DCoderFrustumTopKey)];
	[archiver encodeDouble:1.0 forKey:key(FxGrip3DCoderFrustumNearKey)];
	[archiver encodeDouble:1000.0 forKey:key(FxGrip3DCoderFrustumFarKey)];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! A tile of half floats whose transform holds the turned layer's placement. */
static FxImageTile *FxGripTurnedLayerTile(FxRect bounds, id<MTLDevice> device)
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_64RGBAHalf device:device];
	tile.pixelTransform = FxGripTurnedLayerPixelTransform();
	return tile;
}

/*! The same tile as a host reports it whose pixel rows run down from the top of the 64-pixel frame, as Final Cut Pro's do, or whose texture stores the top row first. */
static FxImageTile *FxGripTurnedLayerTileCounted(FxRect bounds, BOOL runDown, BOOL topRowFirst, id<MTLDevice> device)
{
	if (runDown) {
		bounds = (FxRect){ bounds.left, 64 - bounds.top, bounds.right, 64 - bounds.bottom };
	}
	FxImageTile *tile = FxGripTurnedLayerTile(bounds, device);
	if (runDown) {
		Matrix44Data matrix;
		memcpy(matrix, [tile.pixelTransform matrix], sizeof(matrix));
		for (int c = 0; c < 4; c++) { matrix[1][c] = 64.0 * matrix[3][c] - matrix[1][c]; }
		tile.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:matrix];
	}
	tile.imageOrigin = topRowFirst ? kFxImageOrigin_TOP_LEFT : kFxImageOrigin_BOTTOM_LEFT;
	return tile;
}

/*! The texture row that holds a row of the frame, counted up from the bottom of the picture. */
static int FxGripRowOfPixel(FxImageTile *tile, int y)
{
	const FxRect bounds = tile.tilePixelBounds;
	const int row = (*[tile.pixelTransform matrix])[1][1] < 0.0 ? y - (64 - bounds.top) : y - bounds.bottom;
	return tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? bounds.top - bounds.bottom - 1 - row : row;
}

/*! Colors each texel by its place in the frame: four quarters that meet at pixel (30, 34). */
static void FxGripPaintPlacedQuarters(FxImageTile *tile, id<MTLDevice> device)
{
	id<MTLTexture> texture = [tile metalTextureForDevice:device];
	const int top = -FxGripRowOfPixel(tile, 0), direction = tile.imageOrigin == kFxImageOrigin_TOP_LEFT ? -1 : 1;
	for (int row = 0; row < (int)texture.height; row++) {
		for (int column = 0; column < (int)texture.width; column++) {
			const int x = column + tile.tilePixelBounds.left, y = (row + top) * direction;
			const __fp16 texel[4] = { x < 30, y < 34, (x < 30) == (y < 34), 1.0 };
			[texture replaceRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0 withBytes:texel bytesPerRow:sizeof(texel)];
		}
	}
}

/*! The value of the texel at a pixel of the frame, not of the tile. */
static simd_float4 FxGripTexelAtPixel(FxImageTile *tile, int x, int y, id<MTLDevice> device)
{
	__fp16 texel[4] = { 0, 0, 0, 0 };
	[[tile metalTextureForDevice:device] getBytes:texel bytesPerRow:sizeof(texel)
									   fromRegion:MTLRegionMake2D(x - tile.tilePixelBounds.left, FxGripRowOfPixel(tile, y), 1, 1)
									  mipmapLevel:0];
	return simd_make_float4(texel[0], texel[1], texel[2], texel[3]);
}

/*!
	Draws through the shipped backend and reads the tile back. The camera looks straight at the
	layer from the distance where one project pixel covers one texel, as Motion's default camera does.
*/
@interface FxGripSceneKitEffectPixelTests : XCTestCase
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxGripSceneKitEffectPixelTests

- (void)setUp
{
	[super setUp];
	self.device = MTLCreateSystemDefaultDevice();
}

- (NSCoder *)straightCameraWithLayerAtX:(double)x y:(double)y
{
	const double scale = 2.4142, near = 1.0, far = 1000.0;
	Matrix44Data model = { { 1, 0, 0, x }, { 0, 1, 0, y }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
	Matrix44Data view = { { 1, 0, 0, 0 }, { 0, 1, 0, 0 }, { 0, 0, 1, -32.0 * scale }, { 0, 0, 0, 1 } };
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	NSString *(^key)(NSString *) = ^(NSString *name) { return [FxGrip3DCoderCurrentTimeKey stringByAppendingString:name]; };
	[archiver encodeMatrix44Data:&model forKey:key(FxGrip3DCoderModelMatrixKey)];
	[archiver encodeMatrix44Data:&view forKey:key(FxGrip3DCoderViewMatrixKey)];
	[archiver encodeDouble:43.456 forKey:key(FxGrip3DCoderFocalLengthKey)];
	[archiver encodeDouble:-near / scale forKey:key(FxGrip3DCoderFrustumLeftKey)];
	[archiver encodeDouble:near / scale forKey:key(FxGrip3DCoderFrustumRightKey)];
	[archiver encodeDouble:-near / scale forKey:key(FxGrip3DCoderFrustumBottomKey)];
	[archiver encodeDouble:near / scale forKey:key(FxGrip3DCoderFrustumTopKey)];
	[archiver encodeDouble:near forKey:key(FxGrip3DCoderFrustumNearKey)];
	[archiver encodeDouble:far forKey:key(FxGrip3DCoderFrustumFarKey)];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

- (FxImageTile *)tile
{
	return [FxImageTile stubTileWithPixelBounds:((FxRect){ -32, -32, 32, 32 })
									pixelFormat:kCVPixelFormatType_64RGBAHalf
										 device:self.device];
}

/*! @abstract Fills the tile with four quarters: red, green, blue and white in texture order. */
- (void)fillQuartersOf:(FxImageTile *)tile
{
	id<MTLTexture> texture = [tile metalTextureForDevice:self.device];
	for (NSUInteger row = 0; row < 64; row++) {
		for (NSUInteger column = 0; column < 64; column++) {
			NSUInteger quarter = (row / 32) * 2 + column / 32;
			const __fp16 texel[4] = { quarter == 0 || quarter == 3, quarter == 1 || quarter == 3, quarter >= 2, 1.0 };
			[texture replaceRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0 withBytes:texel bytesPerRow:sizeof(texel)];
		}
	}
}

- (simd_float4)texelOf:(FxImageTile *)tile column:(NSUInteger)column row:(NSUInteger)row
{
	__fp16 texel[4] = { 0, 0, 0, 0 };
	[[tile metalTextureForDevice:self.device] getBytes:texel bytesPerRow:sizeof(texel)
											fromRegion:MTLRegionMake2D(column, row, 1, 1) mipmapLevel:0];
	return simd_make_float4(texel[0], texel[1], texel[2], texel[3]);
}

- (void)assertTexelOf:(FxImageTile *)tile column:(NSUInteger)column row:(NSUInteger)row is:(simd_float4)expected
{
	simd_float4 texel = [self texelOf:tile column:column row:row];
	XCTAssertLessThan(simd_reduce_max(simd_abs(texel - expected)), 0.01f, @"column %lu row %lu holds %.3f %.3f %.3f %.3f",
					  column, row, texel.x, texel.y, texel.z, texel.w);
}

/*! @abstract A square above the view's center lands in the rows the host stores for the top, which are the last ones. */
- (void)testContentAboveTheCenterLandsInTheHostsTopRows
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitEffect *effect = [FxGripSceneKitSquareEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	for (NSNumber *origin in @[ @(kFxImageOrigin_BOTTOM_LEFT), @(kFxImageOrigin_TOP_LEFT) ]) {
		FxImageTile *destination = [self tile];
		destination.imageOrigin = origin.unsignedIntegerValue;
		NSError *error = nil;

		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[]
										 pluginCoder:[self straightCameraWithLayerAtX:0 y:0]
											  atTime:kCMTimeZero error:&error], @"%@", error);

		BOOL topFirst = origin.unsignedIntegerValue == kFxImageOrigin_TOP_LEFT;
		XCTAssertGreaterThan([self texelOf:destination column:32 row:topFirst ? 8 : 55].y, 0.5f, @"origin %@", origin);
		XCTAssertEqual([self texelOf:destination column:32 row:topFirst ? 55 : 8].y, 0.0f, @"origin %@", origin);
	}
}

/*! @abstract The layer plane covers the clip's own pixels: seen straight on, the clip comes back unchanged. */
- (void)testTheLayerPlaneSeenStraightOnReturnsTheClip
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitEffect *effect = [FxGripSceneKitEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	FxImageTile *source = [self tile];
	FxImageTile *destination = [self tile];
	[self fillQuartersOf:source];
	NSError *error = nil;

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source]
									 pluginCoder:[self straightCameraWithLayerAtX:0 y:0]
										  atTime:kCMTimeZero error:&error], @"%@", error);

	for (NSNumber *row in @[ @2, @29, @34, @61 ]) {
		for (NSNumber *column in @[ @2, @29, @34, @61 ]) {
			NSUInteger c = column.unsignedIntegerValue, r = row.unsignedIntegerValue;
			[self assertTexelOf:destination column:c row:r is:[self texelOf:source column:c row:r]];
		}
	}
}

/*! @abstract A layer moved right and up moves the clip right and up, and the uncovered part stays clear. */
- (void)testAMovedLayerMovesTheClip
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitEffect *effect = [FxGripSceneKitEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	FxImageTile *source = [self tile];
	FxImageTile *destination = [self tile];
	[self fillQuartersOf:source];

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source]
									 pluginCoder:[self straightCameraWithLayerAtX:16 y:16]
										  atTime:kCMTimeZero error:NULL]);

	[self assertTexelOf:destination column:20 row:20 is:[self texelOf:source column:4 row:4]];
	[self assertTexelOf:destination column:60 row:60 is:[self texelOf:source column:44 row:44]];
	[self assertTexelOf:destination column:8 row:40 is:simd_make_float4(0, 0, 0, 0)];
	[self assertTexelOf:destination column:40 row:8 is:simd_make_float4(0, 0, 0, 0)];
}

/*! @abstract A clip Motion has already placed in perspective comes back on its own pixels, in a tile larger than the frame, and nothing is drawn around the frame. */
- (void)testAClipTheHostHasPlacedKeepsItsPixels
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitEffect *effect = [FxGripSceneKitEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	// Motion counts rows up and Final Cut Pro counts them down, and either texture can store the top row first.
	for (int counting = 0; counting < 8; counting++) {
		const BOOL runDown = (counting & 1) != 0;
		FxImageTile *source = FxGripTurnedLayerTileCounted((FxRect){ 3, 5, 58, 60 }, runDown, (counting & 2) != 0, self.device);
		FxImageTile *destination = FxGripTurnedLayerTileCounted((FxRect){ -7, -4, 73, 69 }, runDown, (counting & 4) != 0, self.device);
		FxGripPaintPlacedQuarters(source, self.device);
		FxGripPaintPlacedQuarters(destination, self.device); // what the tile holds must not show
		NSError *error = nil;

		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source]
										 pluginCoder:FxGripTurnedLayerCoder() atTime:kCMTimeZero error:&error], @"%@", error);

		for (NSNumber *y in @[ @6, @33, @34, @58 ]) {
			for (NSNumber *x in @[ @4, @29, @30, @56 ]) {
				const simd_float4 expected = simd_make_float4(x.intValue < 30, y.intValue < 34, (x.intValue < 30) == (y.intValue < 34), 1);
				simd_float4 texel = FxGripTexelAtPixel(destination, x.intValue, y.intValue, self.device);
				XCTAssertLessThan(simd_reduce_max(simd_abs(texel - expected)), 0.06f, @"counting %d pixel %@ %@ holds %.3f %.3f %.3f %.3f",
								  counting, x, y, texel.x, texel.y, texel.z, texel.w);
			}
		}
		const int clear[6][2] = { { -7, -4 }, { -1, 30 }, { 65, 30 }, { 30, -2 }, { 30, 66 }, { 1, 30 } };
		for (int index = 0; index < 6; index++) {
			simd_float4 texel = FxGripTexelAtPixel(destination, clear[index][0], clear[index][1], self.device);
			XCTAssertEqual(simd_reduce_max(texel), 0.0f, @"counting %d pixel %d %d", counting, clear[index][0], clear[index][1]);
		}
	}
}

#pragma mark Contents placed by the picture

/*! @abstract The layer hook gets a node at the picture's center and the picture's size at any render resolution. */
- (void)testTheLayerHookGetsThePicturesCenterAndSize
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitLayerEffect *effect = [FxGripSceneKitLayerEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	for (NSNumber *resolution in @[ @1.0, @0.5 ]) {
		Matrix44Data pixels = { { resolution.doubleValue, 0, 0, 0 }, { 0, resolution.doubleValue, 0, 0 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
		FxMatrix44 *transform = [[FxMatrix44 alloc] initWithMatrix44Data:pixels];
		const int side = (int)(64 * resolution.doubleValue);
		FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, side, side / 2 })
													 pixelFormat:kCVPixelFormatType_128RGBAFloat
														  device:self.device];
		tile.pixelTransform = transform;
		tile.inversePixelTransform = [[FxMatrix44 alloc] initWithInverseOfFxMatrix:transform];
		SCNScene *scene = [effect buildSceneWithCoder:[self straightCameraWithLayerAtX:10.0 y:20.0] sourceTile:tile atTime:kCMTimeZero pointOfView:NULL];
		XCTAssertEqualWithAccuracy(effect.size.width, 64.0, 1.0e-6);
		XCTAssertEqualWithAccuracy(effect.size.height, 32.0, 1.0e-6);
		XCTAssertEqualWithAccuracy(effect.layerNode.simdPosition.x, 10.0f + 32.0f, 1.0e-4f);
		XCTAssertEqualWithAccuracy(effect.layerNode.simdPosition.y, 20.0f + 16.0f, 1.0e-4f);
		XCTAssertEqual(effect.layerNode.parentNode, scene.rootNode);
		XCTAssertEqual(effect.scene, scene);
		XCTAssertEqualWithAccuracy(scene.physicsWorld.gravity.y, -32.0, 1.0e-4);
		XCTAssertTrue(CGSizeEqualToSize(effect.signedSize, effect.size), @"the simulation's name sees the same size");
	}
	effect.layerNode = nil;
	[effect buildSceneWithCoder:[self straightCameraWithLayerAtX:0.0 y:0.0] sourceTile:nil atTime:kCMTimeZero pointOfView:NULL];
	XCTAssertNil(effect.layerNode, @"without a source there is no picture");
	XCTAssertTrue(CGSizeEqualToSize(effect.signedSize, CGSizeZero));
}

/*! @abstract A tile that covers the canvas around a smaller layer gives the layer's own center and size. */
- (void)testTheLayerHookGetsTheLayerInsideALargerTile
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripSceneKitLayerEffect *effect = [FxGripSceneKitLayerEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	// The layer covers the upper right quarter of the canvas, and its origin is its center.
	Matrix44Data pixels = { { 1, 0, 0, 48 }, { 0, 1, 0, 24 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
	FxMatrix44 *transform = [[FxMatrix44 alloc] initWithMatrix44Data:pixels];
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 64, 32 })
												 pixelFormat:kCVPixelFormatType_128RGBAFloat
													  device:self.device];
	tile.imagePixelBounds = (FxRect){ 32, 16, 64, 32 };
	tile.pixelTransform = transform;
	tile.inversePixelTransform = [[FxMatrix44 alloc] initWithInverseOfFxMatrix:transform];
	[effect buildSceneWithCoder:[self straightCameraWithLayerAtX:10.0 y:20.0] sourceTile:tile atTime:kCMTimeZero pointOfView:NULL];
	XCTAssertEqualWithAccuracy(effect.size.width, 32.0, 1.0e-6);
	XCTAssertEqualWithAccuracy(effect.size.height, 16.0, 1.0e-6);
	XCTAssertEqualWithAccuracy(effect.layerNode.simdPosition.x, 10.0f, 1.0e-4f);
	XCTAssertEqualWithAccuracy(effect.layerNode.simdPosition.y, 20.0f, 1.0e-4f);
}

#pragma mark The simulation a frame belongs to

/*! @abstract The frame carries the input's start less the preroll, and the scene takes it with the signature. */
- (void)testTheSceneTakesTheInputsStartAndTheSignature
{
	FxGripSceneKitLayerEffect *effect = [FxGripSceneKitLayerEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.start = CMTimeMake(7200, 1);
	effect.simulationPreroll = 4.0;
	SCNScene *(^build)(void) = ^{
		NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
		XCTAssertTrue([effect pluginCoder:archiver atTime:CMTimeMake(7201, 1) quality:kFxQuality_HIGH error:NULL]);
		[archiver finishEncoding];
		NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
		decoder.requiresSecureCoding = NO;
		return [effect buildSceneWithCoder:decoder sourceTile:nil atTime:CMTimeMake(7201, 1) pointOfView:NULL];
	};
	SCNScene *scene = build();
	XCTAssertNil(scene.fxg_simulationStartTime);
	XCTAssertNil(scene.fxg_simulationSignature);

	effect.simulationStartsAtInput = YES;
	effect.signature = @"gravity 2";
	scene = build();
	XCTAssertEqualObjects(scene.fxg_simulationStartTime, @7196.0);
	XCTAssertEqualObjects(scene.fxg_simulationSignature, @"gravity 2");
}

/*! @abstract The bake flag set in an initializer loads the extension and the physics backend. */
- (void)testTheBakeFlagSetInAnInitializerTakesEffect
{
	FxGripSceneKitBakingEffect *effect = [FxGripSceneKitBakingEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	XCTAssertTrue(effect.hasPhysicsBake);
	XCTAssertEqualObjects(effect.spaceBackend.backendIdentifier, @"scenekit-metal-physics");
}

@end
