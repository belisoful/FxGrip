/*!
	@file       FxGripMemoryHost.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripMemoryHost
	@abstract   A host for the tests that keeps parameters in memory.
	@discussion Introduced in FxGrip 0.1.0. The host answers FxPlug's creation, retrieval, setting,
				dynamic-parameter, action, undo, and path protocols, so an effect runs its whole
				add-parameters pass, and a second instance joins the document the first one left.
*/

#import <XCTest/XCTest.h>
#import "FxGripMemoryHost.h"
#import "FxGripParameterClassTestSupport.h"
#import <objc/runtime.h>

@interface FxGripTileableEffect (FxGripMemoryHost)
- (BOOL)addParametersWithError:(NSError **)error;
- (BOOL)finishInitialSetup:(NSError **)error;
- (void)pluginInstanceAddedToDocument;
@end

@implementation FxGripMemoryHostParameter
@end

@interface FxGripMemoryHost ()
@property (nonatomic, strong) FxGripTileableEffect *effect;
@end

/*! FxPlug gives the end of a group this ID, and refuses a parameter of the same ID after it. */
static const UInt32 kFxPlugGroupEndID = 9998;

@interface FxGripMemoryHost ()
@property (nonatomic, assign) BOOL endedGroup;
@property (nonatomic, assign) BOOL isAdding;
/*! The time the host last told the effect. */
@property (nonatomic, assign) CMTime currentTime;
@end

@implementation FxGripMemoryHost

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_records = [NSMutableDictionary dictionary];
		_parameterIDs = [NSMutableArray array];
		_calls = [NSMutableArray array];
		_paths = [NSMutableDictionary dictionary];
		_openPaths = [NSMutableSet set];
		_accepts = YES;
		_playheadTime = kCMTimeZero;
		_currentTime = kCMTimeZero;
	}
	return self;
}

/*! Motion offers no parameter setting API until pluginInstanceAddedToDocument returns. */
- (void)announceDocument
{
	@autoreleasepool {
		[self.effect pluginInstanceAddedToDocument];
	}
	self.isAdding = NO;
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

+ (instancetype)hostWithNewEffect:(Class)effectClass
{
	FxGripMemoryHost *host = [[self alloc] init];
	host.isAdding = YES;
	host.effect = [[effectClass alloc] initWithAPIManager:(id)host];
	NSError *error = nil;
	XCTAssertTrue([host.effect addParametersWithError:&error], @"%@", error);
	XCTAssertTrue([host.effect finishInitialSetup:&error], @"%@", error);
	[host announceDocument];
	return host;
}

+ (instancetype)hostWithEffect:(Class)effectClass reopening:(FxGripMemoryHost *)saved
{
	FxGripMemoryHost *host = [[self alloc] init];
	host.parameterIDs = [saved.parameterIDs mutableCopy];
	for (NSNumber *pid in saved.records) {
		FxGripMemoryHostParameter *parameter = [[FxGripMemoryHostParameter alloc] init];
		FxGripMemoryHostParameter *source = saved.records[pid];
		parameter.kind = source.kind;
		parameter.name = source.name;
		parameter.flags = source.flags;
		parameter.value = source.value;
		parameter.entries = source.entries;
		host.records[pid] = parameter;
	}
	host.isAdding = YES;
	host.effect = [[effectClass alloc] initWithAPIManager:(id)host];
	[host announceDocument];
	return host;
}

- (void)dropEffect
{
	self.effect = nil;
}

- (NSString *)pluginUUID
{
	return @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F01";
}

- (id)apiForProtocol:(Protocol *)protocol
{
	static NSArray<Protocol *> *own = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		own = @[@protocol(FxParameterCreationAPI_v5), @protocol(FxParameterRetrievalAPI_v6), @protocol(FxParameterSettingAPI_v5), @protocol(FxParameterSettingAPI_v6),
				@protocol(FxDynamicParameterAPI_v3), @protocol(FxCustomParameterActionAPI_v4), @protocol(FxUndoAPI), @protocol(FxPathAPI_v3), @protocol(FxRemoteWindowAPI)];
	});
	if (self.isAdding && (protocol_isEqual(protocol, @protocol(FxParameterSettingAPI_v5)) || protocol_isEqual(protocol, @protocol(FxParameterSettingAPI_v6)))) {
		return nil;
	}
	for (Protocol *candidate in own) {
		if (protocol_isEqual(candidate, protocol)) {
			return self;
		}
	}
	return nil;
}

- (BOOL)add:(NSString *)kind name:(NSString *)name parameter:(UInt32)parameterID value:(id)value flags:(FxParameterFlags)flags
{
	XCTAssertNil(self.records[@(parameterID)], @"Parameter ID %u is used twice", parameterID);
	if (self.records[@(parameterID)] != nil) {
		return NO;
	}
	if (self.endedGroup && parameterID == kFxPlugGroupEndID) {
		return NO;
	}
	FxGripMemoryHostParameter *parameter = [[FxGripMemoryHostParameter alloc] init];
	parameter.kind = kind;
	parameter.name = name;
	parameter.flags = flags;
	parameter.value = value;
	self.records[@(parameterID)] = parameter;
	[self.parameterIDs addObject:@(parameterID)];
	return YES;
}

- (BOOL)setEntries:(NSArray *)entries of:(FxParameterId)parameterID
{
	self.records[@(parameterID)].entries = entries;
	return YES;
}

- (id)valueOf:(FxParameterId)parameterID
{
	return self.records[@(parameterID)].value;
}

- (void)changeValue:(id)value of:(FxParameterId)parameterID
{
	self.records[@(parameterID)].value = value;
	NSError *error = nil;
	XCTAssertTrue([self.effect parameterChanged:parameterID atTime:kCMTimeZero error:&error], @"%@", error);
}

#pragma mark - FxParameterCreationAPI_v5

- (BOOL)addFloatSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(double)defaultValue parameterMin:(double)min parameterMax:(double)max sliderMin:(double)sliderMin sliderMax:(double)sliderMax delta:(double)delta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:@"float" name:name parameter:parameterID value:@(defaultValue) flags:flags];
}

- (BOOL)addPercentSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(double)defaultValue parameterMin:(double)min parameterMax:(double)max sliderMin:(double)sliderMin sliderMax:(double)sliderMax delta:(double)delta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:@"percent" name:name parameter:parameterID value:@(defaultValue) flags:flags];
}

- (BOOL)addIntSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(int)defaultValue parameterMin:(int)min parameterMax:(int)max sliderMin:(int)sliderMin sliderMax:(int)sliderMax delta:(int)delta parameterFlags:(FxParameterFlags)flags
{
	if (defaultValue < sliderMin || defaultValue > sliderMax) {
		return NO; // as Motion does
	}
	return [self add:@"int" name:name parameter:parameterID value:@(defaultValue) flags:flags];
}

- (BOOL)addToggleButtonWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(BOOL)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"bool" name:name parameter:parameterID value:@(defaultValue) flags:flags];
}

// The host takes degrees here and gives radians back.
- (BOOL)addAngleSliderWithName:(NSString *)name parameterID:(UInt32)parameterID defaultDegrees:(double)defaultDegrees parameterMinDegrees:(double)min parameterMaxDegrees:(double)max parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"angle" name:name parameter:parameterID value:@(defaultDegrees * M_PI / 180) flags:flags];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultRed:(double)red defaultGreen:(double)green defaultBlue:(double)blue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"color" name:name parameter:parameterID value:@[@(red), @(green), @(blue), @1] flags:flags];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultRed:(double)red defaultGreen:(double)green defaultBlue:(double)blue defaultAlpha:(double)alpha parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"color" name:name parameter:parameterID value:@[@(red), @(green), @(blue), @(alpha)] flags:flags];
}

- (BOOL)addPointParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultX:(double)x defaultY:(double)y parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"point" name:name parameter:parameterID value:@[@(x), @(y)] flags:flags];
}

- (BOOL)addPopupMenuWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(UInt32)defaultValue menuEntries:(NSArray *)entries parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"popup" name:name parameter:parameterID value:@(defaultValue) flags:flags] && [self setEntries:entries of:parameterID];
}

- (BOOL)addImageReferenceWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"image" name:name parameter:parameterID value:nil flags:flags];
}

- (BOOL)addCustomParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(NSObject<NSSecureCoding, NSCopying> *)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"custom" name:name parameter:parameterID value:defaultValue flags:flags];
}

- (BOOL)startParameterSubGroup:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"group" name:name parameter:parameterID value:nil flags:flags];
}

- (BOOL)endParameterSubGroup
{
	self.endedGroup = YES;
	return YES;
}

- (BOOL)addStringParameterWithName:(NSString *)name parameterID:(UInt32)parameterID defaultValue:(NSString *)defaultValue parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"string" name:name parameter:parameterID value:defaultValue flags:flags];
}

- (BOOL)addPathPickerWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"path" name:name parameter:parameterID value:nil flags:flags];
}

- (BOOL)addPushButtonWithName:(NSString *)name parameterID:(UInt32)parameterID selector:(SEL)selector parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"button" name:name parameter:parameterID value:NSStringFromSelector(selector) flags:flags];
}

- (BOOL)addHelpButtonWithName:(NSString *)name parameterID:(UInt32)parameterID selector:(SEL)selector parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"help" name:name parameter:parameterID value:NSStringFromSelector(selector) flags:flags];
}

- (BOOL)addFontMenuWithName:(NSString *)name parameterID:(UInt32)parameterID fontName:(NSString *)fontName parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"font" name:name parameter:parameterID value:fontName flags:flags];
}

- (BOOL)addHistogramWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"histogram" name:name parameter:parameterID value:nil flags:flags];
}

- (BOOL)addGradientWithName:(NSString *)name parameterID:(UInt32)parameterID parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"gradient" name:name parameter:parameterID value:nil flags:flags];
}

#pragma mark - FxParameterRetrievalAPI_v6

- (BOOL)getFloatValue:(double *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	id number = [self valueOf:parameterID];
	if (![number isKindOfClass:NSNumber.class]) {
		return NO;
	}
	*value = [number doubleValue];
	return YES;
}

- (BOOL)getIntValue:(int *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	double number = 0;
	BOOL found = [self getFloatValue:&number fromParameter:parameterID atTime:time];
	*value = found ? (int)number : *value;
	return found;
}

- (BOOL)getBoolValue:(BOOL *)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	double number = 0;
	BOOL found = [self getFloatValue:&number fromParameter:parameterID atTime:time];
	*value = found ? number != 0 : *value;
	return found;
}

- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	double alpha = 0;
	return [self getRedValue:red greenValue:green blueValue:blue alphaValue:&alpha fromParameter:parameterID atTime:time];
}

- (BOOL)getRedValue:(double *)red greenValue:(double *)green blueValue:(double *)blue alphaValue:(double *)alpha fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray<NSNumber *> *color = [self valueOf:parameterID];
	if (![color isKindOfClass:NSArray.class] || color.count < 3) {
		return NO;
	}
	*red = color[0].doubleValue;
	*green = color[1].doubleValue;
	*blue = color[2].doubleValue;
	*alpha = color.count > 3 ? color[3].doubleValue : 1;
	return YES;
}

- (BOOL)getXValue:(double *)x YValue:(double *)y fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	NSArray<NSNumber *> *point = [self valueOf:parameterID];
	if (![point isKindOfClass:NSArray.class] || point.count != 2) {
		return NO;
	}
	*x = point[0].doubleValue;
	*y = point[1].doubleValue;
	return YES;
}

- (BOOL)getParameterFlags:(FxParameterFlags *)flags fromParameter:(UInt32)parameterID
{
	*flags = self.records[@(parameterID)].flags;
	return self.records[@(parameterID)] != nil;
}

- (BOOL)getStringParameterValue:(NSString **)string fromParameter:(UInt32)parameterID
{
	*string = [self valueOf:parameterID];
	return *string != nil;
}

- (BOOL)getCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> **)value fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*value = [self valueOf:parameterID];
	return *value != nil;
}

- (BOOL)getPathID:(FxPathID *)pathID fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*pathID = (__bridge FxPathID)[self valueOf:parameterID];
	return *pathID != NULL;
}

- (BOOL)getFontName:(NSString **)fontName fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*fontName = [self valueOf:parameterID];
	return *fontName != nil;
}

- (BOOL)getHistogramBlackIn:(double *)blackIn BlackOut:(double *)blackOut WhiteIn:(double *)whiteIn WhiteOut:(double *)whiteOut Gamma:(double *)gamma forChannel:(FxHistogramChannel)channel fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	*blackIn = *blackOut = 0.1 * (channel + 1);
	*whiteIn = *whiteOut = 1;
	*gamma = 2;
	return YES;
}

- (BOOL)getGradientSamples:(void *)samples numSamples:(NSUInteger)count depth:(FxDepth)depth fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

#pragma mark - FxParameterSettingAPI_v5

- (BOOL)store:(id)value in:(UInt32)parameterID
{
	[self.calls addObject:[NSString stringWithFormat:@"set %u", parameterID]];
	FxGripMemoryHostParameter *parameter = self.records[@(parameterID)];
	if (parameter == nil || !self.accepts) {
		return NO;
	}
	parameter.value = value;
	return YES;
}

- (BOOL)setFloatValue:(double)value toParameter:(UInt32)parameterID atTime:(CMTime)time { return [self store:@(value) in:parameterID]; }
- (BOOL)setIntValue:(int)value toParameter:(UInt32)parameterID atTime:(CMTime)time { return [self store:@(value) in:parameterID]; }
- (BOOL)setBoolValue:(BOOL)value toParameter:(UInt32)parameterID atTime:(CMTime)time { return [self store:@(value) in:parameterID]; }
- (BOOL)setStringParameterValue:(NSString *)string toParameter:(UInt32)parameterID { return [self store:string in:parameterID]; }
- (BOOL)setCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> *)value toParameter:(UInt32)parameterID atTime:(CMTime)time { return [self store:value in:parameterID]; }
- (BOOL)setPathID:(FxPathID)pathID toParameter:(UInt32)parameterID atTime:(CMTime)time { return [self store:(__bridge id)pathID in:parameterID]; }

- (BOOL)setRedValue:(double)red greenValue:(double)green blueValue:(double)blue toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self store:@[@(red), @(green), @(blue), @1] in:parameterID];
}

- (BOOL)setRedValue:(double)red greenValue:(double)green blueValue:(double)blue alphaValue:(double)alpha toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self store:@[@(red), @(green), @(blue), @(alpha)] in:parameterID];
}

- (BOOL)setXValue:(double)x YValue:(double)y toParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return [self store:@[@(x), @(y)] in:parameterID];
}

- (BOOL)setParameterFlags:(FxParameterFlags)flags toParameter:(UInt32)parameterID
{
	self.records[@(parameterID)].flags = flags;
	return self.records[@(parameterID)] != nil;
}

- (BOOL)setHistogramBlackIn:(double)blackIn blackOut:(double)blackOut whiteIn:(double)whiteIn whiteOut:(double)whiteOut gamma:(double)gamma forChannel:(FxHistogramChannel)channel fromParameter:(UInt32)parameterID atTime:(CMTime)time
{
	return NO;
}

#pragma mark - FxParameterSettingAPI_v6

- (BOOL)addFlags:(FxParameterFlags)flags toParameter:(UInt32)parameterID
{
	return [self setParameterFlags:self.records[@(parameterID)].flags | flags toParameter:parameterID];
}

- (BOOL)removeFlags:(FxParameterFlags)flags fromParameter:(UInt32)parameterID
{
	return [self setParameterFlags:self.records[@(parameterID)].flags & ~flags toParameter:parameterID];
}

#pragma mark - FxDynamicParameterAPI_v3

- (UInt32)parameterCount { return (UInt32)self.parameterIDs.count; }
- (UInt32)parameterIDAtIndex:(UInt32)index { return self.parameterIDs[index].unsignedIntValue; }

- (NSError *)removeParameter:(UInt32)parameterID
{
	[self.parameterIDs removeObject:@(parameterID)];
	[self.records removeObjectForKey:@(parameterID)];
	return nil;
}

- (NSError *)parameter:(UInt32)parameterID name:(NSString **)name
{
	*name = self.records[@(parameterID)].name;
	return nil;
}

- (NSError *)setParameter:(UInt32)parameterID name:(NSString *)name
{
	self.records[@(parameterID)].name = name;
	return nil;
}

- (NSError *)setPopupMenuParameter:(UInt32)parameterID entries:(NSArray *)entries defaultValue:(UInt32)defaultIndex
{
	self.records[@(parameterID)].entries = entries;
	return nil;
}

#pragma mark - FxCustomParameterActionAPI_v4 and FxUndoAPI

- (void)startAction:(id)sender
{
	[self.calls addObject:@"start"];
	self.currentTime = self.playheadTime;
}

- (void)endAction:(id)sender { [self.calls addObject:@"end"]; }

- (void)remoteWindowOfSize:(CGSize)contentSize reply:(void (^)(NSView *, NSError *))reply
{
	reply(self.windowParentView, nil);
}

- (BOOL)startUndoGroup:(NSString *)name
{
	[self.calls addObject:[@"undo " stringByAppendingString:name]];
	return YES;
}

- (BOOL)endUndoGroup
{
	[self.calls addObject:@"undo end"];
	return YES;
}

#pragma mark - FxPathAPI_v3

- (NSArray<NSValue *> *)verticesOf:(FxPathID)pathID { return self.paths[(__bridge NSNumber *)pathID]; }

- (BOOL)isPath:(FxPathID)pathID open:(BOOL *)isOpen atTime:(CMTime)time error:(NSError **)error
{
	*isOpen = [self.openPaths containsObject:(__bridge NSNumber *)pathID];
	return [self verticesOf:pathID] != nil;
}

- (BOOL)numberOfVertices:(NSUInteger *)count inPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)error
{
	*count = [self verticesOf:pathID].count;
	return [self verticesOf:pathID] != nil;
}

- (BOOL)vertex:(FxVertex *)vertex atIndex:(NSUInteger)index ofPath:(FxPathID)pathID atTime:(CMTime)time error:(NSError **)error
{
	[[self verticesOf:pathID][index] getValue:vertex size:sizeof(FxVertex)];
	return YES;
}

@end
