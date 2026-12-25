/*!
	@file       FxGripTileableEffectKeyframesTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripTileableEffectKeyframesTests
	@abstract   Verifies the keyframes FxGripTileableEffect (Keyframes) writes and the requests it refuses.
	@discussion Introduced in FxGrip 0.1.0. A recording API stands in for the host's keyframe, undo, and
	            timing APIs and keeps every call in order, so a test reads the whole edit.
*/

#import <XCTest/XCTest.h>
#import "FxPlugStub.h"
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripTileableEffect.h>
#import <FxGrip/FxGripTileableEffect+Keyframes.h>
#import <FxGrip/FxGripAPINotifications.h>
#import "FxGripParameterClassTestSupport.h"

static const FxParameterId kKeyframesTestFloat = 11;
static const FxParameterId kKeyframesTestInteger = 12;
static const FxParameterId kKeyframesTestString = 13;

/*! Records keyframe, undo, and value calls in one list, and reports an effect from 2 s through 12 s. */
@interface FxGripKeyframesTestHost : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@property (nonatomic, strong) NSArray<NSNumber *> *channelCounts;
@property (nonatomic, assign) CMTime duration;
@property (nonatomic, copy, nullable) NSString *refusedCall;
@end

@implementation FxGripKeyframesTestHost

- (instancetype)init
{
	self = [super init];
	if (self) {
		_calls = NSMutableArray.new;
		_channelCounts = @[@1];
		_duration = CMTimeMake(300, 30);
	}
	return self;
}

- (nullable NSError *)record:(NSString *)name detail:(NSString *)detail
{
	[self.calls addObject:detail.length > 0 ? [NSString stringWithFormat:@"%@ %@", name, detail] : name];
	return [name isEqualToString:self.refusedCall] ? [NSError errorWithDomain:@"FxGripKeyframesTest" code:5 userInfo:nil] : nil;
}

- (NSError *)channelCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID
{
	*count = self.channelCounts.count;
	return nil;
}

- (NSError *)keyframeCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channel
{
	*count = self.channelCounts[channel].unsignedIntegerValue;
	return nil;
}

- (NSError *)removeAllKeyframesForParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channel
{
	return [self record:@"remove" detail:[NSString stringWithFormat:@"%lu.%lu", (unsigned long)parameterID, (unsigned long)channel]];
}

- (NSError *)addKeyframe:(const FxKeyframe *)keyframe toParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channel
{
	return [self record:@"add" detail:[NSString stringWithFormat:@"%lu.%lu %.2f style %lu v%lu", (unsigned long)parameterID, (unsigned long)channel,
									   CMTimeGetSeconds(keyframe->time), (unsigned long)keyframe->segmentStyle, (unsigned long)keyframe->version]];
}

- (BOOL)setFloatValue:(double)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self record:@"float" detail:[NSString stringWithFormat:@"%u %.2f %.2f", parameterID, CMTimeGetSeconds(time), value]] == nil;
}

- (BOOL)setIntValue:(int)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self record:@"int" detail:[NSString stringWithFormat:@"%u %.2f %d", parameterID, CMTimeGetSeconds(time), value]] == nil;
}

- (BOOL)startUndoGroup:(NSString *)name
{
	return [self record:@"undo" detail:name] == nil;
}

- (BOOL)endUndoGroup
{
	return [self record:@"end" detail:@""] == nil;
}

- (void)startTimeForEffect:(CMTime *)startTime
{
	*startTime = CMTimeMake(60, 30);
}

- (void)durationTimeForEffect:(CMTime *)durationTime
{
	*durationTime = self.duration;
}

@end

/*! Vends the recording host for each API the category reads. */
@interface FxGripKeyframesTestAPIManager : NSObject
@property (nonatomic, assign) unsigned long long sessionID;
@property (nonatomic, strong, nullable) FxGripKeyframesTestHost *keyframeAPIv3;
@property (nonatomic, strong, nullable) FxGripKeyframesTestHost *paramSetAPIv5;
@property (nonatomic, strong, nullable) FxGripKeyframesTestHost *undoAPIv1;
@property (nonatomic, strong, nullable) FxGripKeyframesTestHost *timingAPIv4;
@end

@implementation FxGripKeyframesTestAPIManager
@end

@interface FxGripKeyframesTestEffect : FxGripTileableEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, strong, nullable) FxGripKeyframesTestAPIManager *stubAPIManager;
@end

@implementation FxGripKeyframesTestEffect

- (id)effectBase
{
	return self;
}

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = (NSNotificationCenter *)FxGripParamClassTestMakePriorityCenter();
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (id<FxGripAPIAccessing>)apiManager
{
	return (id<FxGripAPIAccessing>)_stubAPIManager;
}

@end

@interface FxGripTileableEffectKeyframesTests : XCTestCase
@property (nonatomic, strong) FxGripKeyframesTestEffect *effect;
@property (nonatomic, strong) FxGripKeyframesTestHost *host;
@end

@implementation FxGripTileableEffectKeyframesTests

- (void)setUp
{
	[super setUp];
	self.host = FxGripKeyframesTestHost.new;
	self.effect = [[FxGripKeyframesTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	NSDictionary<NSNumber *, NSString *> *types = @{
		@(kKeyframesTestFloat): kFxParameterType_Percent,
		@(kKeyframesTestInteger): kFxParameterType_Integer,
		@(kKeyframesTestString): kFxParameterType_String,
	};
	for (NSNumber *parameterID in types) {
		[self.effect.notifier postNotificationName:FxGripNotifyAPI_ParameterAddName object:self.effect
										  userInfo:FxGripParamClassTestConfig(parameterID.intValue, types[parameterID], @"Level", nil)];
	}
	FxGripKeyframesTestAPIManager *manager = FxGripKeyframesTestAPIManager.new;
	manager.keyframeAPIv3 = self.host;
	manager.paramSetAPIv5 = self.host;
	manager.undoAPIv1 = self.host;
	manager.timingAPIv4 = self.host;
	self.effect.stubAPIManager = manager;
}

- (void)tearDown
{
	self.effect = nil;
	self.host = nil;
	[super tearDown];
}

- (BOOL)write:(NSArray<NSNumber *> *)values fractions:(nullable NSArray<NSNumber *> *)fractions parameter:(FxParameterId)parameterID error:(NSError **)error
{
	return [self.effect setKeyframeValues:values atFractions:fractions ofParameter:parameterID
							 segmentStyle:kFxKeyframeSegmentStyle_Linear undoName:@"Fade" error:error];
}

/*! @abstract The values spread evenly from the effect's start through its end, inside one undo step. */
- (void)testValuesSpreadOverTheEffect
{
	NSError *error = nil;

	XCTAssertTrue(([self write:@[@1, @0, @1] fractions:nil parameter:kKeyframesTestFloat error:&error]), @"%@", error);

	XCTAssertEqualObjects(self.host.calls, (@[
		@"undo Fade", @"remove 11.0",
		@"add 11.0 2.00 style 1 v3", @"float 11 2.00 1.00",
		@"add 11.0 7.00 style 1 v3", @"float 11 7.00 0.00",
		@"add 11.0 12.00 style 1 v3", @"float 11 12.00 1.00",
		@"end",
	]));
}

/*! @abstract Fractions place each value, an integer parameter takes integers, and a nil name opens no undo step. */
- (void)testFractionsPlaceTheValues
{
	NSError *error = nil;

	BOOL written = [self.effect setKeyframeValues:@[@3, @8] atFractions:@[@0.1, @0.5] ofParameter:kKeyframesTestInteger
									 segmentStyle:kFxKeyframeSegmentStyle_Constant undoName:nil error:&error];
	XCTAssertTrue(written, @"%@", error);

	XCTAssertEqualObjects(self.host.calls, (@[
		@"remove 12.0",
		@"add 12.0 3.00 style 0 v3", @"int 12 3.00 3",
		@"add 12.0 7.00 style 0 v3", @"int 12 7.00 8",
	]));
}

/*! @abstract One value goes at the effect's start. */
- (void)testOneValueGoesAtTheStart
{
	XCTAssertTrue(([self write:@[@0.5] fractions:nil parameter:kKeyframesTestFloat error:NULL]));

	XCTAssertTrue([self.host.calls containsObject:@"add 11.0 2.00 style 1 v3"]);
}

/*! @abstract A request that cannot be placed leaves the parameter alone. */
- (void)testAnInvalidRequestWritesNothing
{
	NSArray<NSArray *> *requests = @[
		@[@[], NSNull.null, @(kKeyframesTestFloat)],
		@[@[@1, @2], @[@0], @(kKeyframesTestFloat)],
		@[@[@1, @2], @[@0.5, @0.5], @(kKeyframesTestFloat)],
		@[@[@1, @2], @[@0.5, @1.5], @(kKeyframesTestFloat)],
		@[@[@1], @[@(-0.5)], @(kKeyframesTestFloat)],
		@[@[@1], @[@(NAN)], @(kKeyframesTestFloat)],
		@[@[@1], NSNull.null, @(kKeyframesTestString)],
		@[@[@1], NSNull.null, @99],
	];
	for (NSArray *request in requests) {
		NSError *error = nil;
		NSArray *fractions = request[1] == NSNull.null ? nil : request[1];
		BOOL written = [self write:request[0] fractions:fractions parameter:[request[2] intValue] error:&error];
		XCTAssertFalse(written, @"%@", request);
		XCTAssertEqual(error.code, (NSInteger)kFxGripError_KeyframesInvalid, @"%@", request);
	}
	self.host.duration = kCMTimeZero;
	NSError *error = nil;
	XCTAssertFalse(([self write:@[@1] fractions:nil parameter:kKeyframesTestFloat error:&error]));
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_KeyframesInvalid);

	XCTAssertEqualObjects(self.host.calls, @[]);
}

/*! @abstract A refused keyframe reports the host's error and closes the undo step. */
- (void)testARefusedKeyframeClosesTheUndoStep
{
	self.host.refusedCall = @"add";
	NSError *error = nil;

	XCTAssertFalse(([self write:@[@1, @0] fractions:nil parameter:kKeyframesTestFloat error:&error]));

	XCTAssertEqual(error.code, (NSInteger)5);
	XCTAssertEqualObjects(self.host.calls, (@[@"undo Fade", @"remove 11.0", @"add 11.0 2.00 style 1 v3", @"end"]));
}

/*! @abstract A refused removal or value stops the edit and closes the undo step. */
- (void)testARefusedRemovalOrValueStopsTheEdit
{
	NSError *error = nil;
	self.host.refusedCall = @"remove";
	XCTAssertFalse(([self write:@[@1, @0] fractions:nil parameter:kKeyframesTestFloat error:&error]));
	XCTAssertEqual(error.code, (NSInteger)5);
	XCTAssertEqualObjects(self.host.calls, (@[@"undo Fade", @"remove 11.0", @"end"]));

	[self.host.calls removeAllObjects];
	self.host.refusedCall = @"float";
	XCTAssertFalse(([self write:@[@1, @0] fractions:nil parameter:kKeyframesTestFloat error:&error]));
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_KeyframesRefused);
	XCTAssertEqualObjects(self.host.calls.lastObject, @"end");
	XCTAssertEqual(self.host.calls.count, (NSUInteger)5);
}

/*! @abstract A host with no keyframe API is refused, and a host with no undo API still writes. */
- (void)testAMissingAPI
{
	NSError *error = nil;
	self.effect.stubAPIManager.undoAPIv1 = nil;
	XCTAssertTrue(([self write:@[@1] fractions:nil parameter:kKeyframesTestFloat error:&error]), @"%@", error);
	XCTAssertFalse([self.host.calls containsObject:@"end"]);

	self.effect.stubAPIManager.keyframeAPIv3 = nil;
	XCTAssertFalse(([self write:@[@1] fractions:nil parameter:kKeyframesTestFloat error:&error]));
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_KeyframesRefused);
	XCTAssertFalse([self.effect removeKeyframesOfParameter:kKeyframesTestFloat error:&error]);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_KeyframesRefused);
}

/*! @abstract Removal clears each channel that has keyframes. */
- (void)testRemovalClearsEachChannelWithKeyframes
{
	self.host.channelCounts = @[@2, @0, @5];

	XCTAssertTrue([self.effect removeKeyframesOfParameter:kKeyframesTestFloat error:NULL]);

	XCTAssertEqualObjects(self.host.calls, (@[@"remove 11.0", @"remove 11.2"]));
}

@end
