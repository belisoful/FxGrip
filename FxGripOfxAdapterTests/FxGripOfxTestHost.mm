// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripOfxTestHost.h"

#import <CoreVideo/CoreVideo.h>
#import <objc/runtime.h>

@implementation FxGripOfxTestParameter
- (instancetype)init
{
	self = [super init];
	_keys = [NSMutableDictionary new];
	return self;
}
@end

@interface FxGripOfxTestHost ()
@property (strong) FxGripTileableEffect *effect;
@property (strong) NSMutableDictionary<NSNumber *, FxGripOfxTestParameter *> *parameters;
@property (strong) NSMutableArray<NSNumber *> *order;
@property (strong) NSMutableArray<NSString *> *failures;
@property (strong) NSArray<FxImageTileRequest *> *requests;
@property (strong) NSArray<NSValue *> *sourceRects;
@property FxRect output;
@end

@implementation FxGripOfxTestHost
{
	NSInteger _writes;
	NSInteger _rendering;
	NSMutableArray<NSNumber *> *_groups;
	id<MTLDevice> _device;
	FxAnalysisState _analysisState;
	BOOL _analyzing;
	/*! Motion refuses reads while it delivers the frames of an analysis. */
	BOOL _refusesReads;
	BOOL _isAdding;
}

/*! Motion offers no parameter setting API until pluginInstanceAddedToDocument returns. */
- (void)announceDocument
{
	_isAdding = YES;
	@autoreleasepool {
		[self.effect pluginInstanceAddedToDocument];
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

+ (instancetype)hostWithClass:(Class)effectClass
{
	FxGripOfxTestHost *host = [self new];
	host.effect = [[effectClass alloc] initWithAPIManager:(id)host];
	[host makeParameters];
	[host announceDocument];
	return host;
}

- (instancetype)init
{
	self = [super init];
	_parameters = [NSMutableDictionary new];
	_order = [NSMutableArray new];
	_failures = [NSMutableArray new];
	_groups = [NSMutableArray new];
	_wells = [NSMutableDictionary new];
	_frameDuration = CMTimeMake(1, 30);
	_frames = 100;
	_timeOffset = kCMTimeZero;
	_size = CGSizeMake(32, 20);
	_scaleX = _scaleY = 1;
	_tiles = 1;
	_analysisClip = -1;
	_analysisScale = 1;
	_requests = @[];
	_sourceRects = @[];
	_device = MTLCreateSystemDefaultDevice();
	_source = ^simd_float4(double x, double y, double frame) {
		return simd_make_float4((float)(x / 64), (float)(y / 40), 0.25f, 1.0f);
	};
	return self;
}

- (void)fail:(NSString *)text
{
	[_failures addObject:text];
}

- (void)makeParameters
{
	NSError *error = nil;
	if (![self.effect addParametersWithError:&error]) {
		[self fail:[NSString stringWithFormat:@"addParameters: %@", error]];
	}
	_writes++;
	if ([self.effect respondsToSelector:@selector(finishInitialSetup:)] && ![self.effect finishInitialSetup:&error]) {
		[self fail:[NSString stringWithFormat:@"finishInitialSetup: %@", error]];
	}
	_writes--;
}

- (void)removeEffect
{
	self.effect = nil;
}

- (void)reopen
{
	NSDictionary<NSNumber *, FxGripOfxTestParameter *> *saved = _parameters;
	_parameters = [NSMutableDictionary new];
	_order = [NSMutableArray new];
	Class effectClass = self.effect.class;
	self.effect = nil;
	self.effect = [[effectClass alloc] initWithAPIManager:(id)self];
	[self makeParameters];
	for (NSNumber *key in saved) {
		_parameters[key].value = saved[key].value;
		_parameters[key].keys = saved[key].keys;
		_parameters[key].flags = saved[key].flags;
	}
}

- (id)apiForProtocol:(Protocol *)protocol
{
	static NSSet<NSString *> *own;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		own = [NSSet setWithArray:@[ @"FxParameterCreationAPI_v5", @"FxParameterRetrievalAPI_v6", @"FxParameterSettingAPI_v5", @"FxDynamicParameterAPI_v3", @"FxTimingAPI_v4", @"FxKeyframeAPI_v3", @"FxCustomParameterActionAPI_v4", @"FxUndoAPI", @"FxOnScreenControlAPI_v4", @"FxOnScreenControlAPI_v3", @"FxAnalysisAPI_v2", @"FxRemoteWindowAPI", @"FxRemoteWindowAPI_v2", @"FxRemoteWindowAPI_v3" ]];
	});
	NSString *name = NSStringFromProtocol(protocol);
	if (![own containsObject:name] || (_isAdding && [name hasPrefix:@"FxParameterSettingAPI"]) || (self.withoutWindows && [name hasPrefix:@"FxRemoteWindow"])) {
		return nil;
	}
	if (_rendering > 0) {
		NSLog(@"A call of %@ in a render", name);
		self.callsInRender++;
		return nil;
	}
	return self;
}

- (UInt32)idOf:(NSString *)name
{
	for (NSNumber *key in _order) {
		if ([_parameters[key].name isEqualToString:name]) {
			return key.unsignedIntValue;
		}
	}
	return 0;
}

- (FxGripOfxTestParameter *)parameterNamed:(NSString *)name
{
	return _parameters[@([self idOf:name])];
}

- (void)set:(NSString *)name to:(id)value
{
	FxGripOfxTestParameter *parameter = [self parameterNamed:name];
	if (parameter == nil) {
		[self fail:[@"no parameter " stringByAppendingString:name]];
	}
	parameter.value = value;
	[parameter.keys removeAllObjects];
}

- (void)change:(NSString *)name to:(id)value
{
	[self set:name to:value];
	NSError *error = nil;
	_writes++;
	if (![self.effect parameterChanged:[self idOf:name] atTime:[self timeOfFrame:self.playhead] error:&error]) {
		[self fail:[NSString stringWithFormat:@"parameterChanged: %@", error]];
	}
	_writes--;
}

- (void)click:(NSString *)name
{
	SEL selector = NSSelectorFromString([self parameterNamed:name].value);
	if (![self.effect respondsToSelector:selector]) {
		[self fail:[@"the effect does not answer the button " stringByAppendingString:name]];
		return;
	}
	((void (*)(id, SEL))[self.effect methodForSelector:selector])(self.effect, selector);
}

- (void)settle
{
	BOOL __block done = NO;
	dispatch_async(dispatch_get_main_queue(), ^{
		dispatch_async(dispatch_get_main_queue(), ^{
			done = YES;
		});
	});
	while (!done) {
		[NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
	}
}

#pragma mark - Creation

- (BOOL)add:(NSString *)kind name:(NSString *)name id:(UInt32)parameterID value:(id)value range:(NSArray<NSNumber *> *)range flags:(FxParameterFlags)flags
{
	if (_parameters[@(parameterID)] != nil || parameterID < 1 || parameterID > 9998) {
		[self fail:[NSString stringWithFormat:@"the parameter ID %u of %@ is not free", parameterID, name]];
		return NO;
	}
	FxGripOfxTestParameter *parameter = [FxGripOfxTestParameter new];
	parameter.kind = kind;
	parameter.name = name;
	parameter.value = value;
	parameter.range = range;
	parameter.flags = flags;
	parameter.parent = _groups.lastObject.unsignedIntValue;
	_parameters[@(parameterID)] = parameter;
	[_order addObject:@(parameterID)];
	return YES;
}

- (BOOL)addFloatSliderWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(double)v parameterMin:(double)a parameterMax:(double)b sliderMin:(double)c sliderMax:(double)d delta:(double)delta parameterFlags:(FxParameterFlags)flags
{
	if (v < c || v > d) {
		[self fail:[NSString stringWithFormat:@"Motion refuses %@, whose slider does not reach its default", name]];
		return NO;
	}
	return [self add:@"float" name:name id:i value:@(v) range:@[ @(a), @(b), @(c), @(d) ] flags:flags];
}

- (BOOL)addPercentSliderWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(double)v parameterMin:(double)a parameterMax:(double)b sliderMin:(double)c sliderMax:(double)d delta:(double)delta parameterFlags:(FxParameterFlags)flags
{
	if (v < c || v > d) {
		[self fail:[NSString stringWithFormat:@"Motion refuses %@, whose slider does not reach its default", name]];
		return NO;
	}
	return [self add:@"percent" name:name id:i value:@(v) range:@[ @(a), @(b), @(c), @(d) ] flags:flags];
}

- (BOOL)addIntSliderWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(int)v parameterMin:(int)a parameterMax:(int)b sliderMin:(int)c sliderMax:(int)d delta:(int)delta parameterFlags:(FxParameterFlags)flags
{
	if (v < c || v > d) {
		[self fail:[NSString stringWithFormat:@"Motion refuses %@, whose slider does not reach its default", name]];
		return NO;
	}
	return [self add:@"int" name:name id:i value:@(v) range:@[ @(a), @(b), @(c), @(d) ] flags:flags];
}

- (BOOL)addToggleButtonWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(BOOL)v parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"bool" name:name id:i value:@(v) range:nil flags:flags];
}

// FxPlug takes degrees here and in setFloatValue, and getFloatValue gives radians.
- (BOOL)addAngleSliderWithName:(NSString *)name parameterID:(UInt32)i defaultDegrees:(double)v parameterMinDegrees:(double)a parameterMaxDegrees:(double)b parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"angle" name:name id:i value:@(v * M_PI / 180) range:@[ @(a), @(b), @(a), @(b) ] flags:flags];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)i defaultRed:(double)r defaultGreen:(double)g defaultBlue:(double)b parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"rgb" name:name id:i value:@[ @(r), @(g), @(b) ] range:nil flags:flags];
}

- (BOOL)addColorParameterWithName:(NSString *)name parameterID:(UInt32)i defaultRed:(double)r defaultGreen:(double)g defaultBlue:(double)b defaultAlpha:(double)a parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"rgba" name:name id:i value:@[ @(r), @(g), @(b), @(a) ] range:nil flags:flags];
}

- (BOOL)addPointParameterWithName:(NSString *)name parameterID:(UInt32)i defaultX:(double)x defaultY:(double)y parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"point" name:name id:i value:@[ @(x), @(y) ] range:nil flags:flags];
}

- (BOOL)addPopupMenuWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(UInt32)v menuEntries:(NSArray *)entries parameterFlags:(FxParameterFlags)flags
{
	const BOOL added = [self add:@"menu" name:name id:i value:@(v) range:nil flags:flags];
	_parameters[@(i)].entries = entries;
	return added;
}

- (BOOL)addImageReferenceWithName:(NSString *)name parameterID:(UInt32)i parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"image" name:name id:i value:nil range:nil flags:flags];
}

- (BOOL)addCustomParameterWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(id)v parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"custom" name:name id:i value:v range:nil flags:flags];
}

- (BOOL)startParameterSubGroup:(NSString *)name parameterID:(UInt32)i parameterFlags:(FxParameterFlags)flags
{
	const BOOL added = [self add:@"group" name:name id:i value:nil range:nil flags:flags];
	[_groups addObject:@(i)];
	return added;
}

- (BOOL)endParameterSubGroup
{
	[_groups removeLastObject];
	return YES;
}

- (BOOL)addStringParameterWithName:(NSString *)name parameterID:(UInt32)i defaultValue:(NSString *)v parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"string" name:name id:i value:v range:nil flags:flags];
}

- (BOOL)addPushButtonWithName:(NSString *)name parameterID:(UInt32)i selector:(SEL)selector parameterFlags:(FxParameterFlags)flags
{
	return [self add:@"button" name:name id:i value:NSStringFromSelector(selector) range:nil flags:flags];
}

#pragma mark - Values

- (double)frameOfTime:(CMTime)time
{
	return CMTimeGetSeconds(CMTimeSubtract(time, self.timeOffset)) / CMTimeGetSeconds(self.frameDuration);
}

- (CMTime)timeOfFrame:(double)frame
{
	const CMTime offset = frame == floor(frame) ? CMTimeMultiply(self.frameDuration, (int32_t)frame) : CMTimeMultiplyByFloat64(self.frameDuration, frame);
	return CMTimeAdd(self.timeOffset, offset);
}

- (id)value:(UInt32)parameterID at:(CMTime)time
{
	FxGripOfxTestParameter *parameter = _parameters[@(parameterID)];
	if (parameter.keys.count == 0) {
		return parameter.value;
	}
	const double frame = [self frameOfTime:time];
	NSArray<NSNumber *> *times = [parameter.keys.allKeys sortedArrayUsingSelector:@selector(compare:)];
	NSNumber *before = nil;
	NSNumber *after = nil;
	for (NSNumber *each in times) {
		if (each.doubleValue <= frame + 1e-6) {
			before = each;
		} else if (after == nil) {
			after = each;
		}
	}
	if (before == nil || after == nil) {
		return parameter.keys[before ?: after];
	}
	const double part = (frame - before.doubleValue) / (after.doubleValue - before.doubleValue);
	id from = parameter.keys[before];
	id to = parameter.keys[after];
	if ([from isKindOfClass:NSNumber.class]) {
		return @([from doubleValue] + ([to doubleValue] - [from doubleValue]) * part);
	}
	NSMutableArray *mixed = [NSMutableArray new];
	for (NSUInteger i = 0; i < [from count]; i++) {
		[mixed addObject:@([from[i] doubleValue] + ([to[i] doubleValue] - [from[i] doubleValue]) * part)];
	}
	return mixed;
}

- (BOOL)store:(id)value in:(UInt32)parameterID at:(CMTime)time
{
	FxGripOfxTestParameter *parameter = _parameters[@(parameterID)];
	if (_writes == 0) {
		self.refusedWrites++;
		return NO;
	}
	if (parameter == nil) {
		return NO;
	}
	if (parameter.keys.count > 0) {
		parameter.keys[@(round([self frameOfTime:time] * 1000) / 1000)] = value;
	} else {
		parameter.value = value;
	}
	return YES;
}

- (NSArray<NSNumber *> *)numbersOf:(UInt32)parameterID at:(CMTime)time count:(NSUInteger)count kinds:(NSArray<NSString *> *)kinds
{
	if (_refusesReads) {
		return nil;
	}
	id value = [self value:parameterID at:time];
	if (![kinds containsObject:_parameters[@(parameterID)].kind ?: @""]) {
		[self fail:[NSString stringWithFormat:@"a read of %u as %@", parameterID, kinds.firstObject]];
		return nil;
	}
	NSArray *numbers = [value isKindOfClass:NSArray.class] ? value : value != nil ? @[ value ] : nil;
	return numbers.count >= count ? numbers : nil;
}

- (BOOL)getFloatValue:(double *)value fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:1 kinds:@[ @"float", @"percent", @"angle" ]];
	*value = v[0].doubleValue;
	return v != nil;
}

- (BOOL)getIntValue:(int *)value fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:1 kinds:@[ @"int", @"menu" ]];
	*value = v[0].intValue;
	return v != nil;
}

- (BOOL)getBoolValue:(BOOL *)value fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:1 kinds:@[ @"bool" ]];
	*value = v[0].doubleValue != 0;
	return v != nil;
}

- (BOOL)getRedValue:(double *)r greenValue:(double *)g blueValue:(double *)b fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:3 kinds:@[ @"rgb", @"rgba" ]];
	*r = v[0].doubleValue;
	*g = v[1].doubleValue;
	*b = v[2].doubleValue;
	return v != nil;
}

- (BOOL)getRedValue:(double *)r greenValue:(double *)g blueValue:(double *)b alphaValue:(double *)a fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:4 kinds:@[ @"rgba" ]];
	*r = v[0].doubleValue;
	*g = v[1].doubleValue;
	*b = v[2].doubleValue;
	*a = v[3].doubleValue;
	return v != nil;
}

- (BOOL)getXValue:(double *)x YValue:(double *)y fromParameter:(UInt32)i atTime:(CMTime)time
{
	NSArray<NSNumber *> *v = [self numbersOf:i at:time count:2 kinds:@[ @"point" ]];
	*x = v[0].doubleValue;
	*y = v[1].doubleValue;
	return v != nil;
}

- (BOOL)getStringParameterValue:(NSString **)string fromParameter:(UInt32)i
{
	*string = _refusesReads ? nil : _parameters[@(i)].value;
	return !_refusesReads && [_parameters[@(i)].kind isEqualToString:@"string"];
}

- (BOOL)getCustomParameterValue:(id *)value fromParameter:(UInt32)i atTime:(CMTime)time
{
	*value = _parameters[@(i)].value;
	return *value != nil;
}

- (BOOL)getParameterFlags:(FxParameterFlags *)flags fromParameter:(UInt32)i
{
	*flags = _parameters[@(i)].flags;
	return _parameters[@(i)] != nil;
}

- (BOOL)setFloatValue:(double)v toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@([_parameters[@(i)].kind isEqualToString:@"angle"] ? v * M_PI / 180 : v) in:i at:time]; }
- (BOOL)setIntValue:(int)v toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@(v) in:i at:time]; }
- (BOOL)setBoolValue:(BOOL)v toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@(v) in:i at:time]; }
- (BOOL)setStringParameterValue:(NSString *)v toParameter:(UInt32)i { return [self store:v in:i at:kCMTimeZero]; }
- (BOOL)setCustomParameterValue:(id)v toParameter:(UInt32)i atTime:(CMTime)time { return [self store:v in:i at:time]; }
- (BOOL)setRedValue:(double)r greenValue:(double)g blueValue:(double)b toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@[ @(r), @(g), @(b) ] in:i at:time]; }
- (BOOL)setRedValue:(double)r greenValue:(double)g blueValue:(double)b alphaValue:(double)a toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@[ @(r), @(g), @(b), @(a) ] in:i at:time]; }
- (BOOL)setXValue:(double)x YValue:(double)y toParameter:(UInt32)i atTime:(CMTime)time { return [self store:@[ @(x), @(y) ] in:i at:time]; }

- (BOOL)setParameterFlags:(FxParameterFlags)flags toParameter:(UInt32)i
{
	if (_writes == 0) {
		self.refusedWrites++;
		return NO;
	}
	_parameters[@(i)].flags = flags;
	return YES;
}

#pragma mark - Windows

- (void)remoteWindowOfSize:(CGSize)size reply:(void (^)(NSView *, NSError *))reply
{
	[self remoteWindowWithMinimumSize:size maximumSize:CGSizeZero reply:reply];
}

- (void)remoteWindowWithMinimumSize:(CGSize)least maximumSize:(CGSize)most reply:(void (^)(NSView *, NSError *))reply
{
	self.largestWindow = most;
	// FxPlug answers later, and on a thread of its own.
	dispatch_async(dispatch_get_global_queue(0, 0), ^{
		dispatch_sync(dispatch_get_main_queue(), ^{
			if (!self.refusesWindows && self.window == nil) {
				// The parent view of Final Cut Pro is larger than the request.
				self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, least.width + 22, least.height) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
				self.window.releasedWhenClosed = NO;
				self.windowsMade++;
			}
		});
		reply(self.window.contentView, self.window == nil ? [self refused] : nil);
	});
}

- (void)closeRemoteWindow
{
	self.windowsClosed++;
	self.window = nil;
}

- (void)userClosesWindow
{
	NSView *parent = self.window.contentView;
	self.window.contentView = [[NSView alloc] initWithFrame:NSZeroRect];
	(void)parent;
	self.window = nil;
}

#pragma mark - Dynamic parameters

- (NSError *)refused
{
	return [NSError errorWithDomain:@"FxGripOfxTestHost" code:1 userInfo:nil];
}

- (UInt32)parameterCount { return (UInt32)_order.count; }
- (UInt32)parameterIDAtIndex:(UInt32)index { return _order[index].unsignedIntValue; }

- (NSError *)parameter:(UInt32)i name:(NSString **)name
{
	*name = _parameters[@(i)].name;
	return *name != nil ? nil : [self refused];
}

- (NSError *)setParameter:(UInt32)i name:(NSString *)name
{
	if (_writes == 0) {
		self.refusedWrites++;
		return [self refused];
	}
	_parameters[@(i)].name = name;
	return nil;
}

- (NSError *)parameter:(UInt32)i floatMinimum:(double *)a maximum:(double *)b sliderMinimum:(double *)c sliderMaximum:(double *)d
{
	NSArray<NSNumber *> *range = _parameters[@(i)].range;
	if (range == nil) {
		return [self refused];
	}
	*a = range[0].doubleValue;
	*b = range[1].doubleValue;
	*c = range[2].doubleValue;
	*d = range[3].doubleValue;
	return nil;
}

- (NSError *)setParameter:(UInt32)i floatMinimum:(double)a maximum:(double)b sliderMinimum:(double)c sliderMaximum:(double)d
{
	if (_writes == 0) {
		self.refusedWrites++;
		return [self refused];
	}
	_parameters[@(i)].range = @[ @(a), @(b), @(c), @(d) ];
	return nil;
}

- (NSError *)parameter:(UInt32)i intMinimum:(int *)a maximum:(int *)b sliderMinimum:(int *)c sliderMaximum:(int *)d
{
	double v[4];
	NSError *error = [self parameter:i floatMinimum:&v[0] maximum:&v[1] sliderMinimum:&v[2] sliderMaximum:&v[3]];
	if (error == nil) {
		*a = (int)v[0];
		*b = (int)v[1];
		*c = (int)v[2];
		*d = (int)v[3];
	}
	return error;
}

- (NSError *)setParameter:(UInt32)i intMinimum:(int)a maximum:(int)b sliderMinimum:(int)c sliderMaximum:(int)d
{
	return [self setParameter:i floatMinimum:a maximum:b sliderMinimum:c sliderMaximum:d];
}

- (NSError *)setPopupMenuParameter:(UInt32)i entries:(NSArray *)entries defaultValue:(UInt32)index
{
	if (_writes == 0) {
		self.refusedWrites++;
		return [self refused];
	}
	_parameters[@(i)].entries = entries;
	return nil;
}

#pragma mark - Keyframes

- (NSArray<NSNumber *> *)keysOf:(NSUInteger)i
{
	return [_parameters[@(i)].keys.allKeys sortedArrayUsingSelector:@selector(compare:)];
}

- (NSError *)channelCount:(NSUInteger *)count forParameter:(NSUInteger)i
{
	id value = _parameters[@(i)].value;
	*count = [value isKindOfClass:NSArray.class] ? [value count] : 1;
	return nil;
}

- (NSError *)keyframeCount:(NSUInteger *)count forParameter:(NSUInteger)i andChannel:(NSUInteger)channel
{
	*count = [self keysOf:i].count;
	return nil;
}

- (NSError *)keyframe:(FxKeyframe *)key forParameter:(NSUInteger)i channel:(NSUInteger)channel andIndex:(NSUInteger)index
{
	NSNumber *frame = [self keysOf:i][index];
	key->time = [self timeOfFrame:frame.doubleValue];
	return nil;
}

- (NSError *)parameter:(NSUInteger)i channel:(NSUInteger)channel hasKeyframe:(BOOL *)has atTime:(CMTime)time
{
	*has = _parameters[@(i)].keys[@(round([self frameOfTime:time] * 1000) / 1000)] != nil;
	return nil;
}

- (NSError *)addKeyframe:(const FxKeyframe *)key toParameter:(NSUInteger)i andChannel:(NSUInteger)channel
{
	FxGripOfxTestParameter *parameter = _parameters[@(i)];
	if (_writes == 0 || (parameter.flags & kFxParameterFlag_NOT_ANIMATABLE) != 0) {
		self.refusedWrites++;
		return [self refused];
	}
	parameter.keys[@(round([self frameOfTime:key->time] * 1000) / 1000)] = [self value:(UInt32)i at:key->time];
	return nil;
}

- (NSError *)removeKeyframeAtIndex:(NSUInteger)index fromParameter:(NSUInteger)i andChannel:(NSUInteger)channel
{
	if (_writes == 0) {
		self.refusedWrites++;
		return [self refused];
	}
	[_parameters[@(i)].keys removeObjectForKey:[self keysOf:i][index]];
	return nil;
}

- (NSError *)removeAllKeyframesForParameter:(NSUInteger)i andChannel:(NSUInteger)channel
{
	if (_writes == 0) {
		self.refusedWrites++;
		return [self refused];
	}
	[_parameters[@(i)].keys removeAllObjects];
	return nil;
}

#pragma mark - Actions, undo

- (void)startAction:(id)sender { _writes++; }
- (void)endAction:(id)sender { _writes--; }
- (CMTime)currentTime { return [self timeOfFrame:self.playhead]; }
- (BOOL)startUndoGroup:(NSString *)name { self.undoGroups++; return YES; }
- (BOOL)endUndoGroup { return YES; }

#pragma mark - Analysis

- (FxAnalysisState)analysisStateForEffect { return _analysisState; }

- (BOOL)ask:(UInt32)i backward:(BOOL)backward error:(NSError **)error
{
	if (![self.effect conformsToProtocol:@protocol(FxAnalyzer)] || (i != 0 && ![_parameters[@(i)].kind isEqualToString:@"image"])) {
		*error = [self refused];
		return NO;
	}
	self.analysisClip = i;
	self.analysisBackward = backward;
	_analysisState = kFxAnalysisState_AnalysisRequested;
	return YES;
}

- (BOOL)startForwardAnalysis:(FxAnalysisLocation)location error:(NSError **)error { return [self ask:0 backward:NO error:error]; }
- (BOOL)startBackwardAnalysis:(FxAnalysisLocation)location error:(NSError **)error { return [self ask:0 backward:YES error:error]; }
- (BOOL)startForwardAnalysis:(FxAnalysisLocation)location ofParameter:(UInt32)i error:(NSError **)error { return [self ask:i backward:NO error:error]; }
- (BOOL)startBackwardAnalysis:(FxAnalysisLocation)location ofParameter:(UInt32)i error:(NSError **)error { return [self ask:i backward:YES error:error]; }

- (void)analyzeAtMost:(NSInteger)count between:(void (^)(double))between
{
	if (self.analysisClip < 0) {
		[self fail:@"no analysis was asked for"];
		return;
	}
	const UInt32 well = (UInt32)self.analysisClip;
	self.analysisClip = -1;
	id<FxAnalyzer> analyzer = (id<FxAnalyzer>)self.effect;
	NSError *error = nil;
	CMTimeRange range = kCMTimeRangeZero;
	const CMTimeRange input = CMTimeRangeMake(self.timeOffset, [self length]);
	if (![analyzer desiredAnalysisTimeRange:&range forInputWithTimeRange:input error:&error] || ![analyzer setupAnalysisForTimeRange:range frameDuration:self.frameDuration error:&error]) {
		[self fail:[NSString stringWithFormat:@"the analysis did not start: %@", error]];
		return;
	}
	_analysisState = kFxAnalysisState_AnalysisStarted;
	const NSInteger first = llround([self frameOfTime:range.start]);
	const NSInteger frames = llround(CMTimeGetSeconds(range.duration) / CMTimeGetSeconds(self.frameDuration));
	for (NSInteger i = 0; i < MIN(count, frames); i++) {
		const NSInteger frame = self.analysisBackward ? first + frames - 1 - i : first + i;
		const CGSize scale = CGSizeMake(_scaleX, _scaleY);
		_scaleX *= self.analysisScale;
		_scaleY *= self.analysisScale;
		FxImageTileRequest *request = [[FxImageTileRequest alloc] initWithSource:well == 0 ? kFxImageTileRequestSourceEffectClip : kFxImageTileRequestSourceParameter time:[self timeOfFrame:frame] includeFilters:YES parameterID:well];
		_analyzing = YES;
		FxImageTile *tile = [self tileForRequest:request part:[self imageRect]];
		_analyzing = NO;
		_scaleX = scale.width;
		_scaleY = scale.height;
		_refusesReads = YES;
		const BOOL analyzed = [analyzer analyzeFrame:tile atTime:[self timeOfFrame:frame] error:&error];
		_refusesReads = NO;
		if (!analyzed) {
			[self fail:[NSString stringWithFormat:@"frame %ld: %@", (long)frame, error]];
		}
		if (between != nil) {
			between(frame);
		}
	}
	_analysisState = count < frames ? kFxAnalysisState_AnalysisInterrupted : kFxAnalysisState_AnalysisCompleted;
	_writes++;
	if (![analyzer cleanupAnalysis:&error]) {
		[self fail:[NSString stringWithFormat:@"cleanupAnalysis: %@", error]];
	}
	_writes--;
}

#pragma mark - Timing

- (CMTime)length { return CMTimeMultiply(self.frameDuration, (int32_t)self.frames); }
- (void)frameDuration:(CMTime *)duration { *duration = self.frameDuration; }
- (void)sampleDuration:(CMTime *)duration { *duration = self.frameDuration; }
- (void)startTimeForEffect:(CMTime *)start { *start = self.timeOffset; }
- (void)durationTimeForEffect:(CMTime *)duration { *duration = [self length]; }
- (void)startTimeOfInputToFilter:(CMTime *)start { *start = self.timeOffset; }
- (void)durationTimeOfInputToFilter:(CMTime *)duration { *duration = [self length]; }
- (void)startTime:(CMTime *)start ofImageParameter:(UInt32)i { *start = self.timeOffset; }
- (void)durationTime:(CMTime *)duration ofImageParameter:(UInt32)i { *duration = self.wells[@(i)] != nil ? [self length] : kCMTimeZero; }
- (void)inPointTimeOfTimelineForEffect:(CMTime *)start { *start = self.timeOffset; }
- (void)outPointTimeOfTimelineForEffect:(CMTime *)end { *end = CMTimeAdd(self.timeOffset, [self length]); }
- (void)timelineTime:(CMTime *)timeline fromInputTime:(CMTime)time { *timeline = time; }
- (void)timelineTime:(CMTime *)timeline fromImageTime:(CMTime)time forParameterID:(UInt32)i { *timeline = time; }
- (void)inputTime:(CMTime *)input fromTimelineTime:(CMTime)time { *input = time; }
- (void)imageTime:(CMTime *)image forParameterID:(UInt32)i fromTimelineTime:(CMTime)time { *image = time; }
- (FxFieldOrder)fieldOrderForInputToFilter:(id<FxTileableEffect>)filter { return kFxFieldOrder_PROGRESSIVE; }
- (NSUInteger)timelineFpsNumeratorForEffect:(id<FxTileableEffect>)effect { return (NSUInteger)self.frameDuration.timescale; }
- (NSUInteger)timelineFpsDenominatorForEffect:(id<FxTileableEffect>)effect { return (NSUInteger)self.frameDuration.value; }

#pragma mark - On-screen control

// The canvas shows the image at twice its size, 10 points from the left and top, with the rows from the top.
- (void)convertPointFromSpace:(FxDrawingCoordinates)from fromX:(double)x fromY:(double)y toSpace:(FxDrawingCoordinates)to toX:(double *)outX toY:(double *)outY
{
	const double w = self.size.width * 2;
	const double h = self.size.height * 2;
	if (from == kFxDrawingCoordinates_CANVAS && to == kFxDrawingCoordinates_OBJECT) {
		*outX = (x - 10) / w;
		*outY = 1 - (y - 10) / h;
	} else if (from == kFxDrawingCoordinates_OBJECT && to == kFxDrawingCoordinates_CANVAS) {
		*outX = x * w + 10;
		*outY = (1 - y) * h + 10;
	} else {
		*outX = x;
		*outY = y;
	}
}

- (void)inputWidth:(NSUInteger *)width height:(NSUInteger *)height pixelAspectRatio:(double *)aspect
{
	*width = (NSUInteger)self.size.width;
	*height = (NSUInteger)self.size.height;
	*aspect = 1;
}

- (double)backingScaleFactor { return 1; }
- (void)setCursor:(NSCursor *)cursor {}

- (FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay
{
	return [[NSClassFromString([NSStringFromClass(self.effect.class) stringByAppendingString:@"_Overlay"]) alloc] initWithAPIManager:(id)self];
}

- (NSInteger)drag:(FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay through:(NSArray<NSValue *> *)places
{
	const CMTime time = [self timeOfFrame:self.playhead];
	NSInteger part = 0;
	BOOL update = NO;
	CGPoint at = CGPointZero;
	for (NSUInteger i = 0; i < places.count; i++) {
		const NSPoint place = places[i].pointValue;
		at = CGPointMake(place.x * 2 + 10, (self.size.height - place.y) * 2 + 10);
		if (i == 0) {
			[overlay hitTestOSCAtMousePositionX:at.x mousePositionY:at.y activePart:&part atTime:time];
		}
		_writes++;
		if (i == 0) {
			[overlay mouseDownAtPositionX:at.x positionY:at.y activePart:part modifiers:0 forceUpdate:&update atTime:time];
		} else {
			[overlay mouseDraggedAtPositionX:at.x positionY:at.y activePart:part modifiers:0 forceUpdate:&update atTime:time];
		}
		_writes--;
	}
	_writes++;
	[overlay mouseUpAtPositionX:at.x positionY:at.y activePart:part modifiers:0 forceUpdate:&update atTime:time];
	_writes--;
	return part;
}

- (FxGripTilePixels *)draw:(FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay
{
	const SInt32 width = (SInt32)self.size.width * 2 + 20;
	const SInt32 height = (SInt32)self.size.height * 2 + 20;
	const FxRect canvas = {.left = 0, .bottom = 0, .right = width, .top = height};
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:canvas pixelFormat:kCVPixelFormatType_128RGBAFloat device:_device];
	[overlay drawOSCWithWidth:width height:height activePart:0 destinationImage:tile atTime:[self timeOfFrame:self.playhead]];
	return [FxGripTilePixels pixelsOfTile:tile error:NULL];
}

#pragma mark - Render

- (FxMatrix44 *)toPixels
{
	return [FxMatrix44 stubMatrixWithScaleX:self.scaleX scaleY:self.scaleY translationX:0 translationY:0];
}

- (FxRect)imageRect
{
	return (FxRect){.left = (SInt32)floor(self.origin.x * self.scaleX + 1e-6), .bottom = (SInt32)floor(self.origin.y * self.scaleY + 1e-6), .right = (SInt32)ceil((self.origin.x + self.size.width) * self.scaleX - 1e-6), .top = (SInt32)ceil((self.origin.y + self.size.height) * self.scaleY - 1e-6)};
}

- (FxImageTile *)tile:(FxRect)bounds of:(FxRect)image
{
	FxImageTile *tile = [FxImageTile stubTileWithPixelBounds:bounds pixelFormat:kCVPixelFormatType_128RGBAFloat device:_device];
	tile.imagePixelBounds = image;
	tile.pixelTransform = [self toPixels];
	tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:1 / self.scaleX scaleY:1 / self.scaleY translationX:0 translationY:0];
	return tile;
}

- (FxImageTile *)tileForRequest:(FxImageTileRequest *)request part:(FxRect)part
{
	const FxRect image = [self imageRect];
	const double frame = [self frameOfTime:request.requestTime];
	simd_float4 (^picture)(double, double, double) = request.parameterID == 0 ? self.source : self.wells[@(request.parameterID)];
	FxImageTile *tile = nil;
	if (picture == nil) {
		tile = [[FxImageTile alloc] initWithImagePixelBounds:kFxRect_Empty tilePixelBounds:kFxRect_Empty];
	} else {
		tile = [self tile:part of:image];
		// Motion counts the rows of an analysis frame downward too, and still names a bottom-left origin.
		const BOOL mirrored = _analyzing || (self.topLeftWells && request.parameterID != 0);
		if (mirrored) {
			const double edges = image.bottom + image.top;
			tile.imageOrigin = _analyzing ? kFxImageOrigin_BOTTOM_LEFT : kFxImageOrigin_TOP_LEFT;
			tile.pixelTransform = [FxMatrix44 stubMatrixWithScaleX:self.scaleX scaleY:-self.scaleY translationX:0 translationY:edges];
			tile.inversePixelTransform = [FxMatrix44 stubMatrixWithScaleX:1 / self.scaleX scaleY:-1 / self.scaleY translationX:0 translationY:edges / self.scaleY];
		}
		FxGripTilePixels *pixels = [FxGripTilePixels pixelsForTile:tile error:NULL];
		const double sx = self.scaleX;
		const double sy = self.scaleY;
		[pixels forEachRow:^(simd_float4 *row, NSInteger left, NSInteger index, NSUInteger width) {
			// The row of a mirrored tile, and the picture's row it stands for.
			const NSInteger y = mirrored ? image.bottom + image.top - part.bottom - part.top + index : index;
			for (NSUInteger i = 0; i < width; i++) {
				row[i] = picture((left - image.left + (NSInteger)i + 0.5) / sx, (y - image.bottom + 0.5) / sy, frame);
			}
		}];
		[pixels writeToTile:tile error:NULL];
	}
	tile.imageSource = request.source;
	tile.parameterID = request.parameterID;
	tile.mediaTime = request.requestTime;
	return tile;
}

- (FxGripTilePixels *)renderFrame:(double)frame error:(NSError **)error
{
	return [self renderTime:[self timeOfFrame:frame] error:error];
}

- (FxGripTilePixels *)renderTime:(CMTime)time error:(NSError **)error
{
	NSData *state = nil;
	if (![self.effect pluginState:&state atTime:time quality:kFxQuality_HIGH error:error]) {
		return nil;
	}
	FxGripTileableEffect *renderer = self.sameObject ? self.effect : [[self.effect.class alloc] initWithAPIManager:(id)self];
	_rendering++;
	FxGripTilePixels *pixels = [self render:renderer state:state time:time error:error];
	_rendering--;
	return pixels;
}

- (FxGripTilePixels *)render:(FxGripTileableEffect *)renderer state:(NSData *)state time:(CMTime)time error:(NSError **)error
{
	NSArray<FxImageTileRequest *> *requests = nil;
	if (![renderer scheduleInputs:&requests withPluginState:state atTime:time error:error]) {
		return nil;
	}
	self.requests = requests ?: @[];
	const FxRect image = [self imageRect];
	NSMutableArray<FxImageTile *> *whole = [NSMutableArray new];
	for (FxImageTileRequest *request in self.requests) {
		[whole addObject:[self tileForRequest:request part:image]];
	}
	FxRect output = image;
	FxImageTile *destination = [self tile:image of:image];
	if (![renderer destinationImageRect:&output sourceImages:whole destinationImage:destination pluginState:state atTime:time error:error]) {
		return nil;
	}
	self.output = output;
	FxImageTile *all = [self tile:output of:output];
	FxGripTilePixels *joined = [FxGripTilePixels pixelsForTile:all error:error];
	const NSInteger count = MIN(self.tiles, output.top - output.bottom);
	for (NSInteger part = 0; part < count; part++) {
		FxRect tile = output;
		tile.bottom = output.bottom + (SInt32)((output.top - output.bottom) * part / count);
		tile.top = output.bottom + (SInt32)((output.top - output.bottom) * (part + 1) / count);
		destination = [self tile:tile of:output];
		NSMutableArray<FxImageTile *> *sources = [NSMutableArray new];
		NSMutableArray<NSValue *> *rects = [NSMutableArray new];
		for (NSUInteger i = 0; i < whole.count; i++) {
			FxRect needed = kFxRect_Empty;
			if (![renderer sourceTileRect:&needed sourceImageIndex:i sourceImages:whole destinationTileRect:tile destinationImage:destination pluginState:state atTime:time error:error]) {
				return nil;
			}
			[rects addObject:[NSValue valueWithRect:NSMakeRect(needed.left, needed.bottom, needed.right - needed.left, needed.top - needed.bottom)]];
			// The effect gets no more of an image than it asked for.
			[sources addObject:whole[i].ioSurface == nil ? whole[i] : [self tileForRequest:self.requests[i] part:needed]];
		}
		self.sourceRects = rects;
		if (![renderer renderDestinationImage:destination sourceImages:sources pluginState:state atTime:time error:error]) {
			return nil;
		}
		FxGripTilePixels *pixels = [FxGripTilePixels pixelsOfTile:destination error:error];
		for (NSInteger y = tile.bottom; y < tile.top; y++) {
			for (NSInteger x = tile.left; x < tile.right; x++) {
				joined.pixels[(y - output.bottom) * (NSInteger)(joined.rowBytes / sizeof(simd_float4)) + x - output.left] = [pixels pixelAtX:x y:y];
			}
		}
	}
	return joined;
}

@end
