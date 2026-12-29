/*!
	@file       FxGripMLGeneratorTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripMLGeneratorTests
	@abstract   Verifies the FxGripMLImageGenerator and FxGripMLVideoGenerator templates.
	@discussion Introduced in FxGrip 0.1.0. A stub backend stages a result and records the request, and test generator subclasses capture the written output, count placeholder writes, and drive a terminal-state expectation. The tests confirm the image generator feeds its generator inputs to the backend and writes the generated output, renders the placeholder while the backend is not ready, and the video generator renders the placeholder until the clip is generated and then draws from the clip.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripMLImageGenerator.h>
#import <FxGrip/FxGripMLVideoGenerator.h>
#import <FxGrip/FxGripInferenceBackend.h>
#import <FxGrip/FxGripInferenceRequest.h>
#import <FxGrip/FxGripInferenceResult.h>
#import <FxGrip/FxGripFrameData.h>
#import <FxGrip/FxGripMLCache.h>
#import <FxGrip/FxGripTypes.h>
#import "FxPlugStub.h"

static CMTime FxGripMLGenTestTime(void)
{
	return (CMTime){ .value = 0, .timescale = 30, .flags = kCMTimeFlags_Valid };
}

#pragma mark - Stub backend

@interface FxGripMLGenStubBackend : NSObject <FxGripInferenceBackend>
@property (nonatomic, assign) BOOL ready;
@property (nonatomic, strong, nullable) FxGripInferenceResult *stagedResult;
@property (nonatomic, strong, nullable) FxGripInferenceRequest *lastRequest;
@property (nonatomic, assign) NSUInteger runCount;
@end

@implementation FxGripMLGenStubBackend
- (instancetype)init
{
	self = [super init];
	if (self) { _ready = YES; }
	return self;
}
- (BOOL)isReady { return self.ready; }
- (NSString *)backendIdentifier { return @"gen-stub"; }
- (FxGripInferenceResult *)runInferenceForRequest:(FxGripInferenceRequest *)request error:(NSError **)error
{
	self.lastRequest = request;
	self.runCount += 1;
	return self.stagedResult;
}
@end

#pragma mark - Test generators

@interface FxGripMLTestImageGenerator : FxGripMLImageGenerator
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong) id capturedOutput;
@property (nonatomic, assign) NSUInteger placeholderWrites;
@property (nonatomic, strong) NSDictionary<NSString *, id> *stagedInputs;
@end

@implementation FxGripMLTestImageGenerator

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = [[NSClassFromString(@"NSPriorityNotificationCenter") alloc] init];
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (id<FxGripAPIAccessing>)apiManager { return nil; }

- (NSDictionary<NSString *, id> *)generatorInputsAtTime:(CMTime)time
{
	return self.stagedInputs ?: @{};
}

- (BOOL)writeImageOutput:(id)output toDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.capturedOutput = output;
	return YES;
}

- (BOOL)writePlaceholderToDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.placeholderWrites += 1;
	return YES;
}

@end

@interface FxGripMLTestVideoGenerator : FxGripMLVideoGenerator
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, assign) NSUInteger placeholderWrites;
@property (nonatomic, strong) NSURL *lastClipRendered;
@property (nonatomic, assign) BOOL clipRenderReturns;
@property (nonatomic, strong) XCTestExpectation *terminalExpectation;
@end

@implementation FxGripMLTestVideoGenerator

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = [[NSClassFromString(@"NSPriorityNotificationCenter") alloc] init];
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (id<FxGripAPIAccessing>)apiManager { return nil; }

- (BOOL)writePlaceholderToDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.placeholderWrites += 1;
	return YES;
}

- (BOOL)renderFrameFromGeneratedClip:(NSURL *)clipURL toDestinationTile:(FxImageTile *)destinationTile atTime:(CMTime)time error:(NSError **)outError
{
	self.lastClipRendered = clipURL;
	return self.clipRenderReturns;
}

- (void)generationStateDidChange
{
	FxGripMLVideoState state = self.generationState;
	if (state == FxGripMLVideoStateReady || state == FxGripMLVideoStateFailed) {
		[self.terminalExpectation fulfill];
	}
}

@end

#pragma mark - Tests

@interface FxGripMLGeneratorTests : XCTestCase
@end

@implementation FxGripMLGeneratorTests

/*! @abstract The image generator sends its generator inputs to the backend, writes the generated output, and skips the placeholder. */
- (void)testTheImageGeneratorRunsTheBackendOverGeneratorInputs
{
	FxGripMLTestImageGenerator *generator = [FxGripMLTestImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	generator.cacheEnabled = NO;
	FxGripMLGenStubBackend *backend = [FxGripMLGenStubBackend new];
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": @"GENERATED" }];
	generator.inferenceBackend = backend;
	generator.stagedInputs = @{ @"prompt": @"a sunset" };

	NSError *error = nil;
	XCTAssertTrue([generator renderMLFromSourceTile:nil toDestinationTile:nil
											 atTime:FxGripMLGenTestTime() error:&error]);
	XCTAssertEqualObjects(generator.capturedOutput, @"GENERATED");
	XCTAssertEqualObjects([backend.lastRequest inputForKey:@"prompt"], @"a sunset",
						  @"the generator inputs, not a source image, feed the request");
	XCTAssertEqual(generator.placeholderWrites, 0u);
}

/*! @abstract A not-ready backend makes the image generator write the placeholder once and run no inference. */
- (void)testTheImageGeneratorRendersThePlaceholderUntilReady
{
	FxGripMLTestImageGenerator *generator = [FxGripMLTestImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	generator.cacheEnabled = NO;
	FxGripMLGenStubBackend *backend = [FxGripMLGenStubBackend new];
	backend.ready = NO;
	generator.inferenceBackend = backend;

	NSError *error = nil;
	XCTAssertTrue([generator renderMLFromSourceTile:nil toDestinationTile:nil
											 atTime:FxGripMLGenTestTime() error:&error]);
	XCTAssertEqual(generator.placeholderWrites, 1u);
	XCTAssertEqual(backend.runCount, 0u);
	XCTAssertNil(generator.capturedOutput);
}

// The generator tile geometry (destination bounds, empty source tile) is the generator base's
// verbatim behavior; exercising it in the test bundle crashes without the host-loaded FxPlug
// runtime (kFxRect_Empty and the rect notification chain), so it is host-verified.

/*! @abstract The video generator writes the placeholder before generation and draws from the clip once it is ready, without a further placeholder write. */
- (void)testTheVideoGeneratorRendersThePlaceholderThenTheClip
{
	FxGripMLTestVideoGenerator *generator = [FxGripMLTestVideoGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	generator.generationQueue = dispatch_queue_create("fxgrip.test.videogen2", DISPATCH_QUEUE_SERIAL);
	FxGripMLGenStubBackend *backend = [FxGripMLGenStubBackend new];
	generator.inferenceBackend = backend;

	// Before generation: placeholder, and the backend never runs on the render path.
	NSError *error = nil;
	XCTAssertTrue([generator renderMLFromSourceTile:nil toDestinationTile:nil
											 atTime:FxGripMLGenTestTime() error:&error]);
	XCTAssertEqual(generator.placeholderWrites, 1u);
	XCTAssertEqual(backend.runCount, 0u);

	// Generate, then render from the clip.
	NSURL *clip = [NSURL fileURLWithPath:@"/tmp/generated.mov"];
	backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"video": clip }];
	generator.terminalExpectation = [self expectationWithDescription:@"ready"];
	[generator beginGenerationAtTime:FxGripMLGenTestTime()];
	[self waitForExpectations:@[ generator.terminalExpectation ] timeout:4.0];

	generator.clipRenderReturns = YES;
	XCTAssertTrue([generator renderMLFromSourceTile:nil toDestinationTile:nil
											 atTime:FxGripMLGenTestTime() error:&error]);
	XCTAssertEqualObjects(generator.lastClipRendered, clip);
	XCTAssertEqual(generator.placeholderWrites, 1u, @"no placeholder once the clip renders");
}

@end

#pragma mark - The frame cache

/*! Keeps the shipped cache over a frame-data store of its own, and writes outputs nowhere. */
@interface FxGripMLCachedTestImageGenerator : FxGripMLTestImageGenerator
@property (nonatomic, strong) FxGripFrameData *suppliedCache;
@end

@implementation FxGripMLCachedTestImageGenerator

- (id)effectBase { return self; }

- (FxGripFrameData *)mlCacheData { return self.suppliedCache; }

@end

@interface FxGripMLGeneratorCacheTests : XCTestCase
@property (nonatomic, strong) FxGripMLCachedTestImageGenerator *generator;
@property (nonatomic, strong) FxGripMLGenStubBackend *backend;
@property (nonatomic, strong) FxImageTile *destination;
@end

@implementation FxGripMLGeneratorCacheTests

- (void)setUp
{
	[super setUp];
	id<MTLDevice> device = MTLCreateSystemDefaultDevice();
	XCTSkipIf(device == nil, @"No Metal device.");
	self.generator = [FxGripMLCachedTestImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	self.generator.suppliedCache = [FxGripFrameData new];
	self.backend = [FxGripMLGenStubBackend new];
	self.generator.inferenceBackend = self.backend;
	self.destination = [FxImageTile stubTileWithPixelBounds:(FxRect){ 0, 0, 8, 8 } pixelFormat:kCVPixelFormatType_64RGBAHalf device:device];
	self.backend.stagedResult = [FxGripInferenceResult resultWithOutputs:@{ @"image": [self.destination metalTextureForDevice:device] }];
}

- (void)render
{
	NSError *error = nil;
	XCTAssertTrue([self.generator renderMLFromSourceTile:nil toDestinationTile:self.destination atTime:FxGripMLGenTestTime() error:&error], @"%@", error);
}

/*! @abstract Other generator inputs at a cached frame run the model again. */
- (void)testOtherGeneratorInputsRunTheModelAgain
{
	self.generator.stagedInputs = @{ @"prompt": @"a sunset" };
	[self render];
	[self render];
	XCTAssertEqual(self.backend.runCount, 1u, @"the same inputs are served from the cache");

	self.generator.stagedInputs = @{ @"prompt": @"a sunrise" };
	Matrix44Data proxy = { { 0.5, 0, 0, 0 }, { 0, 0.5, 0, 0 }, { 0, 0, 1, 0 }, { 0, 0, 0, 1 } };
	self.destination.pixelTransform = [[FxMatrix44 alloc] initWithMatrix44Data:proxy];
	[self render];
	XCTAssertEqual(self.backend.lastRequest.pixelScale.x, 0.5f);
	XCTAssertEqual(self.backend.runCount, 2u);
	XCTAssertEqualObjects([self.backend.lastRequest inputForKey:@"prompt"], @"a sunrise");
}

/*! @abstract A generator without inputs keeps the signature its saved cache holds. */
- (void)testNoGeneratorInputsKeepTheInheritedSignature
{
	XCTAssertEqualObjects([self.generator cacheSignatureForParametersAtTime:FxGripMLGenTestTime()], @"gen-stub|m0()");
}

@end

#pragma mark - The tile-facing entry points

/*!
	Drives the FxPlug rect callbacks and the default declaration hooks on both generators. A
	generator has no source, so these answer from the destination tile alone. The FxPlugStub test
	framework supplies FxImageTile, which the binary-less FxPlug SDK does not.
*/
@interface FxGripMLGeneratorTileTests : XCTestCase
@end

@implementation FxGripMLGeneratorTileTests

- (NSCoder *)emptyCoder
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver finishEncoding];
	NSKeyedUnarchiver *decoder = [[NSKeyedUnarchiver alloc] initForReadingFromData:archiver.encodedData error:nil];
	decoder.requiresSecureCoding = NO;
	return decoder;
}

/*! @abstract The image generator's destination rect is the destination tile's image bounds. */
- (void)testTheImageGeneratorFillsTheDestinationTilesImageBounds
{
	FxGripMLImageGenerator *generator = [FxGripMLImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	FxRect bounds = { 4, 8, 104, 208 };
	FxRect result = { 0, 0, 0, 0 };
	NSError *error = nil;

	XCTAssertTrue([generator destinationImageRect:&result
									 sourceImages:@[]
								 destinationImage:[FxImageTile stubTileWithPixelBounds:bounds]
									  pluginCoder:[self emptyCoder]
										   atTime:kCMTimeZero
											error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, bounds));
	XCTAssertNil(error);
}

/*! @abstract A generator has no source, so its source tile rect is empty. */
- (void)testTheImageGeneratorAsksForNoSource
{
	FxGripMLImageGenerator *generator = [FxGripMLImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	FxRect result = { 1, 2, 3, 4 };
	NSError *error = nil;

	XCTAssertTrue([generator sourceTileRect:&result
						   sourceImageIndex:0
							   sourceImages:@[]
						destinationTileRect:((FxRect){ 0, 0, 10, 10 })
						   destinationImage:[FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 10, 10 })]
								pluginCoder:[self emptyCoder]
									 atTime:kCMTimeZero
									  error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, kFxRect_Empty));
	XCTAssertNil(error);
}

/*! @abstract The base image generator declares no inputs and writes no placeholder, so a subclass supplies both. */
- (void)testTheBaseImageGeneratorDeclaresNothing
{
	FxGripMLImageGenerator *generator = [FxGripMLImageGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	NSError *error = nil;

	XCTAssertEqualObjects([generator generatorInputsAtTime:kCMTimeZero], @{});
	XCTAssertTrue([generator writePlaceholderToDestinationTile:nil atTime:kCMTimeZero error:&error]);
	XCTAssertNil(error);
}

/*! @abstract The video generator's destination rect is the destination tile's image bounds. */
- (void)testTheVideoGeneratorFillsTheDestinationTilesImageBounds
{
	FxGripMLVideoGenerator *generator = [FxGripMLVideoGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	FxRect bounds = { 0, 0, 320, 180 };
	FxRect result = { 0, 0, 0, 0 };
	NSError *error = nil;

	XCTAssertTrue([generator destinationImageRect:&result
									 sourceImages:@[]
								 destinationImage:[FxImageTile stubTileWithPixelBounds:bounds]
									  pluginCoder:[self emptyCoder]
										   atTime:kCMTimeZero
											error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, bounds));
	XCTAssertNil(error);
}

/*! @abstract The video generator asks for no source and writes no placeholder by default. */
- (void)testTheVideoGeneratorAsksForNoSourceAndDeclaresNoPlaceholder
{
	FxGripMLVideoGenerator *generator = [FxGripMLVideoGenerator.alloc initWithAPIManager:(id _Nonnull)nil];
	FxRect result = { 1, 2, 3, 4 };
	NSError *error = nil;

	XCTAssertTrue([generator sourceTileRect:&result
						   sourceImageIndex:0
							   sourceImages:@[]
						destinationTileRect:((FxRect){ 0, 0, 10, 10 })
						   destinationImage:[FxImageTile stubTileWithPixelBounds:((FxRect){ 0, 0, 10, 10 })]
								pluginCoder:[self emptyCoder]
									 atTime:kCMTimeZero
									  error:&error]);

	XCTAssertTrue(FxRectsAreEqual(result, kFxRect_Empty));
	XCTAssertTrue([generator writePlaceholderToDestinationTile:nil atTime:kCMTimeZero error:&error]);
	XCTAssertNil(error);
}

@end
