/*!
	@file       FxGripMLVideoEffectTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripMLVideoEffectTests
	@abstract   Verifies the FxGripMLVideoEffect whole-clip generation lifecycle.
	@discussion Introduced in FxGrip 0.1.0. A stub backend stages readiness, a result, and an optional gate that blocks a run so a test can cancel it. A test effect subclass bypasses the host with a sentinel source image, a captured output, and an expectation-driven state hook. The tests cover the initial idle state, a generation reaching ready with the clip URL, clip-output shapes that resolve, failure paths, cancellation discarding a late result, a second begin being a no-op, the render gate falling back to the source until the clip is ready, and the clip a stub document keeps across a reopen.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripMLVideoEffect.h>
#import <FxGrip/FxGripMLVideoGenerator.h>
#import <FxGrip/FxGripMLClip.h>
#import <FxGrip/FxGripParameterFlags.h>
#import <FxGrip/FxGripTileableEffect+Notifications.h>
#import <FxGrip/FxGripInferenceBackend.h>
#import <FxGrip/FxGripInferenceRequest.h>
#import <FxGrip/FxGripInferenceResult.h>
#import <FxGrip/FxGripErrors.h>
#import "FxPlugStub.h"
#import "FxGripShaderTestSupport.h"

static CMTime FxGripMLVideoTestTime(void)
{
	return (CMTime){ .value = 0, .timescale = 30, .flags = kCMTimeFlags_Valid };
}

#pragma mark - Stubs

/*! A backend whose readiness and result are staged; optionally blocks until released so a test
	can cancel mid-run. */
@interface FxGripMLVideoStubBackend : NSObject <FxGripInferenceBackend>
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, strong, nullable) FxGripInferenceResult *stagedResult;
@property (nonatomic, strong, nullable) NSError *stagedError;
@property (nonatomic, assign) NSUInteger runCount;
@property (nonatomic, strong, nullable) dispatch_semaphore_t gate;
@end

@implementation FxGripMLVideoStubBackend

- (instancetype)init
{
	self = [super init];
	if (self) {
		_ready = YES;
	}
	return self;
}

- (BOOL)isReady { return self.ready; }
- (NSString *)backendIdentifier { return @"video-stub"; }

- (FxGripInferenceResult *)runInferenceForRequest:(FxGripInferenceRequest *)request error:(NSError **)error
{
	self.runCount += 1;
	if (self.gate != nil) {
		dispatch_semaphore_wait(self.gate, DISPATCH_TIME_FOREVER);
	}
	if (self.stagedError != nil && error != NULL) {
		*error = self.stagedError;
	}
	return self.stagedResult;
}

@end

/*! An InferKit-video-asset-shaped object: only a fileURL. */
@interface FxGripVideoAssetStub : NSObject
@property (nonatomic, strong) NSURL *fileURL;
@end
@implementation FxGripVideoAssetStub
@end

/*! A host document: it keeps custom values as archived data, so every value makes the round trip a
	saved project does. The document is also the parameter and action API of its API manager. */
@interface FxGripMLVideoTestDocument : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSData *> *values;
@property (nonatomic, assign) BOOL refusesWrites;
@property (nonatomic, assign) NSUInteger clipWrites;
@property (nonatomic, assign) NSUInteger clipWritesInAction;
@property (nonatomic, assign) NSInteger openActions;
@property (nonatomic, copy, nullable) void (^duringClipWrite)(void);
@end

@implementation FxGripMLVideoTestDocument

- (instancetype)init
{
	self = [super init];
	if (self) {
		_values = NSMutableDictionary.dictionary;
	}
	return self;
}

- (id)paramSetAPIv5 { return self; }
- (id)paramGetAPIv6 { return self; }
- (id)customParameterActionAPIv4 { return self; }

- (void)startAction:(id)sender { self.openActions += 1; }
- (void)endAction:(id)sender { self.openActions -= 1; }
- (CMTime)currentTime { return FxGripMLVideoTestTime(); }

- (BOOL)setCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> *)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	if (parameterID == kFxParameterId_MLClip) {
		self.clipWrites += 1;
		self.clipWritesInAction += self.openActions > 0 ? 1 : 0;
		void (^duringClipWrite)(void) = self.duringClipWrite;
		self.duringClipWrite = nil;
		if (duringClipWrite != nil) {
			duringClipWrite();
		}
	}
	if (self.refusesWrites) {
		return NO;
	}
	self.values[@(parameterID)] = [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:NULL];
	return YES;
}

- (BOOL)getCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> **)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSData *data = self.values[@(parameterID)];
	NSSet<Class> *classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, nil];
	*value = data != nil ? [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:NULL] : nil;
	return data != nil;
}

- (NSDictionary *)clipValue
{
	NSObject<NSSecureCoding, NSCopying> *value = nil;
	[self getCustomParameterValue:&value fromParameter:kFxParameterId_MLClip atTime:kCMTimeZero];
	return (NSDictionary *)value;
}

@end

#pragma mark - Test effect

/*! Bypasses the host: sentinel source image, captured output, expectation-driven state hook. */
@interface FxGripMLVideoTestEffect : FxGripMLVideoEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong) FxGripMLVideoTestDocument *document;
@property (nonatomic, strong) id capturedOutput;
@property (nonatomic, strong) NSDictionary<NSString *, id> *stagedInputs;
@property (nonatomic, strong) XCTestExpectation *terminalExpectation;
@property (nonatomic, assign) NSUInteger stateChanges;
@property (nonatomic, assign) BOOL clipRenderReturns;
@property (nonatomic, strong) NSURL *lastClipRendered;
@end

@implementation FxGripMLVideoTestEffect

- (id)effectBase
{
	// The stub plays the full effect; rich reads route back to it, as the old cast did.
	return self;
}


- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		Class cls = NSClassFromString(@"NSPriorityNotificationCenter");
		_privateNotifier = [[cls alloc] init];
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (id<FxGripAPIAccessing>)apiManager
{
	return (id<FxGripAPIAccessing>)self.document;
}

- (NSURL *)projectMediaFolder
{
	return nil;
}

- (id)imageInputForSourceTile:(FxImageTile *)sourceTile atTime:(CMTime)time error:(NSError **)outError
{
	return @"SOURCE";
}

- (BOOL)writeImageOutput:(id)output toDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.capturedOutput = output;
	return YES;
}

- (NSDictionary<NSString *, id> *)generationInputsAtTime:(CMTime)time
{
	return self.stagedInputs ?: @{};
}

- (void)generationStateDidChange
{
	self.stateChanges += 1;
	FxGripMLVideoState state = self.generationState;
	if (state == FxGripMLVideoStateReady || state == FxGripMLVideoStateFailed) {
		[self.terminalExpectation fulfill];
	}
}

- (BOOL)renderFrameFromGeneratedClip:(NSURL *)clipURL
				   toDestinationTile:(FxImageTile *)destinationTile
							  atTime:(CMTime)time
							   error:(NSError **)outError
{
	self.lastClipRendered = clipURL;
	return self.clipRenderReturns;
}

@end

/*! Takes the source and the plug-in state with the clip, and answers as staged. */
@interface FxGripMLVideoBlendingTestEffect : FxGripMLVideoTestEffect
@property (nonatomic, strong, nullable) FxImageTile *seenSource;
@property (nonatomic, assign) int64_t seenValue;
@property (nonatomic, strong, nullable) NSError *stagedClipError;
@end

@implementation FxGripMLVideoBlendingTestEffect

- (BOOL)pluginCoder:(NSCoder *)coder atTime:(CMTime)renderTime quality:(FxQuality)quality error:(NSError **)error
{
	[coder encodeInt64:42 forKey:@"mix"];
	return [super pluginCoder:coder atTime:renderTime quality:quality error:error];
}

- (BOOL)renderFrameFromGeneratedClip:(NSURL *)clipURL sourceTile:(FxImageTile *)sourceTile toDestinationTile:(FxImageTile *)destinationTile
						 pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)time error:(NSError **)outError
{
	self.seenSource = sourceTile;
	self.seenValue = [pluginCoder decodeInt64ForKey:@"mix"];
	if (outError != NULL) {
		*outError = self.stagedClipError;
	}
	return self.clipRenderReturns;
}

@end

#pragma mark - Tests

@interface FxGripMLVideoEffectTests : XCTestCase
@property (nonatomic, strong) FxGripMLVideoTestEffect *effect;
@property (nonatomic, strong) FxGripMLVideoStubBackend *backend;
@end

@implementation FxGripMLVideoEffectTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripMLVideoTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	self.effect.generationQueue = dispatch_queue_create("fxgrip.test.videogen", DISPATCH_QUEUE_SERIAL);
	self.backend = [FxGripMLVideoStubBackend new];
	self.effect.inferenceBackend = self.backend;
}

- (void)waitForTerminalState
{
	self.effect.terminalExpectation = [self expectationWithDescription:@"terminal generation state"];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];
}

/*! @abstract A fresh effect is idle with negative progress, no clip URL, no cache, and the default video output name. */
- (void)testTheInitialStateIsIdleWithoutACache
{
	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateIdle);
	XCTAssertEqualWithAccuracy(self.effect.generationProgress, -1.0, 1e-12);
	XCTAssertNil(self.effect.generatedClipURL);
	XCTAssertFalse(self.effect.cacheEnabled, @"the clip file is the cache");
	XCTAssertEqualObjects([self.effect videoOutputName], @"video");
}

/*! @abstract A successful generation reaches the ready state, exposes the clip URL, sets progress to one, and runs the backend once. */
- (void)testAGenerationFinishesReadyWithTheClipURL
{
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/generated.mov"];
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": clip }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"ready"];

	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateReady);
	XCTAssertEqualObjects(self.effect.generatedClipURL, clip);
	XCTAssertEqualWithAccuracy(self.effect.generationProgress, 1.0, 1e-12);
	XCTAssertEqual(self.backend.runCount, 1u);
}

/*! @abstract A file-path string output and an object carrying a fileURL both resolve to the generated clip URL. */
- (void)testAPathStringAndAFileURLShapedOutputBothResolve
{
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": @"/tmp/path.mov" }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"path string"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];
	XCTAssertEqualObjects(self.effect.generatedClipURL, [NSURL fileURLWithPath:@"/tmp/path.mov"]);

	FxGripVideoAssetStub *asset = [FxGripVideoAssetStub new];
	asset.fileURL = [NSURL fileURLWithPath:@"/tmp/asset.mov"];
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": asset }];
	[self.effect resetGeneration];
	self.effect.terminalExpectation = [self expectationWithDescription:@"asset shape"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];
	XCTAssertEqualObjects(self.effect.generatedClipURL, asset.fileURL,
						  @"an object with a fileURL admits an InferKit video asset");
}

/*! @abstract A result that carries no clip output fails with the backend-failure error. */
- (void)testAResultWithoutAClipFails
{
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"text": @"no clip" }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"failed"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateFailed);
	XCTAssertEqual(self.effect.generationError.code, kFxGripError_InferenceBackendFailure);
}

/*! @abstract A not-ready backend fails with the not-ready error and never runs inference. */
- (void)testANotReadyBackendFailsWithoutRunning
{
	self.backend.ready = NO;
	self.effect.terminalExpectation = [self expectationWithDescription:@"not ready"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateFailed);
	XCTAssertEqual(self.effect.generationError.code, kFxGripError_InferenceNotReady);
	XCTAssertEqual(self.backend.runCount, 0u);
}

/*! @abstract Cancelling a running generation returns the effect to idle and discards the result that arrives afterward. */
- (void)testCancellingDiscardsTheLateResult
{
	self.backend.gate = dispatch_semaphore_create(0);
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:
								 @{ @"video": [NSURL fileURLWithPath:@"/tmp/late.mov"] }];

	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateGenerating);

	[self.effect cancelGeneration];
	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateIdle);

	dispatch_semaphore_signal(self.backend.gate);
	// Drain the serial generation queue so the late finish has run before asserting.
	dispatch_sync(self.effect.generationQueue, ^{});

	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateIdle, @"the late result is ignored");
	XCTAssertNil(self.effect.generatedClipURL);
}

/*! @abstract A second begin while a generation is running does not start another run. */
- (void)testASecondBeginWhileGeneratingIsANoOp
{
	self.backend.gate = dispatch_semaphore_create(0);
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:
								 @{ @"video": [NSURL fileURLWithPath:@"/tmp/one.mov"] }];

	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	self.effect.terminalExpectation = [self expectationWithDescription:@"single run"];
	dispatch_semaphore_signal(self.backend.gate);
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	XCTAssertEqual(self.backend.runCount, 1u, @"only one generation ran");
}

/*! @abstract Before a clip is ready, the render writes the source image and never runs the backend. */
- (void)testRenderFallsBackToTheSourceUntilReady
{
	NSError *error = nil;
	XCTAssertTrue([self.effect renderMLFromSourceTile:nil toDestinationTile:nil
											   atTime:FxGripMLVideoTestTime() error:&error]);
	XCTAssertEqualObjects(self.effect.capturedOutput, @"SOURCE");
	XCTAssertEqual(self.backend.runCount, 0u, @"the render path never runs the backend");
}

/*! @abstract Once a clip is ready, the render draws from the clip and does not write the source. */
- (void)testRenderUsesTheClipOnceReady
{
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/generated.mov"];
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": clip }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"ready"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	self.effect.clipRenderReturns = YES;
	NSError *error = nil;
	XCTAssertTrue([self.effect renderMLFromSourceTile:nil toDestinationTile:nil
											   atTime:FxGripMLVideoTestTime() error:&error]);
	XCTAssertEqualObjects(self.effect.lastClipRendered, clip);
	XCTAssertNil(self.effect.capturedOutput, @"the clip frame, not the source, was written");
}

/*! @abstract When the clip frame render returns false, the render falls back to writing the source image. */
- (void)testAFailedClipFrameFallsBackToTheSource
{
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/generated.mov"];
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": clip }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"ready"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	self.effect.clipRenderReturns = NO;   // the default implementation's behavior
	NSError *error = nil;
	XCTAssertTrue([self.effect renderMLFromSourceTile:nil toDestinationTile:nil
											   atTime:FxGripMLVideoTestTime() error:&error]);
	XCTAssertEqualObjects(self.effect.capturedOutput, @"SOURCE");
}

/*! @abstract The clip hook gets the source and the state; its error fails the render, and a refusal without one falls back. */
- (void)testTheClipHookGetsTheSourceAndTheState
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripMLVideoBlendingTestEffect *effect = [FxGripMLVideoBlendingTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.generationQueue = self.effect.generationQueue;
	effect.inferenceBackend = self.backend;
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": [NSURL fileURLWithPath:@"/tmp/generated.mov"] }];
	effect.terminalExpectation = [self expectationWithDescription:@"ready"];
	[effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ effect.terminalExpectation ] timeout:4.0];

	FxImageTile *source = FxGripShaderTestFloatTile((FxRect){ 0, 0, 4, 4 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 4, 4 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSData *state = nil;
	NSError *error = nil;
	XCTAssertTrue([effect pluginState:&state atTime:FxGripMLVideoTestTime() quality:kFxQuality_HIGH error:&error], @"%@", error);

	effect.clipRenderReturns = YES;
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripMLVideoTestTime() error:&error], @"%@", error);
	XCTAssertEqual(effect.seenSource, source);
	XCTAssertEqual(effect.seenValue, 42);
	XCTAssertNil(effect.capturedOutput);

	effect.clipRenderReturns = NO;
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripMLVideoTestTime() error:&error], @"%@", error);
	XCTAssertEqualObjects(effect.capturedOutput, @"SOURCE");

	effect.stagedClipError = [NSError errorWithDomain:@"test" code:5 userInfo:nil];
	XCTAssertFalse([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripMLVideoTestTime() error:&error]);
	XCTAssertEqual(error.code, (NSInteger)5);
}

/*! @abstract Resetting a ready effect returns it to idle and clears the clip URL. */
- (void)testResetReturnsAReadyEffectToIdle
{
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:
								 @{ @"video": [NSURL fileURLWithPath:@"/tmp/x.mov"] }];
	self.effect.terminalExpectation = [self expectationWithDescription:@"ready"];
	[self.effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ self.effect.terminalExpectation ] timeout:4.0];

	[self.effect resetGeneration];
	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateIdle);
	XCTAssertNil(self.effect.generatedClipURL);
}

#pragma mark The saved clip

/*! An effect that opens the document as a reopened project does. */
- (FxGripMLVideoTestEffect *)effectInDocument:(FxGripMLVideoTestDocument *)document
{
	FxGripMLVideoTestEffect *effect = [FxGripMLVideoTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.document = document;
	effect.generationQueue = self.effect.generationQueue;
	effect.inferenceBackend = self.backend;
	[effect.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:effect];
	return effect;
}

- (void)generateClip:(nullable NSURL *)clip onEffect:(FxGripMLVideoTestEffect *)effect
{
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:clip != nil ? @{ @"video": clip } : @{}];
	effect.terminalExpectation = [self expectationWithDescription:@"generation"];
	[effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[self waitForExpectations:@[ effect.terminalExpectation ] timeout:4.0];
	effect.terminalExpectation = nil;
}

/*! @abstract A ready clip comes back after a reopen, without a run and without a state change call. */
- (void)testAReadyClipSurvivesAReopen
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/übung clip #1.mov"];
	[self generateClip:clip onEffect:[self effectInDocument:document]];

	FxGripMLVideoTestEffect *reopened = [self effectInDocument:document];

	XCTAssertEqual(reopened.generationState, FxGripMLVideoStateReady);
	XCTAssertEqualObjects(reopened.generatedClipURL, clip);
	XCTAssertEqualWithAccuracy(reopened.generationProgress, 1.0, 1e-12);
	XCTAssertEqual(reopened.stateChanges, 0u);
	XCTAssertEqual(self.backend.runCount, 1u);

	reopened.clipRenderReturns = YES;
	XCTAssertTrue([reopened renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLVideoTestTime() error:NULL]);
	XCTAssertEqualObjects(reopened.lastClipRendered, clip);
}

/*! @abstract The clip is stored before the ready call, in one write inside an action that closes. */
- (void)testAReadyClipIsWrittenOnceInsideAnAction
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];
	[self generateClip:[NSURL fileURLWithPath:@"/tmp/one.mov"] onEffect:effect];

	XCTAssertEqualObjects(document.clipValue, @{ kFxGripMLClipKey_URL: @"file:///tmp/one.mov" });
	XCTAssertEqual(document.clipWrites, 1u);
	XCTAssertEqual(document.clipWritesInAction, 1u);
	XCTAssertEqual(document.openActions, 0);

	[effect.notifier postNotificationName:FxGripTileableEffectFlushName object:effect];
	XCTAssertEqual(document.clipWrites, 1u, @"a stored clip is not written again");
}

/*! @abstract A new document gets no clip value until there is a clip. */
- (void)testAnEffectWithoutAClipWritesNothing
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];

	[effect.notifier postNotificationName:FxGripTileableEffectFlushName object:effect];
	[effect resetGeneration];

	XCTAssertEqual(document.clipWrites, 0u);
	XCTAssertEqual([self effectInDocument:document].generationState, FxGripMLVideoStateIdle);
}

/*! @abstract A reset and a failed run each remove the clip from the document. */
- (void)testAResetAndAFailedRunRemoveTheSavedClip
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/one.mov"];

	[self generateClip:clip onEffect:effect];
	[effect resetGeneration];
	XCTAssertEqualObjects(document.clipValue, @{});
	XCTAssertEqual([self effectInDocument:document].generationState, FxGripMLVideoStateIdle);

	[self generateClip:clip onEffect:effect];
	[self generateClip:nil onEffect:effect];
	XCTAssertEqual(effect.generationState, FxGripMLVideoStateFailed);
	XCTAssertEqualObjects(document.clipValue, @{});
}

/*! @abstract The document keeps the previous clip while a new generation runs, across a flush. */
- (void)testTheDocumentKeepsThePreviousClipDuringARun
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];
	NSURL *first = [NSURL fileURLWithPath:@"/tmp/first.mov"];
	NSURL *second = [NSURL fileURLWithPath:@"/tmp/second.mov"];
	[self generateClip:first onEffect:effect];

	self.backend.gate = dispatch_semaphore_create(0);
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": second }];
	effect.terminalExpectation = [self expectationWithDescription:@"second"];
	[effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	[effect.notifier postNotificationName:FxGripTileableEffectFlushName object:effect];
	XCTAssertEqualObjects([self effectInDocument:document].generatedClipURL, first);

	dispatch_semaphore_signal(self.backend.gate);
	[self waitForExpectations:@[ effect.terminalExpectation ] timeout:4.0];
	XCTAssertEqualObjects([self effectInDocument:document].generatedClipURL, second);
}

/*! @abstract A write the host refuses is tried again on the next flush. */
- (void)testARefusedWriteIsTriedAgainOnTheNextFlush
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	document.refusesWrites = YES;
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/one.mov"];
	[self generateClip:clip onEffect:effect];
	XCTAssertNil(document.clipValue);

	document.refusesWrites = NO;
	[effect.notifier postNotificationName:FxGripTileableEffectFlushName object:effect];

	XCTAssertEqualObjects([self effectInDocument:document].generatedClipURL, clip);
}

/*! @abstract A clip that changes while the host holds the write is written next. */
- (void)testAClipThatChangesDuringAWriteIsWrittenNext
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	FxGripMLVideoTestEffect *effect = [self effectInDocument:document];
	__weak FxGripMLVideoTestEffect *weakEffect = effect;
	document.duringClipWrite = ^{
		[weakEffect resetGeneration];
	};
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": [NSURL fileURLWithPath:@"/tmp/one.mov"] }];
	[effect beginGenerationAtTime:FxGripMLVideoTestTime()];
	dispatch_sync(effect.generationQueue, ^{});

	XCTAssertEqual(document.clipWrites, 2u);
	XCTAssertEqualObjects(document.clipValue, @{});
}

/*! @abstract An effect whose generation state moved before it joined the document keeps its own state. */
- (void)testAnEffectThatWasResetIgnoresTheSavedClip
{
	FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
	[self generateClip:[NSURL fileURLWithPath:@"/tmp/one.mov"] onEffect:[self effectInDocument:document]];

	self.effect.document = document;
	[self.effect resetGeneration];
	[self.effect.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:self.effect];

	XCTAssertEqual(self.effect.generationState, FxGripMLVideoStateIdle);
	XCTAssertNil(self.effect.generatedClipURL);
}

/*! @abstract A stored value of another shape leaves the effect idle. */
- (void)testAStoredValueWithoutAURLIsIgnored
{
	for (NSObject<NSSecureCoding, NSCopying> *value in @[ @"text", @{}, @{ kFxGripMLClipKey_URL: @"" }, @{ kFxGripMLClipKey_URL: @{} } ]) {
		FxGripMLVideoTestDocument *document = [FxGripMLVideoTestDocument new];
		[document setCustomParameterValue:value toParameter:kFxParameterId_MLClip atTime:kCMTimeZero];
		XCTAssertEqual([self effectInDocument:document].generationState, FxGripMLVideoStateIdle, @"%@", value);
	}
}

/*! @abstract The clip parameter is hidden and stays out of presets, and the generator template has it too. */
- (void)testTheClipParameterIsHiddenAndOutOfPresets
{
	NSMutableArray<NSMutableDictionary *> *parameters = NSMutableArray.new;
	[self.effect.notifier postNotificationName:FxGripTileableEffectAddParametersName
										object:self.effect
									  userInfo:@{ FxGripTileableEffectParametersKey: parameters }];
	NSUInteger index = [parameters indexOfObjectPassingTest:^BOOL(NSDictionary *parameter, NSUInteger position, BOOL *stop) {
		return [parameter[kFxParameterProperty_Id] isEqual:@(kFxParameterId_MLClip)];
	}];

	XCTAssertNotEqual(index, (NSUInteger)NSNotFound);
	if (index == NSNotFound) {
		return;
	}
	XCTAssertEqualObjects(parameters[index][kFxParameterProperty_Type], kFxParameterType_Custom);
	XCTAssertEqualObjects(parameters[index][kFxParameterProperty_Flags],
						  (@[kParameterFlagString_DONT_DISPLAY, kParameterFlagString_HIDDEN,
							 kParameterFlagString_NOT_ANIMATABLE, kParameterFlagString_PRESETNOVALUE,
							 kParameterFlagString_NO_DEBUG, kParameterFlagString_NO_STATE]));
	XCTAssertTrue([FxGripMLVideoGenerator.alloc initWithAPIManager:(id _Nonnull)nil].hasMLClip);
}

@end
