/*!
	@file       FxGripTileableEffectRenderPathTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffectRenderPathTests
	@abstract   Verifies FxGripTileableEffect's host render-path entry points and plugin-state envelope.
	@discussion Introduced in FxGrip 0.1.0. Local stubs stand in for FxImageTile and FxMatrix44, implementing only the messages the base sends. The tests cover the plist-seeded parameters configuration, the destination-image-rect and source-tile-rect defaults and their forwarding to the subclass pluginCoder variants, the scheduleInputs dispatch probed with respondsToSelector, and the plugin-state compression envelope round-trip and corruption rejection.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripTileableEffect.h>
#import <FxGrip/FxGripImageCompression.h>
#import <FxGrip/FxGripRect.h>

/*!
	FxGripErrors.h selects the host's FxPlugErrorDomain only inside an FxPlug host, where
	FxBaseEffect exists. The FxPlugStub test framework supplies the symbol without the host,
	so the FxGrip constant applies; the helper reads the same macro the framework uses.
*/
static NSString *FxGripRenderPathExpectedErrorDomain(void)
{
	return FxGripPlugErrorDomain;
}

static CMTime FxGripRenderPathTime(int64_t value, int32_t timescale)
{
	return (CMTime){.value = value, .timescale = timescale, .flags = kCMTimeFlags_Valid, .epoch = 0};
}

/*! Keyed-archive bytes for the host's pluginState argument. */
static NSData *FxGripRenderPathState(void)
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver encodeObject:@"probe" forKey:@"probe"];
	[archiver finishEncoding];
	return archiver.encodedData;
}

static BOOL FxGripRenderPathRectsEqual(FxRect lhs, FxRect rhs)
{
	return lhs.left == rhs.left && lhs.bottom == rhs.bottom
		&& lhs.right == rhs.right && lhs.top == rhs.top;
}

#pragma mark - FxPlug stand-ins

/*! Stands in for FxMatrix44: a uniform scale about the origin. */
@interface FxGripRenderPathTestMatrix : NSObject
@property (nonatomic, assign) double scale;
- (FxPoint2D)transform2DPoint:(FxPoint2D)inPoint;
@end

@implementation FxGripRenderPathTestMatrix

- (FxPoint2D)transform2DPoint:(FxPoint2D)inPoint
{
	return (FxPoint2D){ inPoint.x * self.scale, inPoint.y * self.scale };
}

@end

/*! Stands in for FxImageTile: the parameter it came from, pixel bounds, and scale transforms. */
@interface FxGripRenderPathTestTile : NSObject
@property (nonatomic, assign) UInt32 parameterID;
@property (nonatomic, assign) FxRect bounds;
@property (nonatomic, assign) double pixelScale;
@property (nonatomic, assign) double inversePixelScale;
@end

@implementation FxGripRenderPathTestTile

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_pixelScale = 1.0;
		_inversePixelScale = 1.0;
	}
	return self;
}

- (FxRect)imagePixelBounds
{
	return self.bounds;
}

- (id)pixelTransform
{
	FxGripRenderPathTestMatrix *matrix = FxGripRenderPathTestMatrix.new;
	matrix.scale = self.pixelScale;
	return matrix;
}

- (id)inversePixelTransform
{
	FxGripRenderPathTestMatrix *matrix = FxGripRenderPathTestMatrix.new;
	matrix.scale = self.inversePixelScale;
	return matrix;
}

@end

static FxGripRenderPathTestTile *FxGripRenderPathTile(SInt32 left, SInt32 bottom, SInt32 right, SInt32 top)
{
	FxGripRenderPathTestTile *tile = FxGripRenderPathTestTile.new;
	tile.bounds = (FxRect){ .left = left, .bottom = bottom, .right = right, .top = top };
	return tile;
}

#pragma mark - Effect doubles

/*! Confines notification traffic to a private center; pluginProperties are stubbable. */
@interface FxGripRenderPathTestEffect : FxGripTileableEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong) NSDictionary<NSString *, id> *stubPluginProperties;
@end

@implementation FxGripRenderPathTestEffect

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

- (NSDictionary<NSString *, id> *)pluginProperties
{
	if (_stubPluginProperties) {
		return _stubPluginProperties;
	}
	return [super pluginProperties];
}

@end

/*!
	Conforms to FxGripTileableEffectCoderState and records what the base forwards. It does
	NOT implement the optional scheduleInputs:pluginCoder:atTime:error:, pinning that the
	dispatcher probes with respondsToSelector: rather than calling unconditionally.
*/
@interface FxGripRenderPathCoderEffect : FxGripRenderPathTestEffect <FxGripTileableEffectCoderState>
@property (nonatomic, assign) BOOL destinationCoderCalled;
@property (nonatomic, assign) FxRect coderDestinationRect;
@property (nonatomic, assign) BOOL writesDestinationRect;

@property (nonatomic, assign) BOOL sourceCoderCalled;
@property (nonatomic, assign) NSUInteger sourceCoderIndex;
@property (nonatomic, assign) FxRect sourceCoderSeenRect;
@property (nonatomic, assign) SInt32 sourceTilePadding;
@end

@implementation FxGripRenderPathCoderEffect

- (BOOL)pluginCoder:(NSCoder *)coder
			 atTime:(CMTime)renderTime
			quality:(FxQuality)qualityLevel
			  error:(NSError * _Nullable *)error
{
	return YES;
}

- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(FxImageTile *)destinationImage
				 pluginCoder:(NSCoder *)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)outError
{
	self.destinationCoderCalled = YES;
	if (self.writesDestinationRect) {
		*destinationImageRect = self.coderDestinationRect;
	}
	return YES;
}

- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder *)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)outError
{
	self.sourceCoderCalled = YES;
	self.sourceCoderIndex = sourceImageIndex;
	self.sourceCoderSeenRect = *sourceTileRect;
	if (self.sourceTilePadding != 0) {
		*sourceTileRect = FxGripRectInset(*sourceTileRect, -self.sourceTilePadding, -self.sourceTilePadding);
	}
	return YES;
}

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(NSArray<FxImageTile *> *)sourceImages
				   pluginCoder:(NSCoder *)pluginCoder
						atTime:(CMTime)renderTime
						 error:(NSError * _Nullable *)outError
{
	return YES;
}

@end

/*! Adds the optional scheduling method: returns the staged requests. */
@interface FxGripRenderPathSchedulingEffect : FxGripRenderPathCoderEffect
@property (nonatomic, strong) NSArray *stagedRequests;
@property (nonatomic, assign) BOOL scheduleCalled;
@end

@implementation FxGripRenderPathSchedulingEffect

- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest *> * _Nullable * _Nullable)inputImageRequests
		   pluginCoder:(NSCoder * _Nullable)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable * _Nonnull)error
{
	self.scheduleCalled = YES;
	*inputImageRequests = self.stagedRequests;
	return YES;
}

@end

#pragma mark - Tests

@interface FxGripTileableEffectRenderPathTests : XCTestCase
@end

@implementation FxGripTileableEffectRenderPathTests

- (FxGripRenderPathTestEffect *)makeEffectOfClass:(Class)effectClass
{
	FxGripRenderPathTestEffect *effect = [[effectClass alloc] initWithAPIManager:(id _Nonnull)nil];
	XCTAssertNotNil(effect, @"the effect double must construct");
	return effect;
}

/*! A plugin-qualified properties dictionary (uuid, className, group). */
- (NSMutableDictionary *)pluginPropertiesDictionary
{
	return [NSMutableDictionary dictionaryWithDictionary:@{
		kProPlugPlugIn_UuidProperty: @"AAAABBBB-CCCC-DDDD-EEEE-FFFF00002222",
		kProPlugPlugIn_ClassNameProperty: @"FxGripRenderPathTestEffect",
		kProPlugPlugIn_GroupUUIDProperty: @"22220000-FFFF-EEEE-DDDD-CCCCBBBBAAAA",
	}];
}

#pragma mark Parameters configuration

/*! @abstract The parameters configuration seeds from the declared table in the plugin properties as a mutable array. */
- (void)testTheParametersConfigurationSeedsFromThePluginPropertiesTable
{
	NSArray<NSDictionary *> *declared = @[
		@{kFxParameterProperty_Id: @1, kFxParameterProperty_Type: @"float", kFxParameterProperty_Name: @"Level"},
		@{kFxParameterProperty_Id: @2, kFxParameterProperty_Type: @"toggle", kFxParameterProperty_Name: @"Invert"},
	];
	NSMutableDictionary *properties = [self pluginPropertiesDictionary];
	properties[kProPlugPlugInX_ParametersProperty] = declared;

	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	effect.stubPluginProperties = properties;

	NSMutableArray<NSDictionary *> *configuration = [effect parametersConfiguration];
	XCTAssertEqualObjects(configuration, declared);
	XCTAssertTrue([configuration isKindOfClass:NSMutableArray.class]);
}

/*! @abstract The parameters configuration is an empty array when the plugin properties declare no table. */
- (void)testTheParametersConfigurationIsEmptyWithoutADeclaredTable
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	effect.stubPluginProperties = [self pluginPropertiesDictionary];

	NSMutableArray<NSDictionary *> *configuration = [effect parametersConfiguration];
	XCTAssertNotNil(configuration);
	XCTAssertEqual(configuration.count, (NSUInteger)0);
}

#pragma mark Destination image rect

/*! @abstract The destination image rect defaults to the union of the source images. */
- (void)testTheDestinationImageRectDefaultsToTheUnionOfTheSources
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	NSArray *sources = @[FxGripRenderPathTile(0, 0, 50, 40), FxGripRenderPathTile(10, -10, 80, 30)];
	FxGripRenderPathTestTile *destination = FxGripRenderPathTile(0, 0, 100, 100);

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:sources
						  destinationImage:(FxImageTile *)destination
							   pluginState:FxGripRenderPathState()
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertTrue(ok);
	XCTAssertNil(error);
	FxRect expected = { .left = 0, .bottom = -10, .right = 80, .top = 40 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected),
				  @"expected the union {0,-10,80,40}, got {%d,%d,%d,%d}",
				  rect.left, rect.bottom, rect.right, rect.top);
}

/*! The default destination image rect of a plain effect. */
- (FxRect)defaultDestinationRectForSources:(NSArray *)sources destination:(FxGripRenderPathTestTile *)destination
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	FxRect rect = { 1, 2, 3, 4 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect sourceImages:sources destinationImage:(FxImageTile *)destination
							   pluginState:FxGripRenderPathState() atTime:FxGripRenderPathTime(1, 24) error:&error];
	XCTAssertTrue(ok, @"%@", error);
	return rect;
}

/*! The default source tile rect of a plain effect whose destination has no scale. */
- (FxRect)defaultSourceTileRectForSource:(FxGripRenderPathTestTile *)source
						 destinationTile:(FxRect)destinationTile
					   changesOutputSize:(BOOL)changesOutputSize
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	effect.changesOutputSize = changesOutputSize;
	FxRect rect = { 1, 2, 3, 4 };
	NSError *error = nil;
	NSArray *sources = @[ source ];
	BOOL ok = [effect sourceTileRect:&rect sourceImageIndex:0 sourceImages:sources destinationTileRect:destinationTile
					destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 200, 200)
						 pluginState:FxGripRenderPathState() atTime:FxGripRenderPathTime(1, 24) error:&error];
	XCTAssertTrue(ok, @"%@", error);
	return rect;
}

/*! @abstract A source with no area, such as a frame outside the clip, leaves the destination image rect alone. */
- (void)testTheDestinationImageRectSkipsAnEmptySource
{
	NSArray *sources = @[ FxGripRenderPathTile(0, 0, 0, 0), FxGripRenderPathTile(20, 30, 80, 90), FxGripRenderPathTile(0, 0, 0, 0) ];
	FxRect rect = [self defaultDestinationRectForSources:sources destination:FxGripRenderPathTile(0, 0, 100, 100)];
	FxRect expected = { .left = 20, .bottom = 30, .right = 80, .top = 90 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected), @"got {%d,%d,%d,%d}", rect.left, rect.bottom, rect.right, rect.top);
}

/*! @abstract Sources that all have no area give the empty rectangle. */
- (void)testTheDestinationImageRectIsEmptyWhenEverySourceIs
{
	NSArray *sources = @[ FxGripRenderPathTile(0, 0, 0, 0), FxGripRenderPathTile(0, 0, 0, 0) ];
	FxRect rect = [self defaultDestinationRectForSources:sources destination:FxGripRenderPathTile(0, 0, 100, 100)];
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, kFxRect_Empty));
}

/*! @abstract The destination image rect is in the destination's pixels when a proxy render scales the source by another amount. */
- (void)testTheDestinationImageRectIsInDestinationPixels
{
	FxGripRenderPathTestTile *source = FxGripRenderPathTile(0, 0, 300, 150);
	source.pixelScale = 1.0 / 3.0;
	source.inversePixelScale = 3.0;
	FxGripRenderPathTestTile *destination = FxGripRenderPathTile(0, 0, 10, 10);
	destination.pixelScale = 0.5;
	destination.inversePixelScale = 2.0;

	FxRect rect = [self defaultDestinationRectForSources:@[ source ] destination:destination];
	FxRect expected = { .left = 0, .bottom = 0, .right = 450, .top = 225 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected), @"got {%d,%d,%d,%d}", rect.left, rect.bottom, rect.right, rect.top);
}

/*! @abstract The default source tile stops at the edge of the source image. */
- (void)testTheDefaultSourceTileRectStopsAtTheSource
{
	FxRect tile = { .left = 50, .bottom = -10, .right = 150, .top = 60 };
	FxRect expected = { .left = 50, .bottom = 0, .right = 100, .top = 60 };
	for (NSNumber *changesOutputSize in @[ @YES, @NO ]) {
		FxRect rect = [self defaultSourceTileRectForSource:FxGripRenderPathTile(0, 0, 100, 100) destinationTile:tile
										 changesOutputSize:changesOutputSize.boolValue];
		XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected), @"got {%d,%d,%d,%d}", rect.left, rect.bottom, rect.right, rect.top);
	}
}

/*! @abstract A tile beside the source, or a source with no area, needs no source pixels. */
- (void)testTheDefaultSourceTileRectIsEmptyWithoutAnOverlap
{
	FxRect beside = { .left = 120, .bottom = 0, .right = 150, .top = 60 };
	FxRect rect = [self defaultSourceTileRectForSource:FxGripRenderPathTile(0, 0, 100, 100) destinationTile:beside changesOutputSize:YES];
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, kFxRect_Empty));

	FxRect inside = { .left = 0, .bottom = 0, .right = 50, .top = 50 };
	rect = [self defaultSourceTileRectForSource:FxGripRenderPathTile(0, 0, 0, 0) destinationTile:inside changesOutputSize:YES];
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, kFxRect_Empty));
}

/*! @abstract A coder method that pads receives the whole region and its answer reaches the host as it is. */
- (void)testAPaddedSourceTileRectKeepsItsPadding
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];
	effect.sourceTilePadding = 5;
	FxRect beside = { .left = 102, .bottom = 0, .right = 150, .top = 60 };
	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	XCTAssertTrue([effect sourceTileRect:&rect sourceImageIndex:0 sourceImages:@[ FxGripRenderPathTile(0, 0, 100, 100) ]
					 destinationTileRect:beside destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 200, 200)
							 pluginState:FxGripRenderPathState() atTime:FxGripRenderPathTime(1, 24) error:&error], @"%@", error);
	XCTAssertTrue(FxGripRenderPathRectsEqual(effect.sourceCoderSeenRect, beside));
	FxRect expected = { .left = 97, .bottom = -5, .right = 155, .top = 65 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected), @"got {%d,%d,%d,%d}", rect.left, rect.bottom, rect.right, rect.top);
}

/*! @abstract The destination image rect defaults to the output bounds when there are no sources. */
- (void)testTheDestinationImageRectDefaultsToTheOutputBoundsWithoutSources
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	FxGripRenderPathTestTile *destination = FxGripRenderPathTile(0, 0, 640, 360);

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:@[]
						  destinationImage:(FxImageTile *)destination
							   pluginState:FxGripRenderPathState()
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertTrue(ok);
	FxRect expected = { .left = 0, .bottom = 0, .right = 640, .top = 360 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected));
}

/*! @abstract The destination image rect forwards to the subclass coder variant, whose rect reaches the host. */
- (void)testTheDestinationImageRectForwardsToTheCoderVariant
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];
	effect.writesDestinationRect = YES;
	effect.coderDestinationRect = (FxRect){ .left = 7, .bottom = 8, .right = 9, .top = 10 };

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:@[FxGripRenderPathTile(0, 0, 50, 50)]
						  destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 50, 50)
							   pluginState:FxGripRenderPathState()
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertTrue(ok);
	XCTAssertTrue(effect.destinationCoderCalled);
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, effect.coderDestinationRect),
				  @"the subclass coder method's rect must reach the host");
}

#pragma mark Source tile rect

/*! @abstract A fixed-output-size effect mirrors the destination tile as the source tile rect and still runs its coder method with that starting rect. */
- (void)testTheSourceTileRectMirrorsTheDestinationTileWhenOutputSizeIsFixed
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];
	effect.changesOutputSize = NO;
	FxRect destinationTile = { .left = 10, .bottom = 20, .right = 30, .top = 40 };

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect sourceTileRect:&rect
					sourceImageIndex:0
						sourceImages:@[FxGripRenderPathTile(0, 0, 100, 100)]
				 destinationTileRect:destinationTile
					destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 100, 100)
						 pluginState:FxGripRenderPathState()
							  atTime:FxGripRenderPathTime(1, 24)
							   error:&error];

	XCTAssertTrue(ok);
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, destinationTile));
	XCTAssertTrue(effect.sourceCoderCalled,
				  @"a fixed-size filter's coder method must still run so it can pad its tiles");
	XCTAssertTrue(FxGripRenderPathRectsEqual(effect.sourceCoderSeenRect, destinationTile),
				  @"the coder method receives the mirrored default as its starting rect");
}

/*! @abstract When the output size changes, the source tile rect uses the indexed source's pixel transform. */
- (void)testTheSourceTileRectUsesTheIndexedSourceWhenOutputSizeChanges
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];
	XCTAssertTrue(effect.changesOutputSize, @"changesOutputSize defaults on; the test rides the default");

	FxGripRenderPathTestTile *narrow = FxGripRenderPathTile(0, 0, 100, 100);
	narrow.pixelScale = 2.0;
	FxGripRenderPathTestTile *wide = FxGripRenderPathTile(0, 0, 400, 400);
	wide.pixelScale = 4.0;

	FxRect destinationTile = { .left = 10, .bottom = 20, .right = 30, .top = 40 };
	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect sourceTileRect:&rect
					sourceImageIndex:1
						sourceImages:@[narrow, wide]
				 destinationTileRect:destinationTile
					destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 100, 100)
						 pluginState:FxGripRenderPathState()
							  atTime:FxGripRenderPathTime(1, 24)
							   error:&error];

	XCTAssertTrue(ok);
	FxRect expected = { .left = 40, .bottom = 80, .right = 120, .top = 160 };
	XCTAssertTrue(FxGripRenderPathRectsEqual(rect, expected),
				  @"the indexed source's transform must be used, got {%d,%d,%d,%d}",
				  rect.left, rect.bottom, rect.right, rect.top);
}

/*! @abstract The source tile rect refuses an out-of-range source index and returns the FxPlug error domain. */
- (void)testTheSourceTileRectRefusesAnOutOfRangeSourceIndex
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect sourceTileRect:&rect
					sourceImageIndex:2
						sourceImages:@[FxGripRenderPathTile(0, 0, 100, 100)]
				 destinationTileRect:(FxRect){ 0, 0, 10, 10 }
					destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 100, 100)
						 pluginState:FxGripRenderPathState()
							  atTime:FxGripRenderPathTime(1, 24)
							   error:&error];

	XCTAssertFalse(ok);
	XCTAssertNotNil(error);
	XCTAssertEqualObjects(error.domain, FxGripRenderPathExpectedErrorDomain());
}

#pragma mark Schedule inputs

/*! @abstract Schedule inputs dispatches to the subclass plugin-coder method and returns its staged requests. */
- (void)testScheduleInputsDispatchesThePluginCoderSelector
{
	FxGripRenderPathSchedulingEffect *effect =
		(FxGripRenderPathSchedulingEffect *)[self makeEffectOfClass:FxGripRenderPathSchedulingEffect.class];
	effect.stagedRequests = @[@"request-a", @"request-b"];

	NSArray *requests = nil;
	NSError *error = nil;
	BOOL ok = [effect scheduleInputs:&requests
					 withPluginState:FxGripRenderPathState()
							  atTime:FxGripRenderPathTime(1, 24)
							   error:&error];

	XCTAssertTrue(ok);
	XCTAssertTrue(effect.scheduleCalled);
	XCTAssertEqualObjects(requests, effect.stagedRequests);
}

/*! @abstract Schedule inputs leaves the requests out-parameter untouched when the subclass implements no scheduling method. */
- (void)testScheduleInputsLeavesTheRequestsUntouchedWithoutAnImplementation
{
	// A coder-state conformer without the optional method: the dispatcher must probe
	// with respondsToSelector: instead of calling unconditionally.
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];

	NSArray *requests = nil;
	NSError *error = nil;
	BOOL ok = [effect scheduleInputs:&requests
					 withPluginState:FxGripRenderPathState()
							  atTime:FxGripRenderPathTime(1, 24)
							   error:&error];

	XCTAssertTrue(ok);
	XCTAssertNil(requests, @"an untouched out-parameter keeps the host's default input delivery");
}

#pragma mark Plugin-state compression

/*! A large, compressible pluginState blob that still carries the "probe" key the render
	sites read back, so the envelope demonstrably shrinks it and still round-trips. */
static NSData *FxGripRenderPathLargeState(void)
{
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
	[archiver encodeObject:@"probe" forKey:@"probe"];
	[archiver encodeObject:[@"" stringByPaddingToLength:16384 withString:@"A" startingAtIndex:0]
					forKey:@"filler"];
	[archiver finishEncoding];
	return archiver.encodedData;
}

/*! @abstract Plugin-state compression defaults to none with the default envelope threshold. */
- (void)testPluginStateCompressionDefaultsToNone
{
	FxGripRenderPathTestEffect *effect = [self makeEffectOfClass:FxGripRenderPathTestEffect.class];

	XCTAssertEqual(effect.pluginStateCompression, FxGripCompressionNone);
	XCTAssertEqual(effect.pluginStateCompressionThreshold, FxGripCompressionEnvelopeThresholdDefault);
}

/*! @abstract The render path decompresses an enveloped plugin state and reaches the coder method. */
- (void)testTheRenderPathDecodesACompressedPluginState
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];

	NSData *raw = FxGripRenderPathLargeState();
	NSData *compressed = FxGripEnvelopeCompressedData(raw, FxGripCompressionLZFSE, 0);
	XCTAssertLessThan(compressed.length, raw.length, @"the fixture must actually compress");

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:@[FxGripRenderPathTile(0, 0, 50, 50)]
						  destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 50, 50)
							   pluginState:compressed
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertTrue(ok, @"the render side must decompress the enveloped blob: %@", error);
	XCTAssertTrue(effect.destinationCoderCalled);
}

/*! @abstract The render path rejects a corrupted compressed plugin state with an error. */
- (void)testTheRenderPathRejectsACorruptCompressedPluginState
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];

	NSMutableData *compressed =
		[FxGripEnvelopeCompressedData(FxGripRenderPathLargeState(), FxGripCompressionLZFSE, 0) mutableCopy];
	((uint8_t *)compressed.mutableBytes)[compressed.length - 1] ^= 0xFF;

	FxRect rect = { 0, 0, 0, 0 };
	NSError *error = nil;
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:@[FxGripRenderPathTile(0, 0, 50, 50)]
						  destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 50, 50)
							   pluginState:compressed
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertFalse(ok);
	XCTAssertNotNil(error);
}

/*! A blob produced with compression enabled decodes on the render side unchanged, whether
	the size gate compressed it or passed it through. */
/*! @abstract A plugin state encoded with compression enabled round-trips and decodes on the render side. */
- (void)testPluginStateRoundTripsWithCompressionEnabled
{
	FxGripRenderPathCoderEffect *effect =
		(FxGripRenderPathCoderEffect *)[self makeEffectOfClass:FxGripRenderPathCoderEffect.class];
	effect.pluginStateCompression = FxGripCompressionLZFSE;
	effect.pluginStateCompressionThreshold = 0;

	NSData *state = nil;
	NSError *error = nil;
	BOOL encoded = [effect pluginState:&state
							   atTime:FxGripRenderPathTime(1, 24)
							  quality:kFxQuality_HIGH
								error:&error];
	XCTAssertTrue(encoded, @"%@", error);
	XCTAssertNotNil(state);

	FxRect rect = { 0, 0, 0, 0 };
	BOOL ok = [effect destinationImageRect:&rect
							  sourceImages:@[FxGripRenderPathTile(0, 0, 50, 50)]
						  destinationImage:(FxImageTile *)FxGripRenderPathTile(0, 0, 50, 50)
							   pluginState:state
									atTime:FxGripRenderPathTime(1, 24)
									 error:&error];

	XCTAssertTrue(ok, @"%@", error);
	XCTAssertTrue(effect.destinationCoderCalled);
}

@end
