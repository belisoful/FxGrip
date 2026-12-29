/*!
	@file       FxGripMLImageEffectTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripMLImageEffectTests
	@abstract   Verifies the FxGripMLImageEffect per-frame inference render and its output cache.
	@discussion Introduced in FxGrip 0.1.0. A stub backend stages readiness and a result, and a test effect subclass bypasses Metal with a sentinel source image and a captured output. The tests confirm the default backend is passthrough, the default-backend seam is overridable, the InferKit hook is a no-op without the framework, and the render routes source and parameters to the backend and the named output back to the destination. A cache test class confirms one inference per frame, a rerun for a new frame, invalidation on a changed parameter signature, and a run every frame when the cache is disabled.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripMLImageEffect.h>
#import <FxGrip/FxGripMLImageGenerator.h>
#import <FxGrip/FxGripMLVideoEffect.h>
#import <FxGrip/FxGripMLVideoGenerator.h>
#import <FxGrip/FxGripInferenceBackend.h>
#import <FxGrip/FxGripInferenceRequest.h>
#import <FxGrip/FxGripInferenceResult.h>
#import <FxGrip/FxGripPassthroughBackend.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripFrameData.h>
#import <FxGrip/FxGripMLCache.h>
#import <FxGrip/FxGripImageBuffer.h>
#import <CoreVideo/CoreVideo.h>
#import "FxPlugStub.h"
#import "FxGripShaderTestSupport.h"

static CMTime FxGripMLTestTime(void)
{
	return (CMTime){ .value = 0, .timescale = 30, .flags = kCMTimeFlags_Valid };
}

#pragma mark - Stub backend

/*! A backend whose readiness and result are staged, recording the request it received. */
@interface FxGripMLStubBackend : NSObject <FxGripInferenceBackend>
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, strong, nullable) FxGripInferenceResult *stagedResult;
@property (nonatomic, strong, nullable) FxGripInferenceRequest *lastRequest;
@property (nonatomic, assign) NSUInteger runCount;
@end

@implementation FxGripMLStubBackend

- (instancetype)init
{
	self = [super init];
	if (self) {
		_ready = YES;
	}
	return self;
}

- (BOOL)isReady { return self.ready; }
- (NSString *)backendIdentifier { return @"stub"; }

- (FxGripInferenceResult *)runInferenceForRequest:(FxGripInferenceRequest *)request error:(NSError **)error
{
	self.lastRequest = request;
	self.runCount += 1;
	return self.stagedResult;
}

@end

#pragma mark - Test effect

/*! Bypasses Metal: the source image is a sentinel string, and the written output is captured. */
@interface FxGripMLTestEffect : FxGripMLImageEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong) id capturedOutput;
@property (nonatomic, strong) NSDictionary<NSString *, id> *stagedParameters;
@end

@implementation FxGripMLTestEffect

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

- (NSDictionary<NSString *, id> *)inferenceParametersAtTime:(CMTime)time
{
	return self.stagedParameters ?: @{};
}

@end

/*! Overrides the default-backend seam to prove the lazy default is customizable. */
@interface FxGripMLDefaultOverrideEffect : FxGripMLTestEffect
@end

@implementation FxGripMLDefaultOverrideEffect
- (id<FxGripInferenceBackend>)defaultInferenceBackend
{
	return FxGripMLStubBackend.new;
}
@end

/*! Writes its output with the default hooks, and counts the reads of its parameters. */
@interface FxGripMLFittingTestEffect : FxGripMLImageEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *stagedParameters;
@property (nonatomic, assign) BOOL stagedFit;
@property (atomic, assign) NSUInteger parameterReads;
@end

@implementation FxGripMLFittingTestEffect

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = [[NSClassFromString(@"NSPriorityNotificationCenter") alloc] init];
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (NSDictionary<NSString *, id> *)inferenceParametersAtTime:(CMTime)time
{
	self.parameterReads += 1;
	return self.stagedParameters ?: @{};
}

- (BOOL)fitsOutput
{
	return self.stagedFit;
}

- (double)inputMarginForParameters:(NSDictionary<NSString *, id> *)parameters
{
	return [parameters[@"radius"] doubleValue];
}

@end

#pragma mark - Tests

@interface FxGripMLImageEffectTests : XCTestCase
@property (nonatomic, strong) FxGripMLTestEffect *effect;
@end

@implementation FxGripMLImageEffectTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripMLTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	// These tests exercise pure orchestration; the cache has its own tests.
	self.effect.cacheEnabled = NO;
}

/*! @abstract A new effect uses the passthrough backend and the default input and output image name of "image". */
- (void)testTheDefaultBackendIsPassthrough
{
	XCTAssertEqualObjects(self.effect.inferenceBackend.backendIdentifier, @"passthrough");
	XCTAssertEqualObjects([self.effect inputImageName], @"image");
	XCTAssertEqualObjects([self.effect outputImageName], @"image");
}

/*! @abstract The default-backend seam returns a passthrough backend. */
- (void)testDefaultInferenceBackendSeamReturnsPassthrough
{
	XCTAssertEqualObjects([self.effect defaultInferenceBackend].backendIdentifier, @"passthrough");
}

/*! @abstract A subclass that overrides the default-backend seam supplies that backend as the lazy default. */
- (void)testOverridingTheDefaultBackendSeamChangesTheLazyDefault
{
	FxGripMLDefaultOverrideEffect *effect = [FxGripMLDefaultOverrideEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	XCTAssertEqualObjects(effect.inferenceBackend.backendIdentifier, @"stub");
}

/*! @abstract Render threads that ask for the default backend at the same time all get the one the effect keeps. */
- (void)testSimultaneousFirstReadsShareOneDefaultBackend
{
	for (NSUInteger round = 0; round < 100; round++) {
		FxGripMLDefaultOverrideEffect *effect = [FxGripMLDefaultOverrideEffect.alloc initWithAPIManager:(id _Nonnull)nil];
		NSMutableArray *backends = NSMutableArray.array;
		dispatch_apply(16, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t reader) {
			id backend = effect.inferenceBackend;
			@synchronized (backends) {
				[backends addObject:backend];
			}
		});
		for (id backend in backends) {
			XCTAssertEqual(backend, effect.inferenceBackend);
		}
	}
}

/*! @abstract Using an InferKit backend fails and leaves the current backend in place while InferKit is not linked. */
- (void)testUseInferKitBackendIsANoOpWithoutInferKit
{
	id<FxGripInferenceBackend> before = self.effect.inferenceBackend;
	XCTAssertFalse([self.effect useInferKitBackend:NSObject.new], @"InferKit is not linked in the test bundle");
	id noBackend = nil;
	XCTAssertFalse([self.effect useInferKitBackend:noBackend]);
	XCTAssertEqual(self.effect.inferenceBackend, before, @"a failed bridge leaves the backend unchanged");
}

/*! @abstract With the passthrough backend, the render writes the source image unchanged to the destination. */
- (void)testTheDefaultBackendEchoesTheSourceToTheDestination
{
	NSError *error = nil;
	BOOL rendered = [self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLTestTime() error:&error];
	XCTAssertTrue(rendered);
	XCTAssertNil(error);
	XCTAssertEqualObjects(self.effect.capturedOutput, @"SOURCE", @"passthrough routes the source straight through");
}

/*! @abstract A not-ready backend renders the source unchanged and is never run. */
- (void)testANotReadyBackendRendersTheSourceUnchanged
{
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	backend.ready = NO;
	self.effect.inferenceBackend = backend;

	NSError *error = nil;
	BOOL rendered = [self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLTestTime() error:&error];
	XCTAssertTrue(rendered);
	XCTAssertEqualObjects(self.effect.capturedOutput, @"SOURCE");
	XCTAssertNil(backend.lastRequest, @"a not-ready backend is not run");
}

/*! @abstract The backend output stored under the output image name is written to the destination. */
- (void)testTheBackendOutputIsRoutedByOutputName
{
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"GENERATED" }];
	self.effect.inferenceBackend = backend;

	NSError *error = nil;
	BOOL rendered = [self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLTestTime() error:&error];
	XCTAssertTrue(rendered);
	XCTAssertEqualObjects(self.effect.capturedOutput, @"GENERATED");
}

/*! @abstract A result that lacks the output image name fails the render with the backend-failure error and writes nothing. */
- (void)testAMissingOutputFailsTheRender
{
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"wrongName": @"GENERATED" }];
	self.effect.inferenceBackend = backend;

	NSError *error = nil;
	BOOL rendered = [self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLTestTime() error:&error];
	XCTAssertFalse(rendered);
	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_InferenceBackendFailure);
	XCTAssertNil(self.effect.capturedOutput);
}

/*! @abstract The source image reaches the backend request as the named input and the inference parameters pass through unchanged. */
- (void)testTheImageInputAndParametersFlowToTheBackend
{
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"GENERATED" }];
	self.effect.inferenceBackend = backend;
	self.effect.stagedParameters = @{ @"seed": @7 };

	NSError *error = nil;
	[self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLTestTime() error:&error];

	XCTAssertEqualObjects([backend.lastRequest inputForKey:@"image"], @"SOURCE");
	XCTAssertEqualObjects([backend.lastRequest parameterForKey:@"seed"], @7);
}

/*! @abstract Setting the backend to nil restores the passthrough backend. */
- (void)testSettingTheBackendToNilRestoresThePassthrough
{
	self.effect.inferenceBackend = FxGripMLStubBackend.new;
	XCTAssertEqualObjects(self.effect.inferenceBackend.backendIdentifier, @"stub");
	self.effect.inferenceBackend = nil;
	XCTAssertEqualObjects(self.effect.inferenceBackend.backendIdentifier, @"passthrough");
}

@end

#pragma mark - Cache tests

/*! Replaces the FrameData/ImageBuffer storage with an in-memory store keyed by frame index. */
@interface FxGripMLCacheTestEffect : FxGripMLImageEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong) id capturedOutput;
@property (nonatomic, strong) NSDictionary<NSString *, id> *stagedParameters;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *store;
@property (nonatomic, copy, nullable) NSString *storedSignature;
@end

@implementation FxGripMLCacheTestEffect

- (id)effectBase
{
	// The stub plays the full effect; rich reads route back to it, as the old cast did.
	return self;
}


- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self) {
		_store = NSMutableDictionary.new;
	}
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

- (id<FxGripAPIAccessing>)apiManager { return nil; }

- (id)imageInputForSourceTile:(FxImageTile *)sourceTile atTime:(CMTime)time error:(NSError **)outError
{
	return @"SOURCE";
}

- (BOOL)writeImageOutput:(id)output toDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.capturedOutput = output;
	return YES;
}

- (NSDictionary<NSString *, id> *)inferenceParametersAtTime:(CMTime)time
{
	return self.stagedParameters ?: @{};
}

// Index straight off the time value keeps the tests explicit.
- (NSInteger)cacheFrameIndexForTime:(CMTime)time { return (NSInteger)time.value; }

- (id)cachedOutputForFrameIndex:(NSInteger)index device:(id<MTLDevice>)device
{
	return self.store[@(index)];
}

- (void)storeOutput:(id)output forFrameIndex:(NSInteger)index
{
	self.store[@(index)] = output;
}

- (void)invalidateCacheIfSignatureChanged:(NSString *)signature
{
	if (self.storedSignature != nil && [self.storedSignature isEqualToString:signature]) {
		return;
	}
	[self.store removeAllObjects];
	self.storedSignature = signature;
}

@end

static CMTime FxGripMLCacheFrame(int64_t value)
{
	return (CMTime){ .value = value, .timescale = 30, .flags = kCMTimeFlags_Valid };
}

@interface FxGripMLCacheTests : XCTestCase
@property (nonatomic, strong) FxGripMLCacheTestEffect *effect;
@property (nonatomic, strong) FxGripMLStubBackend *backend;
@end

@implementation FxGripMLCacheTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripMLCacheTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	self.backend = FxGripMLStubBackend.new;
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"GEN" }];
	self.effect.inferenceBackend = self.backend;
}

- (void)renderFrame:(int64_t)value
{
	[self.effect renderMLFromSourceTile:nil toDestinationTile:nil atTime:FxGripMLCacheFrame(value) error:NULL];
}

/*! @abstract Rendering the same frame twice runs inference once and serves the second render from the cache. */
- (void)testTheSameFrameRunsInferenceOnce
{
	[self renderFrame:5];
	[self renderFrame:5];
	XCTAssertEqual(self.backend.runCount, (NSUInteger)1, @"the second render is a cache hit");
	XCTAssertEqualObjects(self.effect.capturedOutput, @"GEN");
}

/*! @abstract A different frame index misses the cache and runs inference again. */
- (void)testADifferentFrameRunsInferenceAgain
{
	[self renderFrame:5];
	[self renderFrame:6];
	XCTAssertEqual(self.backend.runCount, (NSUInteger)2);
}

/*! @abstract Changing the inference parameters clears the cache, so the same frame runs inference again. */
- (void)testChangingParametersInvalidatesTheCache
{
	[self renderFrame:5];
	XCTAssertEqual(self.backend.runCount, (NSUInteger)1);
	self.effect.stagedParameters = @{ @"seed": @99 };
	[self renderFrame:5];
	XCTAssertEqual(self.backend.runCount, (NSUInteger)2, @"a new signature clears the cache");
}

/*! @abstract With the cache disabled, every render of the same frame runs inference. */
- (void)testDisablingTheCacheRunsEveryFrame
{
	self.effect.cacheEnabled = NO;
	[self renderFrame:5];
	[self renderFrame:5];
	XCTAssertEqual(self.backend.runCount, (NSUInteger)2);
}

@end

#pragma mark - Real cache and Metal seams

/*!
	Runs the shipped cache and Metal seams rather than replacing them. mlCacheData reads through
	the FxGripMLCache extension, which answers nil without a host, so the cache is supplied here.
*/
@interface FxGripMLRealSeamEffect : FxGripMLImageEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong, nullable) FxGripFrameData *suppliedCache;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *stagedParameters;
@end

@implementation FxGripMLRealSeamEffect

- (id)effectBase
{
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

- (id<FxGripAPIAccessing>)apiManager { return nil; }

- (FxGripFrameData *)mlCacheData { return self.suppliedCache; }

- (NSDictionary<NSString *, id> *)inferenceParametersAtTime:(CMTime)time { return self.stagedParameters; }

@end

@interface FxGripMLImageEffectSeamTests : XCTestCase
@property (nonatomic, strong) FxGripMLRealSeamEffect *effect;
@property (nonatomic, strong) id<MTLDevice> device;
@end

@implementation FxGripMLImageEffectSeamTests

- (void)setUp
{
	[super setUp];
	self.effect = [FxGripMLRealSeamEffect.alloc initWithAPIManager:nil];
	self.device = MTLCreateSystemDefaultDevice();
}

- (void)tearDown
{
	self.effect = nil;
	self.device = nil;
	[super tearDown];
}

/*! A tile carrying a real IOSurface-backed texture on the default device. */
- (FxImageTile *)tileWithBounds:(FxRect)bounds
{
	return [FxImageTile stubTileWithPixelBounds:bounds
									pixelFormat:kCVPixelFormatType_64RGBAHalf
										 device:self.device];
}

#pragma mark Frame index

/*! @abstract cacheFrameIndexForTime: normalizes the render time to a 600 timescale. */
- (void)testTheCacheFrameIndexNormalizesToA600Timescale
{
	XCTAssertEqual([self.effect cacheFrameIndexForTime:CMTimeMake(1, 30)], 20);
	XCTAssertEqual([self.effect cacheFrameIndexForTime:CMTimeMake(2, 1)], 1200);
	XCTAssertEqual([self.effect cacheFrameIndexForTime:CMTimeMake(600, 600)], 600);
}

/*! @abstract cacheFrameIndexForTime: maps an invalid time to frame zero. */
- (void)testTheCacheFrameIndexOfAnInvalidTimeIsZero
{
	XCTAssertEqual([self.effect cacheFrameIndexForTime:kCMTimeInvalid], 0);
}

#pragma mark Reading the cache

/*! @abstract cachedOutputForFrameIndex:device: answers nil without a device. */
- (void)testTheCachedOutputIsNilWithoutADevice
{
	XCTAssertNil([self.effect cachedOutputForFrameIndex:0 device:nil]);
}

/*! @abstract cachedOutputForFrameIndex:device: answers nil on a miss and for a record of another class. */
- (void)testTheCachedOutputIsNilOnAMissAndForAForeignRecord
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripFrameData *cache = FxGripFrameData.new;
	self.effect.suppliedCache = cache;

	XCTAssertNil([self.effect cachedOutputForFrameIndex:7 device:self.device]);

	[cache setRecord:(NSObject<NSSecureCoding, NSCopying> *)@"not a buffer" atIndex:7];

	XCTAssertNil([self.effect cachedOutputForFrameIndex:7 device:self.device]);
}

/*! @abstract A stored output comes back from the cache as a texture of the same size. */
- (void)testAStoredOutputComesBackAsATexture
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.effect.suppliedCache = FxGripFrameData.new;
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 16, 8 }];
	id<MTLTexture> source = [tile metalTextureForDevice:self.device];
	XCTAssertNotNil(source);

	[self.effect storeOutput:source forFrameIndex:12];
	id<MTLTexture> restored = [self.effect cachedOutputForFrameIndex:12 device:self.device];

	XCTAssertNotNil(restored);
	XCTAssertEqual(restored.width, source.width);
	XCTAssertEqual(restored.height, source.height);
}

#pragma mark Writing the cache

/*! @abstract storeOutput:forFrameIndex: ignores an output that is not a Metal texture. */
- (void)testStoringANonTextureIsIgnored
{
	self.effect.suppliedCache = FxGripFrameData.new;

	[self.effect storeOutput:@"not a texture" forFrameIndex:3];

	XCTAssertEqual(self.effect.suppliedCache.frameIndexes.count, 0u);
}

/*! @abstract storeOutput:forFrameIndex: does nothing when the effect has no cache. */
- (void)testStoringWithoutACacheDoesNothing
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	self.effect.suppliedCache = nil;

	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:1];

	XCTAssertNil([self.effect cachedOutputForFrameIndex:1 device:self.device]);
}

#pragma mark The source of a cached output

/*! A tile whose pixels all hold one half-float value. */
- (FxImageTile *)tileFilledWith:(uint16_t)value
{
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	uint16_t pixels[8 * 8 * 4];
	for (size_t i = 0; i < sizeof(pixels) / sizeof(pixels[0]); i++) {
		pixels[i] = value;
	}
	[[tile metalTextureForDevice:self.device] replaceRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:0
												 withBytes:pixels bytesPerRow:8 * 4 * sizeof(uint16_t)];
	return tile;
}

/*! Renders a source at a frame through a backend that echoes it, and returns the first component written. */
- (uint16_t)renderTile:(FxImageTile *)source frame:(int64_t)frame backend:(FxGripMLStubBackend *)backend
{
	FxImageTile *destination = [self tileFilledWith:0];
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": [source metalTextureForDevice:self.device] }];
	NSError *error = nil;
	XCTAssertTrue([self.effect renderMLFromSourceTile:source toDestinationTile:destination
											   atTime:CMTimeMake(frame, 30) error:&error], @"%@", error);
	uint16_t pixel[4] = { 0 };
	[[destination metalTextureForDevice:self.device] getBytes:pixel bytesPerRow:sizeof(pixel)
												  fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
	return pixel[0];
}

/*! @abstract Other source pixels at a cached frame run the model again and leave the other frames cached. */
- (void)testOtherSourcePixelsAtAFrameRunTheModelAgain
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.effect.suppliedCache = FxGripFrameData.new;
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	self.effect.inferenceBackend = backend;
	FxImageTile *half = [self tileFilledWith:0x3800];
	FxImageTile *one = [self tileFilledWith:0x3C00];

	XCTAssertEqual([self renderTile:half frame:1 backend:backend], 0x3800);
	XCTAssertEqual([self renderTile:half frame:2 backend:backend], 0x3800);
	XCTAssertEqual([self renderTile:[self tileFilledWith:0x3800] frame:1 backend:backend], 0x3800);
	XCTAssertEqual(backend.runCount, 2u, @"equal pixels in another tile are the same source");

	XCTAssertEqual([self renderTile:one frame:1 backend:backend], 0x3C00);
	XCTAssertEqual(backend.runCount, 3u);
	XCTAssertEqual([self renderTile:one frame:1 backend:backend], 0x3C00);
	XCTAssertEqual([self renderTile:half frame:2 backend:backend], 0x3800);
	XCTAssertEqual(backend.runCount, 3u);
}

/*! @abstract The source check holds for a cache that went through the document. */
- (void)testTheSourceOfAnOutputSurvivesTheDocument
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.effect.suppliedCache = FxGripFrameData.new;
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	self.effect.inferenceBackend = backend;
	FxImageTile *half = [self tileFilledWith:0x3800];
	[self renderTile:half frame:1 backend:backend];

	NSError *error = nil;
	NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:self.effect.suppliedCache requiringSecureCoding:YES error:&error];
	NSMutableSet *classes = [FxGripFrameData.classesForParameter.set mutableCopy];
	[classes addObjectsFromArray:@[ FxGripFrameData.class, FxGripImageBuffer.class ]];
	self.effect.suppliedCache = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:archive error:&error];
	XCTAssertNotNil(self.effect.suppliedCache, @"%@", error);

	[self renderTile:half frame:1 backend:backend];
	XCTAssertEqual(backend.runCount, 1u);
	XCTAssertEqual([self renderTile:[self tileFilledWith:0x3C00] frame:1 backend:backend], 0x3C00);
	XCTAssertEqual(backend.runCount, 2u);
}

/*! @abstract An output stored without its source, as an older FxGrip did, runs the model again. */
- (void)testAnOutputStoredWithoutItsSourceIsAMiss
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.effect.suppliedCache = FxGripFrameData.new;
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	self.effect.inferenceBackend = backend;
	[self.effect invalidateCacheIfSignatureChanged:[self.effect cacheSignatureForParametersAtTime:CMTimeMake(1, 30)]];
	[self.effect storeOutput:[[self tileFilledWith:0x3800] metalTextureForDevice:self.device] forFrameIndex:20];

	XCTAssertEqual([self renderTile:[self tileFilledWith:0x3C00] frame:1 backend:backend], 0x3C00);
	XCTAssertEqual(backend.runCount, 1u);
}

/*! @abstract An output the cache cannot hold does not leave the earlier output in its place. */
- (void)testAnOutputThatIsNotStoredReplacesTheEarlierOne
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripFrameData *cache = FxGripFrameData.new;
	self.effect.suppliedCache = cache;
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	self.effect.inferenceBackend = backend;
	[self renderTile:[self tileFilledWith:0x3800] frame:1 backend:backend];
	XCTAssertEqual(cache.frameIndexes.count, 1u);

	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"not a texture" }];
	[self.effect renderMLFromSourceTile:[self tileFilledWith:0x3C00] toDestinationTile:[self tileFilledWith:0]
								 atTime:CMTimeMake(1, 30) error:NULL];
	XCTAssertEqual(cache.frameIndexes.count, 0u);
}

/*! @abstract The fingerprint follows the pixels and the bounds, is empty without a tile, and nil without a surface. */
- (void)testTheSourceFingerprint
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	NSString *half = [self.effect cacheSourceFingerprintForTile:[self tileFilledWith:0x3800]];

	XCTAssertEqual(half.length, 16u);
	XCTAssertEqualObjects([self.effect cacheSourceFingerprintForTile:[self tileFilledWith:0x3800]], half);
	XCTAssertNotEqualObjects([self.effect cacheSourceFingerprintForTile:[self tileFilledWith:0x3C00]], half);
	FxImageTile *wide = [self tileWithBounds:(FxRect){ 0, 0, 16, 8 }];
	FxImageTile *tall = [self tileWithBounds:(FxRect){ 0, 0, 8, 16 }];
	XCTAssertNotEqualObjects([self.effect cacheSourceFingerprintForTile:wide], [self.effect cacheSourceFingerprintForTile:tall]);
	XCTAssertEqualObjects([self.effect cacheSourceFingerprintForTile:nil], @"");
	FxImageTile *bare = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	XCTAssertNil([self.effect cacheSourceFingerprintForTile:bare]);
}

/*! @abstract Renders of two sources at one frame at the same time each write their own output. */
- (void)testSimultaneousRendersOfOneFrameKeepTheirOwnSource
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.effect.suppliedCache = FxGripFrameData.new;
	NSArray<FxImageTile *> *sources = @[ [self tileFilledWith:0x3800], [self tileFilledWith:0x3C00] ];
	const uint16_t expected[2] = { 0x3800, 0x3C00 };
	NSMutableArray<FxImageTile *> *destinations = NSMutableArray.array;
	const size_t renders = 64;
	for (size_t i = 0; i < renders; i++) {
		[destinations addObject:[self tileFilledWith:0]];
	}

	// The passthrough backend echoes the source.
	dispatch_apply(renders, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
		[self.effect renderMLFromSourceTile:sources[i % 2] toDestinationTile:destinations[i]
									 atTime:CMTimeMake(1, 30) error:NULL];
	});

	for (size_t i = 0; i < renders; i++) {
		uint16_t pixel[4] = { 0 };
		[[destinations[i] metalTextureForDevice:self.device] getBytes:pixel bytesPerRow:sizeof(pixel)
														  fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
		XCTAssertEqual(pixel[0], expected[i % 2]);
	}
}

#pragma mark Invalidation

/*! @abstract A cache carrying no signature yet is treated as stale, so the first call clears it. */
- (void)testACacheWithNoSignatureIsClearedOnTheFirstCall
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripFrameData *cache = FxGripFrameData.new;
	self.effect.suppliedCache = cache;
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:4];
	XCTAssertEqual(cache.frameIndexes.count, 1u);

	[self.effect invalidateCacheIfSignatureChanged:@"signature-a"];

	XCTAssertEqual(cache.frameIndexes.count, 0u);
}

/*! @abstract An unchanged signature leaves every cached frame in place. */
- (void)testAnUnchangedSignatureKeepsTheCachedFrames
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripFrameData *cache = FxGripFrameData.new;
	self.effect.suppliedCache = cache;
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];

	// The signature has to be recorded before a frame is worth keeping.
	[self.effect invalidateCacheIfSignatureChanged:@"signature-a"];
	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:4];

	[self.effect invalidateCacheIfSignatureChanged:@"signature-a"];

	XCTAssertEqual(cache.frameIndexes.count, 1u);
}

/*! @abstract A changed signature clears every cached frame and records the new signature. */
- (void)testAChangedSignatureClearsEveryCachedFrame
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripFrameData *cache = FxGripFrameData.new;
	self.effect.suppliedCache = cache;
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	[self.effect invalidateCacheIfSignatureChanged:@"signature-a"];
	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:4];
	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:9];
	XCTAssertEqual(cache.frameIndexes.count, 2u);

	[self.effect invalidateCacheIfSignatureChanged:@"signature-b"];

	XCTAssertEqual(cache.frameIndexes.count, 0u);

	// The new signature replaced the old one, so a frame stored after it survives.
	[self.effect storeOutput:[tile metalTextureForDevice:self.device] forFrameIndex:11];
	[self.effect invalidateCacheIfSignatureChanged:@"signature-b"];
	XCTAssertEqual(cache.frameIndexes.count, 1u);
}

/*! @abstract invalidateCacheIfSignatureChanged: does nothing when the effect has no cache. */
- (void)testInvalidatingWithoutACacheDoesNothing
{
	self.effect.suppliedCache = nil;

	XCTAssertNoThrow([self.effect invalidateCacheIfSignatureChanged:@"signature-a"]);
}

/*! @abstract The signature joins the backend identifier to the frame's parameters. */
- (void)testTheSignatureJoinsTheBackendIdentifierAndTheParameters
{
	self.effect.stagedParameters = @{ @"strength": @2 };

	NSString *signature = [self.effect cacheSignatureForParametersAtTime:FxGripMLTestTime()];

	XCTAssertTrue([signature hasPrefix:self.effect.inferenceBackend.backendIdentifier]);
	XCTAssertTrue([signature containsString:@"strength"]);
}

/*! @abstract Values that differ in content or type have different signatures, and equal ones have the same. */
- (void)testTheSignatureTellsParameterValuesApart
{
	NSMutableData *one = [NSMutableData dataWithLength:4096];
	NSMutableData *other = [NSMutableData dataWithLength:4096];
	((uint8_t *)other.mutableBytes)[2048] = 1;
	NSArray *values = @[@1, @1.0, @YES, @"1", @0.1, @(nextafter(0.1, 1.0)), one, other, @[@"a", @"b"], @[@"a, b"], @[@[@"a"], @"b"],
						@{@"a": @1}, @{@"a": @2}, [NSDate dateWithTimeIntervalSinceReferenceDate:0.0], [NSDate dateWithTimeIntervalSinceReferenceDate:0.25],
						NSNull.null, [NSValue valueWithPoint:NSMakePoint(1, 2)], [NSValue valueWithPoint:NSMakePoint(1, 3)]];
	NSMutableSet<NSString *> *signatures = [NSMutableSet set];
	for (id value in values) {
		self.effect.stagedParameters = @{ @"value": value };
		NSString *signature = [self.effect cacheSignatureForParametersAtTime:FxGripMLTestTime()];
		XCTAssertFalse([signatures containsObject:signature], @"%@", value);
		[signatures addObject:signature];

		self.effect.stagedParameters = @{ @"value": [value copy] };
		XCTAssertEqualObjects([self.effect cacheSignatureForParametersAtTime:FxGripMLTestTime()], signature);
	}

	self.effect.stagedParameters = @{ @"a": @"1", @"b": @"2" };
	NSString *two = [self.effect cacheSignatureForParametersAtTime:FxGripMLTestTime()];
	self.effect.stagedParameters = @{ @"a": @"1;\n    b = 2" };
	XCTAssertNotEqualObjects([self.effect cacheSignatureForParametersAtTime:FxGripMLTestTime()], two);
}

#pragma mark The image input seam

/*! @abstract imageInputForSourceTile: reports a missing-input error without a tile. */
- (void)testTheImageInputReportsAMissingInputWithoutATile
{
	NSError *error = nil;

	XCTAssertNil([self.effect imageInputForSourceTile:nil atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, kFxGripError_InferenceMissingInput);
}

/*! @abstract imageInputForSourceTile: reports a backend failure when the tile has no texture. */
- (void)testTheImageInputReportsAFailureWhenTheTileHasNoTexture
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = nil;

	XCTAssertNil([self.effect imageInputForSourceTile:tile atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, kFxGripError_InferenceBackendFailure);
}

/*! @abstract imageInputForSourceTile: answers the tile's own Metal texture. */
- (void)testTheImageInputIsTheTilesMetalTexture
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 16, 16 }];
	NSError *error = nil;

	id input = [self.effect imageInputForSourceTile:tile atTime:FxGripMLTestTime() error:&error];

	XCTAssertNil(error);
	XCTAssertEqual(input, [tile metalTextureForDevice:self.device]);
}

#pragma mark The output seam

/*! @abstract writeImageOutput: reports a backend failure for an output that is not a texture. */
- (void)testWritingANonTextureReportsAFailure
{
	NSError *error = nil;

	XCTAssertFalse([self.effect writeImageOutput:@"not a texture" toDestinationTile:nil
										  atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, kFxGripError_InferenceBackendFailure);
}

/*! @abstract writeImageOutput: reports a missing input without a destination tile. */
- (void)testWritingWithoutADestinationReportsAMissingInput
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = nil;

	XCTAssertFalse([self.effect writeImageOutput:[source metalTextureForDevice:self.device]
							   toDestinationTile:nil atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, kFxGripError_InferenceMissingInput);
}

/*! @abstract writeImageOutput: reports a failure when the destination tile has no texture. */
- (void)testWritingToATileWithoutATextureReportsAFailure
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	FxImageTile *destination = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = nil;

	XCTAssertFalse([self.effect writeImageOutput:[source metalTextureForDevice:self.device]
							   toDestinationTile:destination atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNotNil(error);
	XCTAssertEqual(error.code, kFxGripError_InferenceBackendFailure);
}

/*! @abstract Writing a tile's own texture back to it is a no-op that reports success. */
- (void)testWritingATilesOwnTextureBackToItSucceedsWithoutABlit
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *tile = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = nil;

	XCTAssertTrue([self.effect writeImageOutput:[tile metalTextureForDevice:self.device]
							  toDestinationTile:tile atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNil(error);
}

/*! @abstract writeImageOutput: blits the output into the destination tile's texture. */
- (void)testWritingBlitsTheOutputIntoTheDestination
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	id<MTLTexture> sourceTexture = [source metalTextureForDevice:self.device];
	id<MTLTexture> destinationTexture = [destination metalTextureForDevice:self.device];

	// A known half-float red pixel, so the blit is observable rather than assumed.
	const uint16_t red[4] = { 0x3C00, 0x0000, 0x0000, 0x3C00 };
	[sourceTexture replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:red bytesPerRow:8 * 8];
	NSError *error = nil;

	XCTAssertTrue([self.effect writeImageOutput:sourceTexture toDestinationTile:destination
										 atTime:FxGripMLTestTime() error:&error]);

	XCTAssertNil(error);
	uint16_t readBack[4] = { 0, 0, 0, 0 };
	[destinationTexture getBytes:readBack bytesPerRow:8 * 8 fromRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0];
	XCTAssertEqual(readBack[0], red[0]);
	XCTAssertEqual(readBack[3], red[3]);
}

#pragma mark The render entry point

/*! @abstract The host's own render call reaches the model through the plugin state, and the output lands in the destination tile. */
- (void)testTheHostRenderCallRunsTheModel
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripMLStubBackend *backend = FxGripMLStubBackend.new;
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"OUTPUT" }];
	FxGripMLTestEffect *effect = [FxGripMLTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	effect.inferenceBackend = backend;
	effect.cacheEnabled = NO;
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	NSData *state = nil;
	NSError *error = nil;

	XCTAssertTrue([effect pluginState:&state atTime:FxGripMLTestTime() quality:kFxQuality_HIGH error:&error], @"%@", error);
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source] pluginState:state
										  atTime:FxGripMLTestTime() error:&error], @"%@", error);

	XCTAssertEqual(backend.runCount, (NSUInteger)1);
	XCTAssertEqualObjects(effect.capturedOutput, @"OUTPUT");
}

/*! @abstract Every ML effect takes the coder render path, which the base checks before it calls the pass. */
- (void)testEveryMLEffectTakesTheCoderRenderPath
{
	for (Class effectClass in @[ FxGripMLImageEffect.class, FxGripMLImageGenerator.class,
								 FxGripMLVideoEffect.class, FxGripMLVideoGenerator.class ]) {
		XCTAssertTrue([effectClass conformsToProtocol:@protocol(FxGripTileableEffectCoderState)], @"%@", effectClass);
	}
}

/*! @abstract renderDestinationImage:sourceImages:pluginCoder:atTime:error: runs the pass on the first source tile. */
- (void)testTheRenderEntryPointUsesTheFirstSourceTile
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxImageTile *source = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	FxImageTile *destination = [self tileWithBounds:(FxRect){ 0, 0, 8, 8 }];
	NSError *error = nil;
	NSCoder *noCoder = nil;

	BOOL rendered = [self.effect renderDestinationImage:destination
										   sourceImages:@[source]
											pluginCoder:noCoder
												 atTime:FxGripMLTestTime()
												  error:&error];

	// The default backend is the passthrough, so the pass completes and writes the source through.
	XCTAssertTrue(rendered, @"%@", error);
	XCTAssertNil(error);
}

#pragma mark Parameters, margin, and fitted output

- (FxGripMLFittingTestEffect *)fittingEffectWithOutput:(id)output backend:(FxGripMLStubBackend **)backend
{
	FxGripMLFittingTestEffect *effect = [FxGripMLFittingTestEffect.alloc initWithAPIManager:(id _Nonnull)nil];
	FxGripMLStubBackend *stub = FxGripMLStubBackend.new;
	stub.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": output }];
	effect.inferenceBackend = stub;
	effect.cacheEnabled = NO;
	if (backend != NULL) {
		*backend = stub;
	}
	return effect;
}

- (NSData *)stateOfEffect:(FxGripMLImageEffect *)effect
{
	NSData *state = nil;
	NSError *error = nil;
	XCTAssertTrue([effect pluginState:&state atTime:FxGripMLTestTime() quality:kFxQuality_HIGH error:&error], @"%@", error);
	return state;
}

/*! A texture of two texels, red at the left and green at the right. */
- (id<MTLTexture>)redGreenTexture
{
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:2 height:1 mipmapped:NO];
	id<MTLTexture> texture = [self.device newTextureWithDescriptor:descriptor];
	const float texels[8] = { 1.0f, 0.0f, 0.0f, 1.0f, 0.0f, 1.0f, 0.0f, 1.0f };
	[texture replaceRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0 withBytes:texels bytesPerRow:sizeof(texels)];
	return texture;
}

/*! @abstract The plug-in state carries the inference parameters, and the render reads no parameter. */
- (void)testTheRenderTakesItsParametersFromTheState
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripMLStubBackend *backend = nil;
	FxGripMLFittingTestEffect *effect = [self fittingEffectWithOutput:[self redGreenTexture] backend:&backend];
	effect.stagedFit = YES;
	NSDictionary *parameters = @{ @"seed": @7, @"name": @"fog", @"list": @[ @1, @{ @"a": NSNull.null } ], @"file": [NSURL fileURLWithPath:@"/tmp/a"] };
	effect.stagedParameters = parameters;
	NSData *state = [self stateOfEffect:effect];
	XCTAssertEqual(effect.parameterReads, (NSUInteger)1);
	effect.stagedParameters = nil;
	FxRect bounds = { 0, 0, 8, 8 };
	NSError *error = nil;

	FxImageTile *source = FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	Matrix44Data proxy = { { 0.5, 0, 0, 0 }, { 0, 0.25, 0, 0 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
	source.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:proxy];

	XCTAssertTrue([effect renderDestinationImage:FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f))
									sourceImages:@[ source ]
									 pluginState:state atTime:FxGripMLTestTime() error:&error], @"%@", error);

	XCTAssertEqual(effect.parameterReads, (NSUInteger)1);
	XCTAssertEqualObjects(backend.lastRequest.parameters, parameters);
	XCTAssertNotNil(backend.lastRequest.device);
	XCTAssertEqual(backend.lastRequest.pixelScale.x, 0.5f);
	XCTAssertEqual(backend.lastRequest.pixelScale.y, 0.25f);
}

/*! @abstract A parameter the state cannot carry is asked for in the render. */
- (void)testAnObjectAmongTheParametersIsReadInTheRender
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripMLStubBackend *backend = nil;
	FxGripMLFittingTestEffect *effect = [self fittingEffectWithOutput:[self redGreenTexture] backend:&backend];
	effect.stagedFit = YES;
	effect.stagedParameters = @{ @"point": [NSValue valueWithPoint:NSMakePoint(1, 2)] };
	NSData *state = [self stateOfEffect:effect];
	FxRect bounds = { 0, 0, 8, 8 };
	NSError *error = nil;

	XCTAssertTrue([effect renderDestinationImage:FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f))
									sourceImages:@[ FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f)) ]
									 pluginState:state atTime:FxGripMLTestTime() error:&error], @"%@", error);
	XCTAssertEqualObjects(backend.lastRequest.parameters, effect.stagedParameters);
	XCTAssertEqual(effect.parameterReads, (NSUInteger)2);
}

/*! @abstract A small output is stretched over the source tile, and a destination tile shows its part of it. */
- (void)testAFittedOutputFillsItsRegion
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripMLFittingTestEffect *effect = [self fittingEffectWithOutput:[self redGreenTexture] backend:NULL];
	effect.stagedFit = YES;
	FxImageTile *source = FxGripShaderTestFloatTile((FxRect){ 0, 0, 16, 4 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	for (NSNumber *left in @[ @0, @12 ]) {
		FxRect part = { left.intValue, 0, left.intValue + 4, 4 };
		FxImageTile *destination = FxGripShaderTestFloatTile(part, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
		NSError *error = nil;
		XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:[self stateOfEffect:effect]
											  atTime:FxGripMLTestTime() error:&error], @"%@", error);
		simd_float4 expected = left.intValue == 0 ? simd_make_float4(1.0f, 0.0f, 0.0f, 1.0f) : simd_make_float4(0.0f, 1.0f, 0.0f, 1.0f);
		XCTAssertLessThan(simd_length(FxGripShaderTestPixel(destination, 1, 2) - expected), 1e-5f, @"%@", left);
	}
}

/*! @abstract The margin grows the source tile within the source image, and the wider output lands in its place. */
- (void)testTheMarginGrowsTheSourceTile
{
	XCTSkipIf(self.device == nil, @"No Metal device.");
	FxGripMLFittingTestEffect *effect = [self fittingEffectWithOutput:[self redGreenTexture] backend:NULL];
	effect.stagedParameters = @{ @"radius": @3 };
	NSData *state = [self stateOfEffect:effect];
	FxImageTile *whole = FxGripShaderTestFloatTile((FxRect){ 0, 0, 16, 16 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	FxRect rect = kFxRect_Empty;
	NSError *error = nil;

	const FxRect tile = { 2, 4, 8, 12 };
	XCTAssertTrue([effect sourceTileRect:&rect sourceImageIndex:0 sourceImages:@[ whole ] destinationTileRect:tile
						destinationImage:whole pluginState:state atTime:FxGripMLTestTime() error:&error], @"%@", error);
	XCTAssertEqual(rect.left, 0);
	XCTAssertEqual(rect.bottom, 1);
	XCTAssertEqual(rect.right, 11);
	XCTAssertEqual(rect.top, 15);

	// The output covers 0 through 11: red up to a quarter of it, green from three quarters.
	FxImageTile *source = FxGripShaderTestFloatTile((FxRect){ 0, 1, 11, 15 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 2, 4, 8, 12 }, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripMLTestTime() error:&error], @"%@", error);
	XCTAssertLessThan(simd_length(FxGripShaderTestPixel(destination, 0, 3) - simd_make_float4(1.0f, 0.0f, 0.0f, 1.0f)), 1e-5f);
	XCTAssertLessThan(simd_length(FxGripShaderTestPixel(destination, 3, 3) - simd_make_float4(0.5f, 0.5f, 0.0f, 1.0f)), 1e-5f);
}

@end
