/*!
	@file       FxGripFCPXMLAPI_v1Tests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLAPI_v1Tests
	@abstract   Tests the FCPXML capture and apply API against stub host APIs.
	@discussion Introduced in FxGrip 0.1.0. A stub effect carries parameter objects with names and types;
	            stub retrieval, setting, info, keyframe, and undo APIs stand in for the host; and a spy
	            presets API records each apply. The tests cover the effect identity, capture with and
	            without keyframes and hidden parameters, the document wrapper, apply matching by key
	            and by name, keyframe application, compatibility, the undo group, and the preset
	            conversions. The template form tests apply `Fixtures/TemplateExport.fcpxml`, cut from
	            the document Final Cut Pro 13.0.1 exported for an FxGrip effect under a Motion
	            template, and capture in that form, with its color and custom value encodings.
*/

#import <XCTest/XCTest.h>
#import <CoreMedia/CoreMedia.h>
#import <AVFoundation/AVTime.h>
#import <FxPlug/FxTypes.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripParameterFlags.h>
#import <FxGrip/FxGripPreset.h>
#import <FxGrip/FxGripPresetsAPI_v1.h>
#import <FxGrip/FxGripFCPXMLAPI_v1.h>
#import <FxGrip/FxGripFCPXMLValue.h>
#import <FxGrip/FxGripPreset+FCPXML.h>
#import <FxGrip/FxGripFCPXMLStoryElement.h>
#import <FxGrip/FxGripFCPXMLLibrary.h>
#import <FxGrip/FxGripDictionary.h>

static NSString *const kFCPXMLTestPluginUUID = @"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE";
static NSString *const kFCPXMLTestSupportedUUID = @"99999999-9999-9999-9999-999999999999";
static NSString *const kFCPXMLTestTemplateUID = @"~/Effects.localized/WorkflowProbe/WorkflowProbe Tint/WorkflowProbe Tint.moef";
static NSString *const kFCPXMLTestTemplateKeyPrefix = @"9999/10003/10007/3/1504710273";

#pragma mark - Doubles

@interface FxGripFCPXMLTestParameter : NSObject
@property (nonatomic, copy) NSString *parameterName;
@property (nonatomic, assign) FxParameterType parameterType;
@end
@implementation FxGripFCPXMLTestParameter
@end

/*! A custom parameter whose value is an `FxGripDictionary`, as the recorded plug-in's status control. */
@interface FxGripFCPXMLTestStatusParameter : FxGripFCPXMLTestParameter
@end
@implementation FxGripFCPXMLTestStatusParameter
+ (NSSet<Class> *)customValueClasses { return [NSSet setWithObject:FxGripDictionary.class]; }
@end

@interface FxGripFCPXMLTestInfoAPI : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *typesByParameter;
@end
@implementation FxGripFCPXMLTestInfoAPI
- (instancetype)init { self = [super init]; if (self) { _typesByParameter = NSMutableDictionary.new; } return self; }
- (FxParameterType)parameterType:(FxParameterId)parameterID
{
	NSNumber *type = self.typesByParameter[@(parameterID)];
	return type ? (FxParameterType)type.integerValue : FxParameterType_None;
}
@end

/*! Answers typed reads from staged values; keyframed values are staged per time. */
@interface FxGripFCPXMLTestRetrievalAPI : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, id> *valuesByParameter;
@property (nonatomic, strong) NSMutableDictionary<NSString *, id> *valuesByParameterAndTime;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *flagsByParameter;
@end
@implementation FxGripFCPXMLTestRetrievalAPI
- (instancetype)init
{
	self = [super init];
	if (self) {
		_valuesByParameter = NSMutableDictionary.new;
		_valuesByParameterAndTime = NSMutableDictionary.new;
		_flagsByParameter = NSMutableDictionary.new;
	}
	return self;
}
- (id)stagedValueFor:(UInt32)parameterID atTime:(CMTime)time
{
	NSString *timed = [NSString stringWithFormat:@"%u@%lld/%d", parameterID, time.value, time.timescale];
	return self.valuesByParameterAndTime[timed] ?: self.valuesByParameter[@(parameterID)];
}
- (BOOL)getParameterFlags:(FxParameterFlags *)flags fromParameter:(UInt32)parameterID
{
	*flags = (FxParameterFlags)self.flagsByParameter[@(parameterID)].unsignedIntValue;
	return YES;
}
- (BOOL)getFloatValue:(double *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSNumber *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSNumber.class]) { return NO; }
	*value = staged.doubleValue;
	return YES;
}
- (BOOL)getIntValue:(int *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSNumber *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSNumber.class]) { return NO; }
	*value = staged.intValue;
	return YES;
}
- (BOOL)getBoolValue:(BOOL *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSNumber *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSNumber.class]) { return NO; }
	*value = staged.boolValue;
	return YES;
}
- (BOOL)getStringParameterValue:(NSString **)string fromParameter:(UInt32)parameterID
{
	NSString *staged = self.valuesByParameter[@(parameterID)];
	if (![staged isKindOfClass:NSString.class]) { return NO; }
	*string = staged;
	return YES;
}
- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue alphaValue:(double *)alpha
	  fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSArray.class] || staged.count < 4) { return NO; }
	*red = [staged[0] doubleValue]; *green = [staged[1] doubleValue]; *blue = [staged[2] doubleValue]; *alpha = [staged[3] doubleValue];
	return YES;
}
- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSArray.class] || staged.count < 3) { return NO; }
	*red = [staged[0] doubleValue]; *green = [staged[1] doubleValue]; *blue = [staged[2] doubleValue];
	return YES;
}
- (BOOL)getXValue:(double *)x YValue:(double *)y fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *staged = [self stagedValueFor:parameterID atTime:time];
	if (![staged isKindOfClass:NSArray.class] || staged.count < 2) { return NO; }
	*x = [staged[0] doubleValue]; *y = [staged[1] doubleValue];
	return YES;
}
- (BOOL)getCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> **)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	id staged = self.valuesByParameter[@(parameterID)];
	if (![staged isKindOfClass:NSDictionary.class]) { return NO; }
	*value = staged;
	return YES;
}
@end

/*! Stands in for the FxGrip setting wrapper: it exposes the retrieval and info APIs the preset value primitives reach through. */
@interface FxGripFCPXMLTestSettingAPI : NSObject
@property (nonatomic, strong) FxGripFCPXMLTestRetrievalAPI *paramGetAPIv6;
@property (nonatomic, strong) FxGripFCPXMLTestInfoAPI *parameterInfoAPIv1;
@end
@implementation FxGripFCPXMLTestSettingAPI
@end

/*! A keyframe API with staged keyframe times per parameter channel; it records added keyframes. */
@interface FxGripFCPXMLTestKeyframeAPI : NSObject
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *channelsByParameter;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<NSValue *> *> *timesByParameter;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *stylesByParameter;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *added;
@end
@implementation FxGripFCPXMLTestKeyframeAPI
- (instancetype)init
{
	self = [super init];
	if (self) {
		_channelsByParameter = NSMutableDictionary.new;
		_timesByParameter = NSMutableDictionary.new;
		_stylesByParameter = NSMutableDictionary.new;
		_added = NSMutableArray.new;
	}
	return self;
}
- (NSError *)channelCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID
{
	NSNumber *channels = self.channelsByParameter[@(parameterID)];
	if (channels == nil) { return [NSError errorWithDomain:@"test" code:1 userInfo:nil]; }
	*count = channels.unsignedIntegerValue;
	return nil;
}
- (NSError *)keyframeCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	*count = self.timesByParameter[@(parameterID)].count;
	return nil;
}
- (NSError *)keyframe:(FxKeyframe *)keyframe forParameter:(NSUInteger)parameterID channel:(NSUInteger)channelIndex andIndex:(NSUInteger)keyframeIndex
{
	NSArray<NSValue *> *times = self.timesByParameter[@(parameterID)];
	if (keyframeIndex >= times.count) { return [NSError errorWithDomain:@"test" code:2 userInfo:nil]; }
	keyframe->time = times[keyframeIndex].CMTimeValue;
	keyframe->segmentStyle = (FxKeyframeSegmentStyle)self.stylesByParameter[@(parameterID)].unsignedIntegerValue;
	return nil;
}
- (NSError *)parameter:(NSUInteger)parameterID channel:(NSUInteger)channelIndex hasKeyframe:(BOOL *)hasKeyframe atTime:(CMTime)time
{
	*hasKeyframe = NO;
	for (NSValue *value in self.timesByParameter[@(parameterID)]) {
		if (CMTimeCompare(value.CMTimeValue, time) == 0) { *hasKeyframe = YES; }
	}
	return nil;
}
- (NSError *)addKeyframe:(const FxKeyframe *)keyframe toParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	[self.added addObject:@{@"parameter": @(parameterID), @"channel": @(channelIndex),
							@"time": [NSValue valueWithCMTime:keyframe->time], @"style": @(keyframe->segmentStyle)}];
	return nil;
}
@end

@interface FxGripFCPXMLTestUndoAPI : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *events;
@end
@implementation FxGripFCPXMLTestUndoAPI
- (instancetype)init { self = [super init]; if (self) { _events = NSMutableArray.new; } return self; }
- (BOOL)startUndoGroup:(NSString *)name { [self.events addObject:[@"start:" stringByAppendingString:name]]; return YES; }
- (BOOL)endUndoGroup { [self.events addObject:@"end"]; return YES; }
@end

/*! Records each apply instead of writing parameters. */
@interface FxGripFCPXMLTestPresetsAPI : FxGripPresetsAPI_v1
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *applies;
@property (nonatomic, strong) NSError *applyError;
@end
@implementation FxGripFCPXMLTestPresetsAPI
- (NSError *)setPreset:(FxGripPreset *)preset options:(FxGripParameterPresetFlags)flags atTime:(CMTime)time
{
	if (self.applies == nil) { self.applies = NSMutableArray.new; }
	[self.applies addObject:@{@"values": preset.parameterValues ?: @{}, @"flags": @(flags),
							  @"time": [NSValue valueWithCMTime:time], @"uuid": preset.pluginUuid ?: @""}];
	return self.applyError;
}
@end

@interface FxGripFCPXMLTestAPIManager : NSObject
@property (nonatomic, copy) NSString *pluginUUID;
@property (nonatomic, strong) FxGripFCPXMLTestSettingAPI *paramSetAPIv5;
@property (nonatomic, strong) FxGripFCPXMLTestRetrievalAPI *paramGetAPIv6;
@property (nonatomic, strong) FxGripFCPXMLTestInfoAPI *parameterInfoAPIv1;
@property (nonatomic, strong) FxGripFCPXMLTestPresetsAPI *presetsAPIv1;
@property (nonatomic, strong) FxGripFCPXMLTestKeyframeAPI *keyframeAPIv3;
@property (nonatomic, strong) FxGripFCPXMLTestUndoAPI *undoAPIv1;
@end
@implementation FxGripFCPXMLTestAPIManager
@end

@interface FxGripFCPXMLTestEffect : NSObject
@property (nonatomic, strong) FxGripFCPXMLTestAPIManager *apiManager;
@property (nonatomic, strong) NSDictionary<NSString *, id> *pluginProperties;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, FxGripFCPXMLTestParameter *> *parameters;
@property (nonatomic, copy) NSString *pluginDisplayName;
@property (nonatomic, assign) CMTime effectDurationTime;
/*! YES for a plug-in that asks the host for gamma-encoded processing. */
@property (nonatomic, assign) BOOL isGammaColorParameters;
@end
@implementation FxGripFCPXMLTestEffect
- (id)effectBase { return self; }
@end

#pragma mark - Tests

@interface FxGripFCPXMLAPI_v1Tests : XCTestCase
@property (nonatomic, strong) FxGripFCPXMLTestEffect *effect;
@property (nonatomic, strong) FxGripFCPXMLTestAPIManager *manager;
@property (nonatomic, strong) FxGripFCPXMLTestRetrievalAPI *retrieval;
@property (nonatomic, strong) FxGripFCPXMLTestInfoAPI *info;
@property (nonatomic, strong) FxGripFCPXMLTestKeyframeAPI *keyframes;
@property (nonatomic, strong) FxGripFCPXMLTestUndoAPI *undo;
@property (nonatomic, strong) FxGripFCPXMLTestPresetsAPI *presets;
@property (nonatomic, strong) FxGripFCPXMLAPI_v1 *api;
@end

@implementation FxGripFCPXMLAPI_v1Tests

- (void)addParameter:(FxParameterId)parameterID name:(NSString *)name type:(FxParameterType)type value:(id)value
{
	FxGripFCPXMLTestParameter *parameter = [[FxGripFCPXMLTestParameter alloc] init];
	parameter.parameterName = name;
	parameter.parameterType = type;
	self.effect.parameters[@(parameterID)] = parameter;
	self.info.typesByParameter[@(parameterID)] = @(type);
	if (value != nil) {
		self.retrieval.valuesByParameter[@(parameterID)] = value;
	}
}

- (void)setUp
{
	[super setUp];
	self.effect = [[FxGripFCPXMLTestEffect alloc] init];
	self.effect.parameters = NSMutableDictionary.new;
	self.effect.pluginDisplayName = @"Grip Glow";
	self.effect.effectDurationTime = CMTimeMake(5, 1);
	self.effect.pluginProperties = @{
		kProPlugPlugIn_UuidProperty: kFCPXMLTestPluginUUID,
		kProPlugPlugIn_ClassNameProperty: @"GripGlow",
		kProPlugPlugIn_DisplayNameProperty: @"Grip Glow",
		kProPlugPlugIn_GroupUUIDProperty: @"GROUP",
		kProPlugPlugIn_VersionProperty: @3,
		kProPlugPlugIn_SupportedPluginsProperty: @[kFCPXMLTestSupportedUUID],
	};
	self.retrieval = [[FxGripFCPXMLTestRetrievalAPI alloc] init];
	self.info = [[FxGripFCPXMLTestInfoAPI alloc] init];
	self.keyframes = [[FxGripFCPXMLTestKeyframeAPI alloc] init];
	self.undo = [[FxGripFCPXMLTestUndoAPI alloc] init];
	FxGripFCPXMLTestSettingAPI *setting = [[FxGripFCPXMLTestSettingAPI alloc] init];
	setting.paramGetAPIv6 = self.retrieval;
	setting.parameterInfoAPIv1 = self.info;
	self.manager = [[FxGripFCPXMLTestAPIManager alloc] init];
	self.manager.pluginUUID = kFCPXMLTestPluginUUID;
	self.manager.paramSetAPIv5 = setting;
	self.manager.paramGetAPIv6 = self.retrieval;
	self.manager.parameterInfoAPIv1 = self.info;
	self.manager.keyframeAPIv3 = self.keyframes;
	self.manager.undoAPIv1 = self.undo;
	self.effect.apiManager = self.manager;
	self.presets = [[FxGripFCPXMLTestPresetsAPI alloc] initWithAPI:nil effect:(id)self.effect];
	self.manager.presetsAPIv1 = self.presets;
	self.api = [[FxGripFCPXMLAPI_v1 alloc] initWithAPI:nil effect:(id)self.effect];

	[self addParameter:1 name:@"Amount" type:FxParameterType_Float value:@0.5];
	[self addParameter:2 name:@"Tint" type:FxParameterType_RGBA value:@[@1, @0.5, @0.25, @1]];
	[self addParameter:3 name:@"Center" type:FxParameterType_Point value:@[@0.25, @-0.25]];
	[self addParameter:4 name:@"Enabled" type:FxParameterType_Toggle value:@YES];
	[self addParameter:5 name:@"Label" type:FxParameterType_String value:@"Hello"];
	[self addParameter:6 name:@"Mode" type:FxParameterType_Menu value:@2];
	[self addParameter:7 name:@"Curve" type:FxParameterType_Custom value:@{@"points": @[@0, @1]}];
	[self addParameter:8 name:@"Secret" type:FxParameterType_Float value:@9];
	self.retrieval.flagsByParameter[@8] = @(kFxParameterFlag_HIDDEN);
	[self addParameter:9 name:@"Button" type:FxParameterType_PushButton value:nil];
	self.retrieval.flagsByParameter[@9] = @(kFxParameterFlag_PRESETNOVALUE);
}

#pragma mark Identity

- (void)testEffectIdentity
{
	XCTAssertEqualObjects(self.api.effectUID, [@"FxPlug:" stringByAppendingString:kFCPXMLTestPluginUUID]);
	FxGripFCPXMLEffect *resource = self.api.effectResource;
	XCTAssertEqualObjects(resource.fxPlugUUID, kFCPXMLTestPluginUUID);
	XCTAssertEqualObjects(resource.resourceName, @"Grip Glow");
	XCTAssertNil(resource.identifier);
	XCTAssertNil(self.api.api);
}

#pragma mark Capture

- (void)testCaptureWritesTypedParams
{
	FxGripFCPXMLFilter *filter = nil;
	NSError *error = [self.api captureFilter:&filter atTime:CMTimeMake(1, 1) options:FxGripFCPXMLCaptureDefault];
	XCTAssertNil(error);
	XCTAssertEqualObjects(filter.filterName, @"Grip Glow");
	XCTAssertNil(filter.effectIdentifier);
	XCTAssertEqualObjects([filter.params valueForKey:@"key"], (@[@"1", @"2", @"3", @"4", @"5", @"6", @"8"]),
						  @"custom values and no-value parameters are skipped by default");
	XCTAssertEqualObjects([filter paramWithKey:@"1"].paramName, @"Amount");
	XCTAssertEqualObjects([filter paramWithKey:@"1"].value, @"0.5");
	XCTAssertEqualObjects([filter paramWithKey:@"2"].value, @"1 0.5 0.25 1");
	XCTAssertEqualObjects([filter paramWithKey:@"3"].value, @"0.25 -0.25");
	XCTAssertEqualObjects([filter paramWithKey:@"4"].value, @"1");
	XCTAssertEqualObjects([filter paramWithKey:@"5"].value, @"Hello");
	XCTAssertEqualObjects([filter paramWithKey:@"6"].value, @"2");
	XCTAssertEqualObjects([filter paramWithKey:@"8"].value, @"9");
	XCTAssertFalse([filter paramWithKey:@"1"].isAnimated, @"keyframes are off by default");
	XCTAssertEqualObjects([filter validationProblemsForVersion:FxGripFCPXMLVersionLatest() recursive:YES],
						  @[@"filter-video: the required attribute 'ref' is missing."]);
}

- (void)testCaptureOptions
{
	FxGripFCPXMLFilter *filter = nil;
	XCTAssertNil([self.api captureFilter:&filter atTime:CMTimeMake(1, 1)
								 options:FxGripFCPXMLCaptureOmitHidden | FxGripFCPXMLCaptureCustomValues]);
	XCTAssertNil([filter paramWithKey:@"8"], @"hidden parameters are omitted on request");
	FxGripFCPXMLParam *custom = [filter paramWithKey:@"7"];
	XCTAssertNotNil(custom);
	XCTAssertNil(custom.value);
	XCTAssertEqualObjects([custom subparamNamed:FxGripFCPXMLValueArchiveParamName].auxValue, FxGripFCPXMLValueArchiveMarker);
	XCTAssertEqualObjects([FxGripPreset valueFromParam:custom archiveClasses:nil], (@{@"points": @[@0, @1]}));
}

- (void)testCaptureKeyframes
{
	self.keyframes.channelsByParameter[@1] = @1;
	self.keyframes.timesByParameter[@1] = @[[NSValue valueWithCMTime:CMTimeMake(0, 1)], [NSValue valueWithCMTime:CMTimeMake(2, 1)]];
	self.keyframes.stylesByParameter[@1] = @(kFxKeyframeSegmentStyle_EaseInNext);
	self.retrieval.valuesByParameterAndTime[@"1@0/1"] = @0;
	self.retrieval.valuesByParameterAndTime[@"1@2/1"] = @1;
	self.keyframes.channelsByParameter[@3] = @2;
	self.keyframes.timesByParameter[@3] = @[[NSValue valueWithCMTime:CMTimeMake(1, 1)]];
	self.keyframes.stylesByParameter[@3] = @(kFxKeyframeSegmentStyle_Linear);
	self.retrieval.valuesByParameterAndTime[@"3@1/1"] = @[@1, @1];
	self.keyframes.channelsByParameter[@2] = @4;
	self.keyframes.timesByParameter[@2] = @[];

	FxGripFCPXMLFilter *filter = nil;
	XCTAssertNil([self.api captureFilter:&filter atTime:CMTimeMake(1, 1) options:FxGripFCPXMLCaptureKeyframes]);
	FxGripFCPXMLParam *amount = [filter paramWithKey:@"1"];
	XCTAssertEqualObjects(amount.value, @"0.5", @"the initial value is read at the capture time");
	NSArray<FxGripFCPXMLKeyframe *> *keyframes = amount.keyframeAnimation.keyframes;
	XCTAssertEqual(keyframes.count, (NSUInteger)2);
	XCTAssertEqualObjects(keyframes[0].value, @"0");
	XCTAssertEqualObjects(keyframes[0].interpolation, FxGripFCPXMLKeyframeInterpolationEaseIn);
	XCTAssertEqualObjects(keyframes[1].value, @"1");
	XCTAssertEqual(CMTimeCompare(keyframes[1].time, CMTimeMake(2, 1)), 0);
	FxGripFCPXMLParam *center = [filter paramWithKey:@"3"];
	XCTAssertEqual(center.keyframeAnimation.keyframes.count, (NSUInteger)1);
	XCTAssertEqualObjects(center.keyframeAnimation.keyframes.firstObject.value, @"1 1");
	XCTAssertNil(center.keyframeAnimation.keyframes.firstObject.interpolation, @"linear is the DTD default");
	XCTAssertFalse([filter paramWithKey:@"2"].isAnimated);
	XCTAssertFalse([filter paramWithKey:@"4"].isAnimated, @"a parameter the keyframe API refuses has no animation");
}

- (void)testCaptureDocument
{
	FxGripFCPXMLDocument *document = nil;
	XCTAssertNil([self.api captureDocument:&document atTime:kCMTimeZero options:FxGripFCPXMLCaptureDefault]);
	XCTAssertNotNil(document);
	FxGripFCPXMLEffect *effect = document.resources.effects.firstObject;
	XCTAssertEqualObjects(effect.fxPlugUUID, kFCPXMLTestPluginUUID);
	XCTAssertEqualObjects(effect.identifier, @"r1");
	FxGripFCPXMLStoryElement *clip = document.events.firstObject.clips.firstObject;
	XCTAssertEqualObjects(clip.clipName, @"Grip Glow");
	XCTAssertEqual(CMTimeCompare(clip.duration, CMTimeMake(5, 1)), 0);
	XCTAssertEqualObjects(clip.videoFilters.firstObject.effectIdentifier, @"r1");
	XCTAssertEqualObjects(clip.videoFilters.firstObject.effect, effect);
	XCTAssertEqualObjects(document.validationProblems, @[]);
	XCTAssertEqualObjects([self.api compatibleFiltersInDocument:document], clip.videoFilters);

	self.effect.effectDurationTime = kCMTimeInvalid;
	XCTAssertNil([self.api captureDocument:&document atTime:kCMTimeZero options:FxGripFCPXMLCaptureDefault]);
	XCTAssertEqual(CMTimeCompare(document.events.firstObject.clips.firstObject.duration, CMTimeMake(1, 1)), 0,
				   @"one second stands in for an unknown duration");
}

- (void)testCaptureRefusesWithoutOutParameterOrAPIs
{
	XCTAssertEqual([self.api captureFilter:(FxGripFCPXMLFilter * __strong _Nullable * _Nonnull)NULL atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertEqual([self.api captureDocument:(FxGripFCPXMLDocument * __strong _Nullable * _Nonnull)NULL atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	self.manager.paramGetAPIv6 = nil;
	FxGripFCPXMLFilter *filter = nil;
	XCTAssertEqual([self.api captureFilter:&filter atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertNil(filter);
}

#pragma mark Apply

- (FxGripFCPXMLFilter *)filterWithParams:(NSArray<FxGripFCPXMLParam *> *)params
{
	FxGripFCPXMLFilter *filter = [FxGripFCPXMLFilter videoFilterWithEffectIdentifier:nil name:@"Incoming"];
	for (FxGripFCPXMLParam *param in params) {
		[filter addParam:param];
	}
	return filter;
}

- (void)testApplyMatchesByKeyAndDecodesByType
{
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[
		[FxGripFCPXMLParam paramWithName:@"Renamed" key:@"1" value:@"0.75"],
		[FxGripFCPXMLParam paramWithName:@"Tint" key:@"2" value:@"0 0 1"],
		[FxGripFCPXMLParam paramWithName:@"Center" key:@"3" value:@"1 2"],
		[FxGripFCPXMLParam paramWithName:@"Enabled" key:@"4" value:@"0"],
		[FxGripFCPXMLParam paramWithName:@"Label" key:@"5" value:@"Bye"],
		[FxGripFCPXMLParam paramWithName:@"Mode" key:@"6" value:@"1"],
		[FxGripFCPXMLParam paramWithName:@"Unknown" key:@"42" value:@"1"],
		[FxGripFCPXMLParam paramWithName:@"Nameless" key:nil value:@"1"],
	]];
	NSError *error = [self.api applyFilter:filter atTime:CMTimeMake(3, 1) options:FxGripFCPXMLApplyDefault];
	XCTAssertNil(error);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)1);
	NSDictionary *apply = self.presets.applies.firstObject;
	NSDictionary *values = apply[@"values"];
	XCTAssertEqualObjects(values[@"1"], @0.75);
	XCTAssertEqualObjects(values[@"2"][kFxParameterProperty_Alpha], @1);
	XCTAssertEqualObjects(values[@"3"][kFxParameterProperty_Y], @2);
	XCTAssertEqualObjects(values[@"4"], @NO);
	XCTAssertEqualObjects(values[@"5"], @"Bye");
	XCTAssertEqualObjects(values[@"6"], @1);
	XCTAssertNil(values[@"42"]);
	XCTAssertEqual(values.count, (NSUInteger)6);
	XCTAssertEqual(CMTimeCompare([apply[@"time"] CMTimeValue], CMTimeMake(3, 1)), 0);
	XCTAssertEqualObjects(apply[@"uuid"], kFCPXMLTestPluginUUID);
	NSUInteger flags = [apply[@"flags"] unsignedIntegerValue];
	XCTAssertTrue(flags & kFxParameterPreset_IgnoreCompatibility);
	XCTAssertTrue(flags & kFxParameterPreset_IgnoreMetaData);
	XCTAssertFalse(flags & kFxParameterPreset_IgnoreTagBoundary);
	XCTAssertEqual(self.undo.events.count, (NSUInteger)0);
}

- (void)testApplyMatchesByNameOnRequest
{
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[
		[FxGripFCPXMLParam paramWithName:@"Amount" key:@"77" value:@"0.1"],
		[FxGripFCPXMLParam paramWithName:@"Label" key:nil value:@"Named"],
		[FxGripFCPXMLParam paramWithName:@"Nope" key:nil value:@"1"],
	]];
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)1, @"a keyless param matches by name even by default");
	XCTAssertEqualObjects(self.presets.applies.firstObject[@"values"], @{@"5": @"Named"});
	[self.presets.applies removeAllObjects];
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyMatchNames | FxGripFCPXMLApplyIgnoreTagBoundary]);
	NSDictionary *values = self.presets.applies.firstObject[@"values"];
	XCTAssertEqualObjects(values[@"1"], @0.1, @"a key that names nothing falls back to the name");
	XCTAssertEqualObjects(values[@"5"], @"Named");
	XCTAssertTrue([self.presets.applies.firstObject[@"flags"] unsignedIntegerValue] & kFxParameterPreset_IgnoreTagBoundary);
}

- (void)testApplyNothingWhenNoParamMatches
{
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[[FxGripFCPXMLParam paramWithName:@"X" key:@"99" value:@"1"]]];
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyUndoGroup]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)0);
	XCTAssertEqual(self.undo.events.count, (NSUInteger)0, @"no undo group opens for an empty apply");
}

- (void)testApplyKeyframesAddsHostKeyframes
{
	self.keyframes.channelsByParameter[@1] = @1;
	self.keyframes.timesByParameter[@1] = @[[NSValue valueWithCMTime:CMTimeMake(0, 1)]];
	self.keyframes.channelsByParameter[@3] = @2;
	self.keyframes.timesByParameter[@3] = @[];
	FxGripFCPXMLParam *amount = [FxGripFCPXMLParam paramWithName:@"Amount" key:@"1" value:@"0"];
	[[amount keyframeAnimationCreatingIfNeeded] addKeyframeAtTime:CMTimeMake(0, 1) value:@"0"];
	FxGripFCPXMLKeyframe *eased = [[amount keyframeAnimationCreatingIfNeeded] addKeyframeAtTime:CMTimeMake(2, 1) value:@"1"];
	eased.interpolation = FxGripFCPXMLKeyframeInterpolationEase;
	FxGripFCPXMLParam *center = [FxGripFCPXMLParam paramWithName:@"Center" key:@"3" value:@"0 0"];
	[[center keyframeAnimationCreatingIfNeeded] addKeyframeAtTime:CMTimeMake(2, 1) value:@"1 1"];
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[amount, center]];

	XCTAssertNil([self.api applyFilter:filter atTime:CMTimeMake(5, 1) options:FxGripFCPXMLApplyUndoGroup]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)3, @"the static values, then each keyframe time");
	XCTAssertEqual(CMTimeCompare([self.presets.applies[0][@"time"] CMTimeValue], CMTimeMake(5, 1)), 0);
	XCTAssertEqualObjects(self.presets.applies[0][@"values"][@"1"], @0);
	XCTAssertEqual(CMTimeCompare([self.presets.applies[1][@"time"] CMTimeValue], CMTimeMake(0, 1)), 0);
	XCTAssertEqualObjects(self.presets.applies[1][@"values"], @{@"1": @0});
	XCTAssertEqual(CMTimeCompare([self.presets.applies[2][@"time"] CMTimeValue], CMTimeMake(2, 1)), 0);
	XCTAssertEqualObjects(self.presets.applies[2][@"values"][@"1"], @1);
	XCTAssertEqualObjects(self.presets.applies[2][@"values"][@"3"][kFxParameterProperty_X], @1);
	// Parameter 1 has a host keyframe at 0 already, so one is added at 2; parameter 3 gets both channels at 2.
	XCTAssertEqual(self.keyframes.added.count, (NSUInteger)3, @"%@", self.keyframes.added);
	XCTAssertEqualObjects(self.keyframes.added[0][@"parameter"], @1);
	XCTAssertEqualObjects(self.keyframes.added[0][@"style"], @(kFxKeyframeSegmentStyle_EaseOutCurrentEaseInNext));
	XCTAssertEqualObjects(self.keyframes.added[1][@"parameter"], @3);
	XCTAssertEqualObjects(self.keyframes.added[2][@"channel"], @1);
	XCTAssertEqualObjects(self.undo.events, (@[@"start:Apply Incoming", @"end"]));
}

- (void)testApplyIgnoresKeyframesOnRequestAndWithoutKeyframeAPI
{
	FxGripFCPXMLParam *amount = [FxGripFCPXMLParam paramWithName:@"Amount" key:@"1" value:@"0"];
	[[amount keyframeAnimationCreatingIfNeeded] addKeyframeAtTime:CMTimeMake(2, 1) value:@"1"];
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[amount]];
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyIgnoreKeyframes]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)1);
	[self.presets.applies removeAllObjects];
	self.manager.keyframeAPIv3 = nil;
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)2, @"values still write at each keyframe time");
	XCTAssertEqual(self.keyframes.added.count, (NSUInteger)0);
}

- (void)testApplyRefusesAnotherPluginUnlessIgnored
{
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	FxGripFCPXMLEffect *other = [document.resources effectForFxPlugUUID:@"OTHER" name:@"Other"];
	FxGripFCPXMLStoryElement *clip = [FxGripFCPXMLStoryElement clipWithName:@"C" duration:CMTimeMake(1, 1)];
	FxGripFCPXMLFilter *filter = [FxGripFCPXMLFilter videoFilterWithEffectIdentifier:other.identifier name:@"Other"];
	[filter setValue:@"1" forParamNamed:@"Amount" key:@"1"];
	[clip addVideoFilter:filter];
	[[document.libraryCreatingIfNeeded firstEventCreatingIfNeeded] addItem:clip];

	XCTAssertFalse([self.api isCompatibleFilter:filter]);
	NSError *error = [self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault];
	XCTAssertEqual(error.code, kFxGripError_FCPXMLIncompatible);
	XCTAssertTrue([error.localizedDescription containsString:@"FxPlug:OTHER"]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)0);
	XCTAssertEqual([self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault].code, kFxGripError_FCPXMLIncompatible);
	XCTAssertEqualObjects([self.api compatibleFiltersInDocument:document], @[]);

	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyIgnoreCompatibility]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)1);

	FxGripFCPXMLEffect *supported = [document.resources effectForFxPlugUUID:kFCPXMLTestSupportedUUID name:@"Older"];
	filter.effectIdentifier = supported.identifier;
	XCTAssertTrue([self.api isCompatibleFilter:filter], @"a supportedPlugins alternative is compatible");
	XCTAssertEqual([self.api compatibleFiltersInDocument:document].count, (NSUInteger)1);
	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	filter.effectIdentifier = @"r77";
	XCTAssertTrue([self.api isCompatibleFilter:filter], @"an unresolvable reference carries no identity");
	XCTAssertTrue([self.api isCompatibleFilter:[self filterWithParams:@[]]]);
}

- (void)testApplyErrorsAndMissingAPIs
{
	XCTAssertEqual([self.api applyFilter:(id _Nonnull)nil atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertEqual([self.api applyDocument:(id _Nonnull)nil atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[[FxGripFCPXMLParam paramWithName:@"Amount" key:@"1" value:@"1"]]];
	self.presets.applyError = [NSError errorWithDomain:@"test" code:5 userInfo:nil];
	XCTAssertEqual([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyUndoGroup].code, 5);
	XCTAssertEqualObjects(self.undo.events.lastObject, @"end", @"the undo group closes on an error");
	self.manager.presetsAPIv1 = nil;
	XCTAssertEqual([self.api applyFilter:filter atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	FxGripFCPXMLDocument *empty = [[FxGripFCPXMLDocument alloc] init];
	XCTAssertEqual([self.api applyDocument:empty atTime:kCMTimeZero options:0].code, kFxGripError_FCPXMLIncompatible);
}

#pragma mark Presets

- (void)testPresetConversions
{
	FxGripPreset *preset = [[FxGripPreset alloc] init];
	preset.name = @"Warm";
	preset.parameterValues = @{@"1": @0.25, @"5": @"Text"};
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	FxGripFCPXMLFilter *filter = [self.api filterFromPreset:preset inDocument:document];
	XCTAssertEqualObjects(filter.effectIdentifier, @"r1");
	XCTAssertEqualObjects(document.resources.effects.firstObject.fxPlugUUID, kFCPXMLTestPluginUUID);
	XCTAssertEqualObjects([filter paramWithKey:@"1"].paramName, @"Amount", @"names come from the effect's parameters");
	XCTAssertEqualObjects([filter paramWithKey:@"5"].value, @"Text");
	XCTAssertEqualObjects([self.api filterFromPreset:preset inDocument:nil].effectIdentifier, @"r1");

	FxGripPreset *back = [self.api presetFromFilter:filter label:@"Back"];
	XCTAssertEqualObjects(back.name, @"Back");
	XCTAssertEqualObjects(back.pluginUuid, kFCPXMLTestPluginUUID);
	XCTAssertEqualObjects(back.pluginLocalizedName, @"Grip Glow");
	XCTAssertEqualObjects(back.pluginVersion, @"3");
	XCTAssertEqualObjects(back.parameterValues[@"1"], @0.25);
	XCTAssertEqualObjects([self.api presetFromFilter:filter label:nil].name, @"Warm");
}

#pragma mark Final Cut Pro's template form

/*! The document Final Cut Pro 13.0.1 exported for an FxGrip effect under a Motion template. The
	caller keeps it: a filter resolves its effect through the document. */
- (FxGripFCPXMLDocument *)exportedTemplateDocument
{
	NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"TemplateExport" withExtension:@"fcpxml"];
	XCTAssertNotNil(url);
	NSError *error = nil;
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:url error:&error];
	XCTAssertNotNil(document, @"%@", error);
	return document;
}

/*! The status the plug-in holds in its custom parameter. */
- (FxGripDictionary *)stagedStatus
{
	FxGripDictionary *status = [[FxGripDictionary alloc] init];
	[status setObject:@2 forKey:@"intValue"];
	[status setObject:@"sent" forKey:@"stringValue"];
	return status;
}

/*! Gives the effect the parameters of the plug-in the export came from, and the `templates`
	plugin property; nil declares none. The recorded plug-in's Tint is an RGB parameter; an RGBA
	one here covers the alpha, which Final Cut Pro's form does not carry. */
- (void)useExportedPlugInDeclaringTemplates:(id)declaration
{
	[self.effect.parameters removeAllObjects];
	[self.info.typesByParameter removeAllObjects];
	[self.retrieval.valuesByParameter removeAllObjects];
	[self.retrieval.flagsByParameter removeAllObjects];
	[self addParameter:1 name:@"Amount" type:FxParameterType_Float value:@0.5];
	[self addParameter:2 name:@"Tint" type:FxParameterType_RGBA value:@[@1, @0.5, @0, @0.8]];
	[self addParameter:3 name:@"Mix" type:FxParameterType_Float value:@1];
	[self addParameter:100 name:@"Workflow" type:FxParameterType_Custom value:self.stagedStatus];
	FxGripFCPXMLTestStatusParameter *status = [[FxGripFCPXMLTestStatusParameter alloc] init];
	status.parameterName = @"Workflow";
	status.parameterType = FxParameterType_Custom;
	self.effect.parameters[@100] = status;
	// FxGrip's hidden instance data gives no value to a capture or a preset.
	[self addParameter:9995 name:@"Plugin Data" type:FxParameterType_Custom value:@{@"data": @1}];
	self.retrieval.flagsByParameter[@9995] = @(kFxParameterFlag_PRESETNOVALUE);
	NSMutableDictionary *properties = [self.effect.pluginProperties mutableCopy];
	[properties removeObjectForKey:kProPlugPlugInX_TemplatesProperty];
	if (declaration != nil) {
		properties[kProPlugPlugInX_TemplatesProperty] = declaration;
	}
	self.effect.pluginProperties = properties;
}

- (NSDictionary *)templateDeclaration
{
	return @{kFxGripTemplateProperty_UID: kFCPXMLTestTemplateUID, kFxGripTemplateProperty_KeyPrefix: kFCPXMLTestTemplateKeyPrefix};
}

/*! @abstract A filter that names a Motion template is compatible once the plug-in declares the template. */
- (void)testAnExportedFilterIsCompatibleOnceThePlugInDeclaresItsTemplate
{
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *filter = [document elementsNamed:@"filter-video"].firstObject;
	XCTAssertEqualObjects(filter.effect.uid, kFCPXMLTestTemplateUID);

	[self useExportedPlugInDeclaringTemplates:nil];
	XCTAssertEqualObjects(self.api.templateReferences, @[]);
	XCTAssertNil([self.api templateReferenceForFilter:filter]);
	XCTAssertFalse([self.api isCompatibleFilter:filter]);
	XCTAssertEqual([self.api compatibleFiltersInDocument:document].count, (NSUInteger)0);
	NSError *error = [self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault];
	XCTAssertEqual(error.code, kFxGripError_FCPXMLIncompatible);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)0);

	[self useExportedPlugInDeclaringTemplates:@"~/Effects.localized/Other/Glow/Glow.moef"];
	XCTAssertFalse([self.api isCompatibleFilter:filter], @"another template is another effect");

	// The uid alone, as a string: the export supplies the rest.
	[self useExportedPlugInDeclaringTemplates:kFCPXMLTestTemplateUID];
	XCTAssertTrue([self.api isCompatibleFilter:filter]);
	XCTAssertEqual([self.api compatibleFiltersInDocument:document].count, (NSUInteger)1);
	XCTAssertEqual(self.api.templateReferences.count, (NSUInteger)1);
	XCTAssertNil(self.api.templateReferences.firstObject.keyPrefix);
	FxGripFCPXMLTemplateReference *reference = [self.api templateReferenceForFilter:filter];
	XCTAssertEqualObjects(reference.uid, kFCPXMLTestTemplateUID);
	XCTAssertEqualObjects(reference.keyPrefix, kFCPXMLTestTemplateKeyPrefix);
	XCTAssertEqualObjects(reference.name, @"WorkflowProbe Tint");
	XCTAssertTrue([reference.source hasPrefix:@"file:///Users/example/"]);
	XCTAssertEqual(reference.exportedCustomValues.count, (NSUInteger)2, @"the export's custom values come along");

	// Declared among several, with an FxPlug filter still compatible beside it.
	[self useExportedPlugInDeclaringTemplates:@[@"~/Effects.localized/Other/Glow/Glow.moef", self.templateDeclaration]];
	XCTAssertTrue([self.api isCompatibleFilter:filter]);
	XCTAssertEqual(self.api.templateReferences.count, (NSUInteger)2);
	FxGripFCPXMLEffect *own = [document.resources effectForFxPlugUUID:kFCPXMLTestPluginUUID name:@"Grip Glow"];
	XCTAssertEqualObjects(own.fxPlugUUID, kFCPXMLTestPluginUUID, @"a template effect is no match for an FxPlug UUID");
	filter.effectIdentifier = own.identifier;
	XCTAssertTrue([self.api isCompatibleFilter:filter]);
	XCTAssertNil([self.api templateReferenceForFilter:filter], @"an FxPlug uid names no template");
}

/*! @abstract A Final Cut Pro export applies by parameter ID, with its color and custom value decoded. */
- (void)testAnExportedFilterAppliesByParameterID
{
	[self useExportedPlugInDeclaringTemplates:self.templateDeclaration];
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *filter = [document elementsNamed:@"filter-video"].firstObject;
	// A template can publish a parameter under another name; the key still names it.
	[filter paramNamed:@"Amount"].paramName = @"Strength";
	[filter paramNamed:@"Tint"].paramName = @"Couleur";

	XCTAssertNil([self.api applyDocument:document atTime:CMTimeMake(1, 1) options:FxGripFCPXMLApplyDefault]);
	XCTAssertEqual(self.presets.applies.count, (NSUInteger)4, @"the static values, then one write per Mix keyframe");
	NSDictionary *values = self.presets.applies.firstObject[@"values"];
	XCTAssertEqualObjects(values[@"1"], @1);
	// The color: sRGB-encoded in the document, linear in the plug-in.
	NSDictionary *tint = values[@"2"];
	XCTAssertEqualObjects(tint[kFxParameterProperty_Red], @0);
	XCTAssertEqualWithAccuracy([tint[kFxParameterProperty_Green] doubleValue], 0.25, 1e-6, @"0.537099 in the document");
	XCTAssertEqualWithAccuracy([tint[kFxParameterProperty_Blue] doubleValue], 1, 1e-12);
	XCTAssertNil(tint[kFxParameterProperty_Alpha], @"the form carries no alpha, so the RGBA parameter keeps its own");
	// The custom value: the plug-in's class, out of the Motion fragment.
	FxGripDictionary *status = values[@"100"];
	XCTAssertTrue([status isKindOfClass:FxGripDictionary.class]);
	XCTAssertEqualObjects(status.data, @{}, @"the status the recorded plug-in held");
	XCTAssertNil(values[@"9995"], @"the hidden instance data gives and takes no value");
	XCTAssertEqual(values.count, (NSUInteger)3);
	XCTAssertEqual(CMTimeCompare([self.presets.applies.firstObject[@"time"] CMTimeValue], CMTimeMake(1, 1)), 0);
	NSArray<NSValue *> *keyframeTimes = @[[NSValue valueWithCMTime:CMTimeMake(6300, 3000)], [NSValue valueWithCMTime:CMTimeMake(6303, 3000)],
										  [NSValue valueWithCMTime:CMTimeMake(8, 1)]];
	for (NSUInteger index = 0; index < keyframeTimes.count; index++) {
		NSDictionary *apply = self.presets.applies[index + 1];
		XCTAssertEqualObjects(apply[@"values"], @{@"3": @0.75});
		XCTAssertEqual(CMTimeCompare([apply[@"time"] CMTimeValue], keyframeTimes[index].CMTimeValue), 0);
	}

	// A plug-in that asks for gamma-encoded processing holds gamma-encoded colors: the components pass as written.
	[self.presets.applies removeAllObjects];
	self.effect.isGammaColorParameters = YES;
	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyIgnoreKeyframes]);
	NSDictionary *gammaTint = self.presets.applies.firstObject[@"values"][@"2"];
	XCTAssertEqualObjects(gammaTint[kFxParameterProperty_Green], @0.537099);
	XCTAssertNil(gammaTint[kFxParameterProperty_Alpha]);
	self.effect.isGammaColorParameters = NO;

	// Without the flag the instance data would be read. Its class is not one the parameter allows, so it does not decode.
	[self.presets.applies removeAllObjects];
	[self.retrieval.flagsByParameter removeAllObjects];
	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:FxGripFCPXMLApplyIgnoreKeyframes]);
	XCTAssertNil(self.presets.applies.firstObject[@"values"][@"9995"]);
	XCTAssertNotNil(self.presets.applies.firstObject[@"values"][@"100"]);

	// The same params outside a document carry no effect to check and still apply by ID, in Final Cut Pro's form.
	[self.presets.applies removeAllObjects];
	FxGripFCPXMLFilter *detached = [self filterWithParams:@[
		[FxGripFCPXMLParam paramWithName:@"Strength" key:@"9999/10003/10007/3/1504710273/1" value:@"0.25"],
		[FxGripFCPXMLParam paramWithName:@"Couleur" key:@"9999/10003/10007/3/1504710273/2" value:@"0 0.537099 1"],
		[FxGripFCPXMLParam paramWithName:@"Gone" key:@"9999/10003/10007/3/1504710273/42" value:@"1"],
	]];
	XCTAssertNil([self.api applyFilter:detached atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	NSDictionary *detachedValues = self.presets.applies.firstObject[@"values"];
	XCTAssertEqualObjects(detachedValues[@"1"], @0.25);
	XCTAssertEqualWithAccuracy([detachedValues[@"2"][kFxParameterProperty_Green] doubleValue], 0.25, 1e-6, @"the key path names the form");
	XCTAssertEqual(detachedValues.count, (NSUInteger)2, @"a path to a parameter the effect lacks writes nothing");

	// FxGrip's own form keeps the components as held, with alpha.
	[self.presets.applies removeAllObjects];
	FxGripFCPXMLFilter *own = [self filterWithParams:@[[FxGripFCPXMLParam paramWithName:@"Tint" key:@"2" value:@"0 0.537099 1"]]];
	XCTAssertNil([self.api applyFilter:own atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	NSDictionary *ownTint = self.presets.applies.firstObject[@"values"][@"2"];
	XCTAssertEqualObjects(ownTint[kFxParameterProperty_Green], @0.537099);
	XCTAssertEqualObjects(ownTint[kFxParameterProperty_Alpha], @1);
}

/*! @abstract A key path under another prefix than the declared one belongs to another node of the template. */
- (void)testAKeyPathUnderAnotherPrefixWritesNothing
{
	[self useExportedPlugInDeclaringTemplates:self.templateDeclaration];
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *filter = [document elementsNamed:@"filter-video"].firstObject;
	[filter addParam:[FxGripFCPXMLParam paramWithName:@"Amount" key:@"9999/10003/10007/3/77/1" value:@"0.2"]];
	FxGripFCPXMLApplyOptions options = FxGripFCPXMLApplyMatchNames | FxGripFCPXMLApplyIgnoreKeyframes;
	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:options]);
	XCTAssertEqualObjects(self.presets.applies.firstObject[@"values"][@"1"], @1, @"the other node's Amount writes nothing, by key or by name");

	// A declaration without a key prefix cannot tell the nodes apart: the last param wins.
	[self.presets.applies removeAllObjects];
	[self useExportedPlugInDeclaringTemplates:kFCPXMLTestTemplateUID];
	XCTAssertNil([self.api applyDocument:document atTime:kCMTimeZero options:options]);
	XCTAssertEqualObjects(self.presets.applies.firstObject[@"values"][@"1"], @0.2);
}

/*! @abstract A capture for a template writes the template's key paths and Final Cut Pro's value encodings. */
- (void)testCaptureInFinalCutProsForm
{
	[self useExportedPlugInDeclaringTemplates:self.templateDeclaration];
	FxGripFCPXMLTemplateReference *declared = self.api.templateReferences.firstObject;
	FxGripFCPXMLFilter *filter = nil;
	XCTAssertNil([self.api captureFilter:&filter forTemplate:declared atTime:kCMTimeZero options:FxGripFCPXMLCaptureDefault]);
	XCTAssertEqualObjects(filter.filterName, @"WorkflowProbe Tint", @"Final Cut Pro names the filter after the template");
	XCTAssertNil(filter.effectIdentifier);
	XCTAssertEqualObjects([filter paramNamed:@"Amount"].key, @"9999/10003/10007/3/1504710273/1");
	XCTAssertEqualObjects([filter paramNamed:@"Tint"].key, @"9999/10003/10007/3/1504710273/2");
	XCTAssertEqualObjects([filter paramNamed:@"Mix"].key, @"9999/10003/10007/3/1504710273/3");
	XCTAssertEqualObjects(filter.templateKeyPrefix, kFCPXMLTestTemplateKeyPrefix);
	XCTAssertEqualObjects([filter paramNamed:@"Amount"].value, @"0.5");
	// The color: three sRGB-encoded components. The plug-in holds 1, 0.5, 0 with alpha 0.8.
	NSArray<NSNumber *> *tint = [FxGripFCPXMLValue numbersForString:[filter paramNamed:@"Tint"].value];
	XCTAssertEqual(tint.count, (NSUInteger)3, @"the form carries no alpha");
	XCTAssertEqualObjects(tint[0], @1);
	XCTAssertEqualWithAccuracy(tint[1].doubleValue, 0.735356983052449, 1e-12);
	XCTAssertEqualObjects(tint[2], @0);
	XCTAssertNil([filter paramNamed:@"Workflow"], @"custom values stay out by default");
	XCTAssertEqual(filter.params.count, (NSUInteger)3);

	// The document: the first declared template with a key prefix stands in for nil.
	FxGripFCPXMLDocument *document = nil;
	XCTAssertNil([self.api captureDocument:&document forTemplate:nil atTime:kCMTimeZero options:FxGripFCPXMLCaptureCustomValues]);
	XCTAssertEqual(document.resources.effects.count, (NSUInteger)1);
	FxGripFCPXMLEffect *effect = document.resources.effects.firstObject;
	XCTAssertEqualObjects(effect.uid, kFCPXMLTestTemplateUID);
	XCTAssertEqualObjects(effect.resourceName, @"WorkflowProbe Tint");
	XCTAssertNil(effect.source, @"a declaration names no path on this machine");
	FxGripFCPXMLFilter *captured = [document elementsNamed:@"filter-video"].firstObject;
	XCTAssertEqualObjects(captured.effectIdentifier, effect.identifier);
	XCTAssertEqualObjects(captured.effect.uid, kFCPXMLTestTemplateUID);
	XCTAssertEqualObjects(document.validationProblems, @[]);
	XCTAssertNil([captured paramNamed:@"Plugin Data"], @"the hidden instance data gives no value");
	XCTAssertEqual(captured.params.count, (NSUInteger)4);

	// The custom value: a Motion fragment in the value, no nested archive. With no exported
	// value to copy from, the fragment carries the default flags and the value as its default.
	FxGripFCPXMLParam *custom = [captured paramNamed:@"Workflow"];
	XCTAssertEqualObjects(custom.key, @"9999/10003/10007/3/1504710273/100");
	XCTAssertNil([custom subparamNamed:FxGripFCPXMLValueArchiveParamName]);
	FxGripFCPXMLMotionValue *motion = [FxGripFCPXMLMotionValue motionValueWithString:custom.value];
	XCTAssertEqualObjects(motion.parameterName, @"Workflow");
	XCTAssertEqual(motion.parameterID, (NSUInteger)100);
	XCTAssertEqual(motion.channelFlags, FxGripFCPXMLMotionDefaultChannelFlags);
	XCTAssertEqualObjects(motion.defaultData, motion.data);
	XCTAssertEqualObjects([motion objectWithClasses:[NSSet setWithObject:FxGripDictionary.class]], self.stagedStatus);

	// The written document reads back by ID through the same API, to the values the plug-in holds.
	FxGripFCPXMLDocument *reread = [[FxGripFCPXMLDocument alloc] initWithXMLString:document.XMLString error:NULL];
	FxGripFCPXMLFilter *rereadFilter = [reread elementsNamed:@"filter-video"].firstObject;
	XCTAssertEqualObjects(rereadFilter.effect.uid, kFCPXMLTestTemplateUID);
	XCTAssertEqualObjects([rereadFilter paramNamed:@"Mix"].key, @"9999/10003/10007/3/1504710273/3");
	XCTAssertTrue([self.api isCompatibleFilter:rereadFilter]);
	XCTAssertNil([self.api applyDocument:reread atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	NSDictionary *values = self.presets.applies.firstObject[@"values"];
	XCTAssertEqualObjects(values[@"1"], @0.5);
	XCTAssertEqualObjects(values[@"3"], @1);
	XCTAssertEqualWithAccuracy([values[@"2"][kFxParameterProperty_Red] doubleValue], 1, 1e-12);
	XCTAssertEqualWithAccuracy([values[@"2"][kFxParameterProperty_Green] doubleValue], 0.5, 1e-12);
	XCTAssertEqualObjects(values[@"2"][kFxParameterProperty_Blue], @0);
	XCTAssertNil(values[@"2"][kFxParameterProperty_Alpha]);
	XCTAssertEqualObjects(values[@"100"], self.stagedStatus);
	XCTAssertEqual(values.count, (NSUInteger)4);

	// A reference read from Final Cut Pro's export needs no declaration. It carries the source,
	// and for each custom parameter the flags and the default Final Cut Pro wrote.
	[self useExportedPlugInDeclaringTemplates:nil];
	FxGripFCPXMLDocument *exportedDocument = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *exported = [exportedDocument elementsNamed:@"filter-video"].firstObject;
	FxGripFCPXMLTemplateReference *exportedReference = [FxGripFCPXMLTemplateReference referenceWithFilter:exported];
	XCTAssertNotNil(exportedReference);
	FxGripFCPXMLDocument *fromExport = nil;
	XCTAssertNil([self.api captureDocument:&fromExport forTemplate:exportedReference atTime:kCMTimeZero options:FxGripFCPXMLCaptureCustomValues]);
	FxGripFCPXMLEffect *fromExportEffect = fromExport.resources.effects.firstObject;
	XCTAssertEqualObjects(fromExportEffect.uid, kFCPXMLTestTemplateUID);
	XCTAssertEqualObjects(fromExportEffect.source, exported.effect.source);
	FxGripFCPXMLFilter *fromExportFilter = [fromExport elementsNamed:@"filter-video"].firstObject;
	FxGripFCPXMLMotionValue *recorded = [FxGripFCPXMLMotionValue motionValueWithString:[exported paramNamed:@"Workflow"].value];
	FxGripFCPXMLMotionValue *written = [FxGripFCPXMLMotionValue motionValueWithString:[fromExportFilter paramNamed:@"Workflow"].value];
	XCTAssertEqual(written.channelFlags, recorded.channelFlags);
	XCTAssertEqualObjects(written.defaultData, recorded.defaultData, @"the default Final Cut Pro wrote");
	XCTAssertNotEqualObjects(written.data, recorded.data);
	XCTAssertEqualObjects([written objectWithClasses:[NSSet setWithObject:FxGripDictionary.class]], self.stagedStatus);
	XCTAssertEqual(recorded.channelFlags, exportedReference.exportedCustomValues[@100].channelFlags, @"the reference's own value is left as it was");
	XCTAssertEqualObjects(exportedReference.exportedCustomValues[@100].data, recorded.data);

	// A plug-in that holds gamma-encoded colors writes its components as they are.
	self.effect.isGammaColorParameters = YES;
	FxGripFCPXMLFilter *gamma = nil;
	XCTAssertNil([self.api captureFilter:&gamma forTemplate:exportedReference atTime:kCMTimeZero options:FxGripFCPXMLCaptureDefault]);
	XCTAssertEqualObjects([gamma paramNamed:@"Tint"].value, @"1 0.5 0");
	self.effect.isGammaColorParameters = NO;

	// The FxPlug form stays the default: components as held, with alpha, and a nested archive.
	FxGripFCPXMLDocument *plain = nil;
	XCTAssertNil([self.api captureDocument:&plain atTime:kCMTimeZero options:FxGripFCPXMLCaptureCustomValues]);
	XCTAssertEqualObjects(plain.resources.effects.firstObject.fxPlugUUID, kFCPXMLTestPluginUUID);
	FxGripFCPXMLFilter *plainFilter = [plain elementsNamed:@"filter-video"].firstObject;
	XCTAssertEqualObjects([plainFilter paramNamed:@"Amount"].key, @"1");
	XCTAssertEqualObjects([plainFilter paramNamed:@"Tint"].value, @"1 0.5 0 0.8");
	XCTAssertNotNil([[plainFilter paramNamed:@"Workflow"] subparamNamed:FxGripFCPXMLValueArchiveParamName]);
	XCTAssertNil([plainFilter paramNamed:@"Workflow"].value);
	XCTAssertEqualObjects(plainFilter.filterName, @"Grip Glow");
}

/*! @abstract A captured color keyframe is in the capture's form too. */
- (void)testCaptureKeyframesInFinalCutProsForm
{
	[self useExportedPlugInDeclaringTemplates:self.templateDeclaration];
	self.keyframes.channelsByParameter[@2] = @4;
	self.keyframes.timesByParameter[@2] = @[[NSValue valueWithCMTime:CMTimeMake(2, 1)]];
	self.retrieval.valuesByParameterAndTime[@"2@2/1"] = @[@0.25, @0.25, @1, @1];
	FxGripFCPXMLFilter *filter = nil;
	XCTAssertNil([self.api captureFilter:&filter forTemplate:self.api.templateReferences.firstObject atTime:kCMTimeZero
								 options:FxGripFCPXMLCaptureKeyframes]);
	FxGripFCPXMLKeyframe *keyframe = [filter paramNamed:@"Tint"].keyframeAnimation.keyframes.firstObject;
	XCTAssertNotNil(keyframe);
	NSArray<NSNumber *> *components = [FxGripFCPXMLValue numbersForString:keyframe.value];
	XCTAssertEqual(components.count, (NSUInteger)3);
	XCTAssertEqualWithAccuracy(components[0].doubleValue, 0.537099, 5e-7);
	XCTAssertEqualObjects(components[2], @1);

	// Applied, the keyframe returns to the value the plug-in held.
	XCTAssertNil([self.api applyFilter:filter atTime:kCMTimeZero options:FxGripFCPXMLApplyDefault]);
	NSDictionary *keyframeValues = self.presets.applies.lastObject[@"values"];
	XCTAssertEqualWithAccuracy([keyframeValues[@"2"][kFxParameterProperty_Red] doubleValue], 0.25, 1e-12);
	XCTAssertNil(keyframeValues[@"2"][kFxParameterProperty_Alpha]);
}

/*! @abstract A capture in Final Cut Pro's form needs a template with a key prefix. */
- (void)testCaptureForATemplateNeedsAKeyPrefix
{
	[self useExportedPlugInDeclaringTemplates:kFCPXMLTestTemplateUID];
	FxGripFCPXMLTemplateReference *withoutPrefix = self.api.templateReferences.firstObject;
	XCTAssertNotNil(withoutPrefix);
	FxGripFCPXMLFilter *filter = [self filterWithParams:@[]];
	XCTAssertEqual([self.api captureFilter:&filter forTemplate:withoutPrefix atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertNil(filter);
	FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] init];
	XCTAssertEqual([self.api captureDocument:&document forTemplate:withoutPrefix atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertNil(document);
	NSError *error = [self.api captureDocument:&document forTemplate:nil atTime:kCMTimeZero options:0];
	XCTAssertEqual(error.code, kFxGripError_FCPXML, @"no declared template carries a key prefix");
	XCTAssertTrue([error.localizedDescription containsString:@"key prefix"]);
	[self useExportedPlugInDeclaringTemplates:nil];
	XCTAssertEqual([self.api captureDocument:&document forTemplate:nil atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);

	FxGripFCPXMLTemplateReference *template = [FxGripFCPXMLTemplateReference referenceWithPropertyListEntry:self.templateDeclaration];
	XCTAssertEqual([self.api captureFilter:(FxGripFCPXMLFilter * __strong _Nullable * _Nonnull)NULL forTemplate:template atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	XCTAssertEqual([self.api captureDocument:(FxGripFCPXMLDocument * __strong _Nullable * _Nonnull)NULL forTemplate:template atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML);
	self.manager.paramSetAPIv5 = nil;
	XCTAssertEqual([self.api captureDocument:&document forTemplate:template atTime:kCMTimeZero options:0].code, kFxGripError_FCPXML, @"the capture's own error passes through");
	XCTAssertNil(document);
}

/*! @abstract A preset from a Final Cut Pro export keys its values by the parameter IDs in the key paths. */
- (void)testPresetFromAnExportedFilter
{
	[self useExportedPlugInDeclaringTemplates:self.templateDeclaration];
	FxGripFCPXMLDocument *document = self.exportedTemplateDocument;
	FxGripFCPXMLFilter *filter = [document elementsNamed:@"filter-video"].firstObject;

	// Without a host: values by shape, in the form the document is in.
	FxGripPreset *preset = [FxGripPreset presetWithFCPXMLFilter:filter];
	XCTAssertEqualObjects(preset.parameterValues[@"1"], @1);
	XCTAssertEqualWithAccuracy([preset.parameterValues[@"2"][kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	XCTAssertNil(preset.parameterValues[@"2"][kFxParameterProperty_Alpha]);
	XCTAssertNil(preset.parameterValues[@"3"], @"Mix carries keyframes and no initial value");
	XCTAssertNil(preset.parameterValues[@"9995"], @"the instance data is a class of its own");
	XCTAssertEqualObjects(preset.name, @"WorkflowProbe Tint");
	XCTAssertNil(preset.pluginUuid, @"a template uid names no plug-in");
	XCTAssertEqualObjects(preset.pluginLocalizedName, @"WorkflowProbe Tint");

	// Through the API: the plug-in's identity, parameter types, and custom value classes.
	FxGripPreset *typed = [self.api presetFromFilter:filter label:@"From Final Cut Pro"];
	XCTAssertEqualObjects(typed.pluginUuid, kFCPXMLTestPluginUUID);
	XCTAssertEqualObjects(typed.name, @"From Final Cut Pro");
	XCTAssertEqualObjects(typed.parameterValues[@"1"], @1);
	XCTAssertEqualWithAccuracy([typed.parameterValues[@"2"][kFxParameterProperty_Green] doubleValue], 0.25, 1e-6);
	XCTAssertTrue([typed.parameterValues[@"100"] isKindOfClass:FxGripDictionary.class]);
	XCTAssertNil(typed.parameterValues[@"9995"]);
	XCTAssertEqual(typed.parameterValues.count, (NSUInteger)3);

	self.effect.isGammaColorParameters = YES;
	FxGripPreset *gamma = [self.api presetFromFilter:filter label:nil];
	XCTAssertEqualObjects(gamma.parameterValues[@"2"][kFxParameterProperty_Green], @0.537099);
	XCTAssertEqualObjects(gamma.name, @"WorkflowProbe Tint");
}

@end
