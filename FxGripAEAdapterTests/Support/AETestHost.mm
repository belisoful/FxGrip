// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "AETestHost.h"

#import <objc/runtime.h>

#include <algorithm>
#include <cmath>

NSString *const kFloat = @"float";

@implementation AETestParameter

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_keys = [NSMutableDictionary dictionary];
		_value = @[];
	}
	return self;
}

- (NSArray *)valueAtTime:(CMTime)time
{
	if (self.keys.count == 0 || !CMTIME_IS_NUMERIC(time)) {
		return self.value;
	}
	NSArray<NSValue *> *times = [self.keys.allKeys sortedArrayUsingComparator:^(NSValue *a, NSValue *b) { return (NSComparisonResult)CMTimeCompare(a.CMTimeValue, b.CMTimeValue); }];
	NSValue *before = times.firstObject;
	NSValue *after = times.lastObject;
	for (NSValue *key in times) {
		if (CMTimeCompare(key.CMTimeValue, time) <= 0) {
			before = key;
		}
	}
	for (NSValue *key in times.reverseObjectEnumerator) {
		if (CMTimeCompare(key.CMTimeValue, time) >= 0) {
			after = key;
		}
	}
	NSArray *from = self.keys[before];
	NSArray *to = self.keys[after];
	const double length = CMTimeGetSeconds(CMTimeSubtract(after.CMTimeValue, before.CMTimeValue));
	const double weight = length > 0 ? CMTimeGetSeconds(CMTimeSubtract(time, before.CMTimeValue)) / length : 0;
	NSMutableArray *out = [NSMutableArray array];
	for (NSUInteger i = 0; i < from.count; ++i) {
		if ([from[i] isKindOfClass:NSNumber.class]) {
			[out addObject:@([from[i] doubleValue] * (1 - weight) + [to[i] doubleValue] * weight)];
		} else {
			[out addObject:[from[i] respondsToSelector:@selector(interpolateBetween:withWeight:)] ? [from[i] interpolateBetween:to[i] withWeight:(float)weight] : from[i]];
		}
	}
	return out;
}

@end

@interface AETestHost () <FxParameterCreationAPI_v5, FxParameterRetrievalAPI_v6, FxParameterSettingAPI_v5, FxDynamicParameterAPI_v3, FxKeyframeAPI_v3, FxTimingAPI_v4, FxPathAPI_v3, FxUndoAPI, FxCommandAPI_v2,
	FxCustomParameterActionAPI_v4, FxOnScreenControlAPI_v4, FxLightingAPI_v3, Fx3DAPI_v5, FxRemoteWindowAPI, FxRemoteWindowAPI_v2, FxRemoteWindowAPI_v3>
@end

/*! The bundle of a plug-in states dynamic registration in its Info.plist. The test runner's has none. */
static void AETestStateRegistration(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		Class info = object_getClass(FxGripPluginInfo.class);
		method_setImplementation(class_getInstanceMethod(info, @selector(isDynamicRegistration)), imp_implementationWithBlock(^BOOL(id) { return YES; }));
		method_setImplementation(class_getInstanceMethod(info, @selector(dynamicRegistrationPrincipalClass)), imp_implementationWithBlock(^NSString *(id) { return @"FxGripDynamicRegistrar"; }));
	});
}

@implementation AETestHost
{
	BOOL _isAdding;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		AETestStateRegistration();
		_parameters = [NSMutableDictionary dictionary];
		_order = [NSMutableArray array];
		_wells = [NSMutableDictionary dictionary];
		_frameDuration = CMTimeMake(1, 30);
		_start = CMTimeMake(3600, 1);
		_duration = CMTimeMake(10, 1);
		_now = _start;
		_playhead = kCMTimeInvalid;
		_viewerScale = 1;
		_viewerImageSize = CGSizeMake(16, 8);
		_imageSize = CGSizeMake(16, 8);
		_wellSize = CGSizeMake(8, 4);
		_scale = 1;
		_quality = kFxQuality_HIGH;
		_bitsPerChannel = 32;
	}
	return self;
}

#pragma mark Effects

+ (NSDictionary *)registrationOfEffect:(NSString *)name
{
	AETestStateRegistration();
	for (NSDictionary *plugin in FxGripPluginInfo.plugIns) {
		Class made = NSClassFromString(plugin[kProPlugPlugIn_ClassNameProperty]);
		if ([NSStringFromClass(made) hasPrefix:@"FxGripAE_"] && [plugin[kProPlugPlugIn_DisplayNameProperty] isEqual:name]) {
			return plugin;
		}
	}
	return @{};
}

+ (Class)classOfEffect:(NSString *)name
{
	return NSClassFromString([self registrationOfEffect:name][kProPlugPlugIn_ClassNameProperty] ?: @"");
}

- (FxGripTileableEffect *)makeEffect:(NSString *)name
{
	Class made = [AETestHost classOfEffect:name];
	_isAdding = YES;
	FxGripTileableEffect *effect = [[made alloc] initWithAPIManager:self];
	NSAssert(effect != nil, @"The effect %@ is not made", name);
	self.effect = effect;
	return effect;
}

/*! Motion offers no parameter setting API until pluginInstanceAddedToDocument returns. */
- (void)announceDocumentTo:(FxGripTileableEffect *)effect
{
	@autoreleasepool {
		[effect pluginInstanceAddedToDocument];
	}
	_isAdding = NO;
	// A run loop that finds a due timer returns before it serves the main queue, so each pass waits for a block of its
	// own. Later passes run what the blocks before them put on the queue.
	const CFAbsoluteTime limit = CFAbsoluteTimeGetCurrent() + 5;
	for (NSUInteger pass = 0; pass < 3; pass++) {
		__block BOOL isReached = NO;
		dispatch_async(dispatch_get_main_queue(), ^{
			isReached = YES;
		});
		while (!isReached && CFAbsoluteTimeGetCurrent() < limit) {
			CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
		}
	}
}

- (FxGripTileableEffect *)addEffect:(NSString *)name
{
	FxGripTileableEffect *effect = [self makeEffect:name];
	NSError *error = nil;
	if (![effect addParametersWithError:&error] || ![effect finishInitialSetup:&error]) {
		self.lastError = error;
		return effect;
	}
	[self announceDocumentTo:effect];
	return effect;
}

- (FxGripTileableEffect *)openEffect:(NSString *)name
{
	NSDictionary<NSNumber *, AETestParameter *> *saved = [self.parameters copy];
	[self.parameters removeAllObjects];
	[self.order removeAllObjects];
	FxGripTileableEffect *effect = [self makeEffect:name];
	NSError *error = nil;
	[effect addParametersWithError:&error];
	for (NSNumber *identifier in saved) {
		AETestParameter *parameter = self.parameters[identifier];
		parameter.flags = saved[identifier].flags;
		parameter.value = saved[identifier].value;
		[parameter.keys setDictionary:saved[identifier].keys];
	}
	[effect finishInitialSetup:&error];
	[self announceDocumentTo:effect];
	return effect;
}

- (AETestHost *)copyOfProject
{
	AETestHost *copy = [[AETestHost alloc] init];
	copy.painter = self.painter;
	copy.imageSize = self.imageSize;
	for (NSNumber *identifier in self.parameters) {
		AETestParameter *parameter = self.parameters[identifier];
		AETestParameter *other = [[AETestParameter alloc] init];
		other.identifier = parameter.identifier;
		other.type = parameter.type;
		other.name = parameter.name;
		other.flags = parameter.flags;
		other.configuration = parameter.configuration;
		other.entries = parameter.entries;
		other.value = parameter.value;
		[other.keys setDictionary:parameter.keys];
		copy.parameters[identifier] = other;
	}
	return copy;
}

- (AETestParameter *)objectAtIndexedSubscript:(NSUInteger)identifier
{
	return self.parameters[@(identifier)];
}

- (CMTime)timeOfFrame:(NSInteger)frame
{
	const CMTime time = CMTimeAdd(self.start, CMTimeMultiply(self.frameDuration, (int32_t)frame));
	return self.timescale > 0 ? CMTimeConvertScale(time, self.timescale, kCMTimeRoundingMethod_Default) : time;
}

- (id)apiForProtocol:(Protocol *)protocol
{
	if (_isAdding && !self.takesValuesEarly && protocol_isEqual(protocol, @protocol(FxParameterSettingAPI_v5))) {
		return nil;
	}
	if (_isAdding && self.takesValuesEarly && protocol_isEqual(protocol, @protocol(FxDynamicParameterAPI_v3))) {
		return nil;
	}
	if ((protocol_isEqual(protocol, @protocol(FxLightingAPI_v3)) || protocol_isEqual(protocol, @protocol(Fx3DAPI_v5))) && self.lights == nil) {
		return nil;
	}
	const bool isLaterWindow = protocol_isEqual(protocol, @protocol(FxRemoteWindowAPI_v2)) || protocol_isEqual(protocol, @protocol(FxRemoteWindowAPI_v3));
	if ((self.withoutWindows && (isLaterWindow || protocol_isEqual(protocol, @protocol(FxRemoteWindowAPI)))) || (self.onlyFixedWindows && isLaterWindow)) {
		return nil;
	}
	return [self conformsToProtocol:protocol] ? self : nil;
}

#pragma mark Creation

- (BOOL)add:(NSString *)type name:(NSString *)name id:(UInt32)identifier flags:(FxParameterFlags)flags value:(NSArray *)value with:(NSDictionary *)configuration
{
	// FxPlug gives the end of a group the ID 9998, and refuses a parameter of the same ID after it.
	const BOOL isGroupEnd = identifier == 9998 && [self.order containsObject:@0];
	if (self.parameters[@(identifier)] != nil || identifier < 1 || identifier > 9998 || isGroupEnd) {
		return NO;
	}
	AETestParameter *parameter = [[AETestParameter alloc] init];
	parameter.identifier = identifier;
	parameter.type = type;
	parameter.name = name;
	parameter.flags = flags;
	parameter.value = value;
	parameter.configuration = configuration;
	parameter.entries = configuration[@"entries"];
	self.parameters[@(identifier)] = parameter;
	[self.order addObject:@(identifier)];
	return YES;
}

- (BOOL)addFloatSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(double)defaultValue parameterMin:(double)min parameterMax:(double)max sliderMin:(double)sliderMin sliderMax:(double)sliderMax delta:(double)sliderDelta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:kFloat name:name id:parameterID flags:flags value:@[ @(defaultValue) ] with:@{@"min" : @(min), @"max" : @(max), @"sliderMin" : @(sliderMin), @"sliderMax" : @(sliderMax), @"delta" : @(sliderDelta)}];
}

- (BOOL)addPercentSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(double)defaultValue parameterMin:(double)min parameterMax:(double)max sliderMin:(double)sliderMin sliderMax:(double)sliderMax delta:(double)sliderDelta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:@"percent" name:name id:parameterID flags:flags value:@[ @(defaultValue) ] with:@{@"min" : @(min), @"max" : @(max), @"sliderMin" : @(sliderMin), @"sliderMax" : @(sliderMax), @"delta" : @(sliderDelta)}];
}

- (BOOL)addIntSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(int)defaultValue parameterMin:(int)min parameterMax:(int)max sliderMin:(int)sliderMin sliderMax:(int)sliderMax delta:(int)sliderDelta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:@"int" name:name id:parameterID flags:flags value:@[ @(defaultValue) ] with:@{@"min" : @(min), @"max" : @(max), @"sliderMin" : @(sliderMin), @"sliderMax" : @(sliderMax), @"delta" : @(sliderDelta)}];
}

- (BOOL)addToggleButtonWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(BOOL)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"toggle" name:name id:parameterID flags:flags value:@[ @(defaultValue) ] with:@{}];
}

- (BOOL)addAngleSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultDegrees:(double)defaultDegrees parameterMinDegrees:(double)minDegrees parameterMaxDegrees:(double)maxDegrees parameterFlags:(FxParameterFlags)flags
{
	// Kept in degrees, as the host takes it. A read gives radians.
	return [self add:@"angle" name:name id:parameterID flags:flags value:@[ @(defaultDegrees) ] with:@{@"min" : @(minDegrees), @"max" : @(maxDegrees)}];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultRed:(double)red defaultGreen:(double)green defaultBlue:(double)blue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"color" name:name id:parameterID flags:flags value:@[ @(red), @(green), @(blue) ] with:@{}];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultRed:(double)red defaultGreen:(double)green defaultBlue:(double)blue defaultAlpha:(double)alpha parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"color" name:name id:parameterID flags:flags value:@[ @(red), @(green), @(blue), @(alpha) ] with:@{}];
}

- (BOOL)addPointParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultX:(double)defaultX defaultY:(double)defaultY parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"point" name:name id:parameterID flags:flags value:@[ @(defaultX), @(defaultY) ] with:@{}];
}

- (BOOL)addPopupMenuWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(UInt32)defaultValue menuEntries:(NSArray *)entries parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"popup" name:name id:parameterID flags:flags value:@[ @(defaultValue) ] with:@{@"entries" : entries}];
}

- (BOOL)addImageReferenceWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"image" name:name id:parameterID flags:flags value:@[] with:@{}];
}

- (BOOL)addCustomParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(NSObject<NSSecureCoding, NSCopying> *)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"custom" name:name id:parameterID flags:flags value:defaultValue == nil ? @[] : @[ defaultValue ] with:@{}];
}

- (BOOL)startParameterSubGroup:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"group" name:name id:parameterID flags:flags value:@[] with:@{}];
}

- (BOOL)endParameterSubGroup
{
	[self.order addObject:@0];
	return YES;
}

- (BOOL)addStringParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(NSString *)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"string" name:name id:parameterID flags:flags value:@[ defaultValue ] with:@{}];
}

- (BOOL)addPathPickerWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"path" name:name id:parameterID flags:flags value:@[] with:@{}];
}

- (BOOL)addPushButtonWithName:(NSString *)name parameterID:(UInt32)parameterID selector:(SEL)selector parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"button" name:name id:parameterID flags:flags value:@[] with:@{@"selector" : NSStringFromSelector(selector)}];
}

- (BOOL)addHelpButtonWithName:(NSString *)name parameterID:(UInt32)parameterID selector:(SEL)selector parameterFlags:(FxParameterFlags)flags
{
	return NO;
}

- (BOOL)addFontMenuWithName:(NSString *)name parameterID:(UInt32)parameterID fontName:(NSString *)fontName parameterFlags:(FxParameterFlags)flags
{
	return NO;
}

- (BOOL)addHistogramWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return NO;
}

- (BOOL)addGradientWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return NO;
}

#pragma mark Retrieval

- (NSArray *)read:(UInt32)identifier types:(NSArray<NSString *> *)types at:(CMTime)time
{
	AETestParameter *parameter = self.parameters[@(identifier)];
	return [types containsObject:parameter.type ?: @""] ? [parameter valueAtTime:time] : nil;
}

- (BOOL)getFloatValue:(double *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ kFloat, @"percent", @"angle" ] at:time];
	*value = [read.firstObject doubleValue] * ([self.parameters[@(parameterID)].type isEqual:@"angle"] ? M_PI / 180 : 1);
	return read != nil;
}

- (BOOL)getIntValue:(int *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ @"int", @"popup" ] at:time];
	*value = (int)std::lround([read.firstObject doubleValue]);
	return read != nil;
}

- (BOOL)getBoolValue:(BOOL *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ @"toggle" ] at:time];
	*value = [read.firstObject boolValue];
	return read != nil;
}

- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ @"color" ] at:time];
	*red = [read[0] doubleValue];
	*green = [read[1] doubleValue];
	*blue = [read[2] doubleValue];
	return read != nil;
}

- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue alphaValue:(double *)alpha fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*alpha = 1;
	return [self getRedValue:red greenValue:green blueValue:blue fromParameter:parameterID atTime:time];
}

- (BOOL)getXValue:(double *)x YValue:(double *)y fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ @"point" ] at:time];
	*x = [read[0] doubleValue];
	*y = [read[1] doubleValue];
	return read != nil;
}

- (BOOL)getParameterFlags:(FxParameterFlags *)flags fromParameter:(UInt32)parameterID
{
	AETestParameter *parameter = self.parameters[@(parameterID)];
	*flags = parameter.flags;
	return parameter != nil;
}

- (BOOL)getStringParameterValue:(NSString **)string fromParameter:(UInt32)parameterID
{
	return NO;
}

- (BOOL)getCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> **)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray *read = [self read:parameterID types:@[ @"custom" ] at:time];
	*value = read.firstObject;
	return read != nil;
}

- (BOOL)getPathID:(FxPathID *)pathID fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*pathID = self.pathPoints == nil ? NULL : (__bridge FxPathID)self;
	return [self.parameters[@(parameterID)].type isEqual:@"path"];
}

- (BOOL)getFontName:(NSString **)fontName fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

- (BOOL)getHistogramBlackIn:(double *)blackIn BlackOut:(double *)blackOut WhiteIn:(double *)whiteIn WhiteOut:(double *)whiteOut Gamma:(double *)gamma forChannel:(FxHistogramChannel)channel fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

- (BOOL)getGradientSamples:(void *)samples numSamples:(NSUInteger)numSamples depth:(FxDepth)sampleDepth fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

#pragma mark Setting

- (BOOL)write:(NSArray *)value to:(UInt32)identifier types:(NSArray<NSString *> *)types at:(CMTime)time
{
	AETestParameter *parameter = self.parameters[@(identifier)];
	if (![types containsObject:parameter.type ?: @""]) {
		return NO;
	}
	if (parameter.keys.count > 0) {
		parameter.keys[[NSValue valueWithCMTime:time]] = value;
	} else {
		parameter.value = value;
	}
	if (self.reportsWrites && identifier != 9998) {
		NSError *error = nil;
		[self.effect parameterChanged:identifier atTime:time error:&error];
	}
	return YES;
}

- (BOOL)setFloatValue:(double)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self write:@[ @(value) ] to:parameterID types:@[ kFloat, @"percent", @"angle" ] at:time];
}

- (BOOL)setIntValue:(int)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self write:@[ @(value) ] to:parameterID types:@[ @"int", @"popup" ] at:time];
}

- (BOOL)setBoolValue:(BOOL)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self write:@[ @(value) ] to:parameterID types:@[ @"toggle" ] at:time];
}

- (BOOL)setRedValue:(double)red greenValue:(double)green blueValue:(double)blue toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self write:@[ @(red), @(green), @(blue) ] to:parameterID types:@[ @"color" ] at:time];
}

- (BOOL)setRedValue:(double)red greenValue:(double)green blueValue:(double)blue alphaValue:(double)alpha toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self setRedValue:red greenValue:green blueValue:blue toParameter:parameterID atTime:time];
}

- (BOOL)setXValue:(double)x YValue:(double)y toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self write:@[ @(x), @(y) ] to:parameterID types:@[ @"point" ] at:time];
}

- (BOOL)setParameterFlags:(FxParameterFlags)flags toParameter:(UInt32)parameterID
{
	self.parameters[@(parameterID)].flags = flags;
	return self.parameters[@(parameterID)] != nil;
}

- (BOOL)setStringParameterValue:(NSString *)string toParameter:(UInt32)parameterID
{
	return NO;
}

- (BOOL)setCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> *)value toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	// The host archives a custom value, and reads it with the classes the plug-in names.
	NSError *error = nil;
	NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:&error];
	id read = [NSKeyedUnarchiver unarchivedObjectOfClasses:[self.effect classesForCustomParameterID:parameterID] fromData:archive error:&error];
	if (read == nil) {
		self.lastError = error;
		return NO;
	}
	return [self write:@[ read ] to:parameterID types:@[ @"custom" ] at:time];
}

- (BOOL)setPathID:(FxPathID)pathID toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

- (BOOL)setHistogramBlackIn:(double)blackIn blackOut:(double)blackOut whiteIn:(double)whiteIn whiteOut:(double)whiteOut gamma:(double)gamma forChannel:(FxHistogramChannel)channel fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

#pragma mark Dynamic parameters

- (NSError *)refusal
{
	return [NSError errorWithDomain:@"AETestHost" code:1 userInfo:nil];
}

- (UInt32)parameterCount
{
	return (UInt32)self.parameters.count;
}

- (UInt32)parameterIDAtIndex:(UInt32)index
{
	return [self.parameters.allKeys sortedArrayUsingSelector:@selector(compare:)][index].unsignedIntValue;
}

- (NSError *)removeParameter:(UInt32)parameterID
{
	return [self refusal];
}

- (NSError *)parameter:(UInt32)parameterID name:(NSString **)parameterName
{
	*parameterName = self.parameters[@(parameterID)].name;
	return self.parameters[@(parameterID)] != nil ? nil : [self refusal];
}

- (NSError *)setParameter:(UInt32)parameterID name:(NSString *)newName
{
	self.parameters[@(parameterID)].name = newName;
	return self.parameters[@(parameterID)] != nil ? nil : [self refusal];
}

- (NSError *)parameter:(UInt32)parameterID floatMinimum:(double *)min maximum:(double *)max sliderMinimum:(double *)sliderMin sliderMaximum:(double *)sliderMax
{
	return [self refusal];
}

- (NSError *)setParameter:(UInt32)parameterID floatMinimum:(double)min maximum:(double)max sliderMinimum:(double)sliderMin sliderMaximum:(double)sliderMax
{
	return [self refusal];
}

- (NSError *)parameter:(UInt32)parameterID intMinimum:(int *)min maximum:(int *)max sliderMinimum:(int *)sliderMin sliderMaximum:(int *)sliderMax
{
	return [self refusal];
}

- (NSError *)setParameter:(UInt32)parameterID intMinimum:(int)min maximum:(int)max sliderMinimum:(int)sliderMin sliderMaximum:(int)sliderMax
{
	return [self refusal];
}

- (NSError *)setPopupMenuParameter:(UInt32)parameterID entries:(NSArray *)newEntries defaultValue:(UInt32)defaultIndex
{
	AETestParameter *parameter = self.parameters[@(parameterID)];
	if (![parameter.type isEqual:@"popup"] || defaultIndex >= newEntries.count) {
		return [self refusal];
	}
	parameter.entries = newEntries;
	return nil;
}

- (BOOL)setAsDefaultsAtTime:(CMTime)time withError:(NSError **)error
{
	return NO;
}

#pragma mark Keyframes

- (NSArray<NSValue *> *)keyTimesOf:(NSUInteger)identifier
{
	return [self.parameters[@(identifier)].keys.allKeys sortedArrayUsingComparator:^(NSValue *a, NSValue *b) { return (NSComparisonResult)CMTimeCompare(a.CMTimeValue, b.CMTimeValue); }];
}

- (NSError *)channelCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID
{
	AETestParameter *parameter = self.parameters[@(parameterID)];
	*count = parameter.value.count;
	return parameter != nil ? nil : [self refusal];
}

- (NSError *)keyframeCount:(NSUInteger *)count forParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	*count = self.parameters[@(parameterID)].keys.count;
	return nil;
}

- (NSError *)keyframe:(FxKeyframe *)keyframe forParameter:(NSUInteger)parameterID channel:(NSUInteger)channelIndex andIndex:(NSUInteger)keyframeIndex
{
	NSArray<NSValue *> *times = [self keyTimesOf:parameterID];
	if (keyframeIndex >= times.count) {
		return [self refusal];
	}
	keyframe->time = times[keyframeIndex].CMTimeValue;
	return nil;
}

- (NSError *)setKeyframeIndex:(NSUInteger)keyframeIndex withKeyframe:(const FxKeyframe *)keyframe forParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	return [self refusal];
}

- (NSError *)addKeyframe:(const FxKeyframe *)keyframe toParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	AETestParameter *parameter = self.parameters[@(parameterID)];
	if (channelIndex + 1 == parameter.value.count || parameter.keys[[NSValue valueWithCMTime:keyframe->time]] == nil) {
		NSArray *value = [parameter valueAtTime:keyframe->time];
		parameter.keys[[NSValue valueWithCMTime:keyframe->time]] = value;
	}
	return nil;
}

- (NSError *)removeKeyframeAtIndex:(NSUInteger)keyframeIndex fromParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	NSArray<NSValue *> *times = [self keyTimesOf:parameterID];
	if (keyframeIndex >= times.count) {
		return [self refusal];
	}
	[self.parameters[@(parameterID)].keys removeObjectForKey:times[keyframeIndex]];
	return nil;
}

- (NSError *)removeAllKeyframesForParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	[self.parameters[@(parameterID)].keys removeAllObjects];
	return nil;
}

- (NSError *)parameter:(NSUInteger)parameterID channel:(NSUInteger)channelIndex hasKeyframe:(BOOL *)hasKeyframe atTime:(CMTime)time
{
	*hasKeyframe = NO;
	for (NSValue *key in self.parameters[@(parameterID)].keys) {
		*hasKeyframe = *hasKeyframe || CMTimeCompare(key.CMTimeValue, time) == 0;
	}
	return nil;
}

- (NSError *)keyframe:(FxKeyframe *)keyframe atOrBeforeTime:(CMTime)time fromParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	return [self refusal];
}

- (NSError *)keyframe:(FxKeyframe *)keyframe atOrAfterTime:(CMTime)time fromParameter:(NSUInteger)parameterID andChannel:(NSUInteger)channelIndex
{
	return [self refusal];
}

#pragma mark Timing, undo, commands

- (void)frameDuration:(CMTime *)duration
{
	*duration = self.frameDuration;
}

- (void)sampleDuration:(CMTime *)duration
{
	*duration = self.frameDuration;
}

- (void)startTimeForEffect:(CMTime *)startTime
{
	*startTime = self.start;
}

- (void)durationTimeForEffect:(CMTime *)duration
{
	*duration = self.duration;
}

- (void)startTimeOfInputToFilter:(CMTime *)startTime
{
	*startTime = self.start;
}

- (void)durationTimeOfInputToFilter:(CMTime *)duration
{
	*duration = self.duration;
}

- (void)startTime:(CMTime *)startTime ofImageParameter:(UInt32)parameterID
{
	*startTime = self.start;
}

- (void)durationTime:(CMTime *)duration ofImageParameter:(UInt32)parameterID
{
	*duration = self.duration;
}

- (void)inPointTimeOfTimelineForEffect:(CMTime *)inPoint
{
	*inPoint = self.start;
}

- (void)outPointTimeOfTimelineForEffect:(CMTime *)outPoint
{
	*outPoint = CMTimeAdd(self.start, self.duration);
}

- (void)timelineTime:(CMTime *)timelineTime fromInputTime:(CMTime)time
{
	*timelineTime = time;
}

- (void)timelineTime:(CMTime *)timelineTime fromImageTime:(CMTime)time forParameterID:(UInt32)parameterID
{
	*timelineTime = time;
}

- (void)inputTime:(CMTime *)inputTime fromTimelineTime:(CMTime)time
{
	*inputTime = time;
}

- (void)imageTime:(CMTime *)imageTime forParameterID:(UInt32)parameterID fromTimelineTime:(CMTime)time
{
	*imageTime = time;
}

- (FxFieldOrder)fieldOrderForInputToFilter:(id<FxTileableEffect>)filter
{
	return kFxFieldOrder_PROGRESSIVE;
}

- (NSUInteger)timelineFpsNumeratorForEffect:(id<FxTileableEffect>)effect
{
	return (NSUInteger)self.frameDuration.timescale;
}

- (NSUInteger)timelineFpsDenominatorForEffect:(id<FxTileableEffect>)effect
{
	return (NSUInteger)self.frameDuration.value;
}

- (BOOL)startUndoGroup:(NSString *)name
{
	return YES;
}

- (BOOL)endUndoGroup
{
	return YES;
}

- (BOOL)performCommand:(FxCommand)command error:(NSError **)error
{
	return NO;
}

- (BOOL)movePlayheadToTime:(CMTime)playheadTime error:(NSError **)error
{
	self.playhead = playheadTime;
	return YES;
}

- (void)startAction:(id)sender
{
}

- (void)endAction:(id)sender
{
}

- (CMTime)currentTime
{
	return self.now;
}

#pragma mark Paths

- (NSUInteger)numberOfPathsAtTime:(CMTime)time
{
	return self.pathPoints == nil ? 0 : 1;
}

- (BOOL)pathID:(FxPathID *)pathID forIndex:(NSUInteger)index error:(NSError **)err
{
	return NO;
}

- (BOOL)name:(NSString **)name ofPath:(FxPathID)pathID error:(NSError **)error
{
	return NO;
}

- (BOOL)isPath:(FxPathID)pathID open:(BOOL *)isOpen atTime:(CMTime)time error:(NSError **)err
{
	*isOpen = NO;
	return YES;
}

- (BOOL)isPath:(FxPathID)pathID inverted:(BOOL *)isInverted atTime:(CMTime)time error:(NSError **)err
{
	*isInverted = NO;
	return YES;
}

- (BOOL)style:(FxPathStyle *)style ofPath:(FxPathID)pathID error:(NSError **)err
{
	return NO;
}

- (BOOL)length:(double *)length ofPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	return NO;
}

- (BOOL)length:(double *)length ofSegment:(NSUInteger)segmentIndex ofPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	return NO;
}

- (BOOL)numberOfVertices:(NSUInteger *)numVertices inPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	*numVertices = self.pathPoints.count;
	return YES;
}

- (BOOL)vertex:(FxVertex *)vertex atIndex:(NSUInteger)index ofPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	*vertex = (FxVertex){};
	vertex->location = self.pathPoints[index].pointValue;
	vertex->interpStyle = kFxPathStyle_Linear;
	return YES;
}

- (BOOL)point:(FxPoint2D *)point atPercentageOfDistance:(double)percentDist alongPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	return NO;
}

- (BOOL)point:(FxPoint2D *)point atPercentageOfParameter:(double)percentParameter alongPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)err
{
	return NO;
}

- (BOOL)blendMode:(FxPathBlendMode *)blendMode ofPath:(FxPathID)pathID error:(NSError **)err
{
	return NO;
}

- (BOOL)setPath:(FxPathID)pathID toColor:(FxPathColor)newColor error:(NSError **)err
{
	return NO;
}

- (BOOL)pathGeometryInfo:(FxPathGeometryInfo *)info forPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)error
{
	return NO;
}

#pragma mark Scene

- (NSUInteger)numberOfLightsAtTime:(CMTime)time
{
	return self.lights.count;
}

- (BOOL)lightInfo:(FxLight *)light forLight:(NSUInteger)lightIndex atTime:(CMTime)time error:(NSError **)error
{
	light->lightType = kFxLightType_Spot;
	light->color = self.lights[lightIndex];
	light->intensity = 0.5F;
	light->spotCutoff = (float)M_PI_4 / 2;
	light->spotPenumbraCutoff = (float)M_PI_4 / 2;
	light->position = (FxPoint3D){1, 2, 30};
	light->direction = (FxPoint3D){0, 0, -1};
	return YES;
}

- (double)focalLengthAtTime:(CMTime)time error:(NSError **)error
{
	return 50;
}

- (FxMatrix44 *)layerMatrixAtTime:(CMTime)time error:(NSError **)error
{
	return [FxMatrix44 stubMatrixWithScale:1];
}

- (FxMatrix44 *)viewMatrixAtTime:(CMTime)time error:(NSError **)error
{
	// The camera is 100 units in front of the project and looks at it.
	Matrix44Data matrix = {{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, -100}, {0, 0, 0, 1}};
	return [[FxMatrix44 alloc] initWithMatrix44Data:matrix];
}

- (FxMatrix44 *)metalProjectionMatrixAtTime:(CMTime)time error:(NSError **)error
{
	return [FxMatrix44 stubMatrixWithScale:1];
}

- (BOOL)frustumLeft:(double *)left right:(double *)right bottom:(double *)bottom top:(double *)top near:(double *)near far:(double *)far atTime:(CMTime)time error:(NSError **)error
{
	*left = -1;
	*right = 1;
	*bottom = -0.5;
	*top = 0.5;
	*near = 10;
	*far = 1000;
	return YES;
}

#pragma mark Windows

- (void)remoteWindowOfSize:(CGSize)size reply:(void (^)(NSView *, NSError *))reply
{
	[self remoteWindowWithMinimumSize:size maximumSize:CGSizeZero reply:reply];
}

- (void)remoteWindowWithMinimumSize:(CGSize)minimum maximumSize:(CGSize)maximum reply:(void (^)(NSView *, NSError *))reply
{
	self.largestWindow = maximum;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		__block NSView *parent = nil;
		dispatch_sync(dispatch_get_main_queue(), ^{
			if (!self.refusesWindows && self.window == nil) {
				// The parent view of Final Cut Pro is larger than the request.
				self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, minimum.width + 22, minimum.height) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
				self.window.releasedWhenClosed = NO;
				++self.windowsMade;
			}
			parent = self.window.contentView;
		});
		reply(parent, parent == nil ? [self refusal] : nil);
	});
}

- (void)closeRemoteWindow
{
	++self.windowsClosed;
	self.window = nil;
}

- (void)userClosesWindow
{
	self.window.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
	self.window = nil;
}

#pragma mark Viewer

- (void)convertPointFromSpace:(FxDrawingCoordinates)fromSpace fromX:(double)fromX fromY:(double)fromY toSpace:(FxDrawingCoordinates)toSpace toX:(double *)toX toY:(double *)toY
{
	const double width = self.viewerImageSize.width * self.viewerScale;
	const double height = self.viewerImageSize.height * self.viewerScale;
	const bool isToObject = fromSpace == kFxDrawingCoordinates_CANVAS && toSpace == kFxDrawingCoordinates_OBJECT;
	*toX = isToObject ? (fromX - self.viewerOrigin.x) / width : fromX * width + self.viewerOrigin.x;
	*toY = isToObject ? (fromY - self.viewerOrigin.y) / height : fromY * height + self.viewerOrigin.y;
}

- (double)canvasZoom
{
	return self.viewerScale;
}

- (double)canvasPixelAspectRatio
{
	return 1;
}

- (CGRect)objectBounds
{
	return CGRectMake(0, 0, self.viewerImageSize.width, self.viewerImageSize.height);
}

- (CGRect)inputBounds
{
	return self.objectBounds;
}

- (double)pixelAspectRatio
{
	return 1;
}

- (void)objectWidth:(NSUInteger *)outputWidth height:(NSUInteger *)outputHeight pixelAspectRatio:(double *)pixelAspectRatio
{
	*outputWidth = (NSUInteger)self.viewerImageSize.width;
	*outputHeight = (NSUInteger)self.viewerImageSize.height;
	*pixelAspectRatio = 1;
}

- (void)inputWidth:(NSUInteger *)inputWidth height:(NSUInteger *)inputHeight pixelAspectRatio:(double *)pixelAspectRatio
{
	[self objectWidth:inputWidth height:inputHeight pixelAspectRatio:pixelAspectRatio];
}

- (FxMatrix44 *)objectToScreenTransform
{
	return [FxMatrix44 stubMatrixWithScale:self.viewerScale];
}

- (double)backingScaleFactor
{
	return 1;
}

- (void)setCursor:(NSCursor *)newCursor
{
	_cursor = newCursor;
}

#pragma mark Rendering

- (void)place:(FxImageTile *)tile scaleY:(double)scaleY move:(FxPoint2D)move
{
	tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:self.scale scaleY:scaleY translationX:move.x translationY:move.y];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:1 / self.scale scaleY:1 / scaleY translationX:-move.x / self.scale translationY:-move.y / scaleY];
}

- (FxImageTile *)tileWithImage:(FxRect)image tile:(FxRect)bounds
{
	const OSType format = self.bitsPerChannel == 8 ? kCVPixelFormatType_32BGRA : self.bitsPerChannel == 16 ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_128RGBAFloat;
	FxImageTile *tile = FxGripRectIsEmpty(bounds) ? [FxImageTile stubTileWithPixelBounds:FxGripRectZero()] : [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:format device:MTLCreateSystemDefaultDevice()];
	tile.imagePixelBounds = image;
	return tile;
}

- (FxRect)imageBounds
{
	const int left = (int)std::lround(self.offset.x);
	const int bottom = (int)std::lround(self.offset.y);
	return FxGripRectMake(left, bottom, left + (int)std::ceil(self.imageSize.width * self.scale), bottom + (int)std::ceil(self.imageSize.height * self.scale));
}

- (FxImageTile *)sourceForRequest:(FxImageTileRequest *)request frame:(NSInteger)frame tile:(const FxRect *)part
{
	const bool isWell = request.source == kFxImageTileRequestSourceParameter;
	FxRect image = self.imageBounds;
	const NSInteger asked = (NSInteger)std::floor(CMTimeGetSeconds(CMTimeSubtract(request.requestTime, self.start)) / CMTimeGetSeconds(self.frameDuration) + (self.timescale > 0 ? 0.05 : 1e-6));
	AETestPainter paint = self.painter;
	if (isWell) {
		image = FxGripRectMake(0, 0, (int)std::ceil(self.wellSize.width * self.scale), (int)std::ceil(self.wellSize.height * self.scale));
		paint = self.wells[@(request.parameterID)];
	} else if (asked != frame && self.framePainter != nil) {
		paint = ^(simd_float4 *pixel, NSInteger x, NSInteger y) { self.framePainter(asked, pixel, x, y); };
	}
	const bool isInside = CMTimeCompare(request.requestTime, self.start) >= 0 && CMTimeCompare(request.requestTime, CMTimeAdd(self.start, self.duration)) < 0;
	if (paint == nil || !isInside) {
		image = FxGripRectZero();
	}
	FxImageTile *tile = [self tileWithImage:image tile:part != NULL ? FxGripRectIntersection(*part, image) : image];
	tile.imageSource = request.source;
	tile.parameterID = request.parameterID;
	tile.mediaTime = request.requestTime;
	if (isWell) {
		tile.imageOrigin = kFxImageOrigin_TOP_LEFT;
		[self place:tile scaleY:-self.scale move:(FxPoint2D){0, static_cast<double>(image.top)}];
	} else {
		[self place:tile scaleY:self.scale move:self.offset];
	}
	if (!FxGripRectIsEmpty(tile.tilePixelBounds) && part != NULL) {
		NSError *error = nil;
		FxGripTilePixels *pixels = [FxGripTilePixels pixelsForTile:tile error:&error];
		const FxRect held = tile.tilePixelBounds;
		[pixels forEachRow:^(simd_float4 *row, NSInteger left, NSInteger y, NSUInteger width) {
			// The rows of FxGripTilePixels go up, also in a tile whose own pixels are counted downward.
			const NSInteger up = isWell ? image.top - (held.bottom + held.top) + y : y - image.bottom;
			for (NSUInteger i = 0; i < width; ++i) {
				paint(row + i, left + (NSInteger)i - image.left, up);
			}
		}];
		[pixels writeToTile:tile error:&error];
	}
	return tile;
}

- (NSArray<FxImageTile *> *)sourcesForFrame:(NSInteger)frame tiles:(NSArray<NSValue *> *)tiles
{
	NSMutableArray<FxImageTile *> *sources = [NSMutableArray array];
	for (FxImageTileRequest *request in self.lastRequests) {
		FxRect part = FxGripRectZero();
		if (tiles != nil) {
			[tiles[sources.count] getValue:&part size:sizeof(part)];
		}
		[sources addObject:[self sourceForRequest:request frame:frame tile:tiles == nil ? NULL : &part]];
	}
	return sources;
}

- (FxGripTilePixels *)renderEffect:(FxGripTileableEffect *)effect frame:(NSInteger)frame
{
	return [self renderEffect:effect frame:frame tile:NULL];
}

- (FxGripTilePixels *)renderEffect:(FxGripTileableEffect *)effect frame:(NSInteger)frame tile:(const FxRect *)part
{
	const CMTime time = [self timeOfFrame:frame];
	NSError *error = nil;
	NSData *state = nil;
	NSArray<FxImageTileRequest *> *requests = nil;
	self.lastError = nil;
	if (![effect pluginState:&state atTime:time quality:self.quality error:&error] || ![effect scheduleInputs:&requests withPluginState:state atTime:time error:&error]) {
		self.lastError = error;
		return nil;
	}
	self.lastState = state;
	self.lastRequests = requests;
	NSArray<FxImageTile *> *images = [self sourcesForFrame:frame tiles:nil];
	FxImageTile *whole = [self tileWithImage:self.imageBounds tile:self.imageBounds];
	[self place:whole scaleY:self.scale move:self.offset];
	FxRect output = FxGripRectZero();
	if (![effect destinationImageRect:&output sourceImages:images destinationImage:whole pluginState:state atTime:time error:&error]) {
		self.lastError = error;
		return nil;
	}
	self.lastOutput = output;
	const FxRect tileBounds = part != NULL ? *part : output;
	FxImageTile *destination = [self tileWithImage:output tile:tileBounds];
	[self place:destination scaleY:self.scale move:self.offset];
	NSMutableArray<NSValue *> *tiles = [NSMutableArray array];
	for (NSUInteger i = 0; i < images.count; ++i) {
		FxRect source = FxGripRectZero();
		if (![effect sourceTileRect:&source sourceImageIndex:i sourceImages:images destinationTileRect:tileBounds destinationImage:destination pluginState:state atTime:time error:&error]) {
			self.lastError = error;
			return nil;
		}
		[tiles addObject:[NSValue valueWithBytes:&source objCType:@encode(FxRect)]];
	}
	self.lastSourceTiles = tiles;
	if (![effect renderDestinationImage:destination sourceImages:[self sourcesForFrame:frame tiles:tiles] pluginState:state atTime:time error:&error]) {
		self.lastError = error;
		return nil;
	}
	return [FxGripTilePixels pixelsOfTile:destination error:&error];
}

@end
