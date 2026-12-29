/*!
	@file       FxGripCurveSetParameter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripCurveSetParameter
	@abstract   Implements the custom parameter that holds a set of curves with their editor.
	@discussion Introduced in FxGrip 0.1.0. The class converts a curve set to and from the property list of a record or a preset, and builds the editor from the channels of the record.
*/

#import "FxGripCurveSetParameter.h"
#import "FxGripCurveSetEditorView.h"
#import "FxGripParameterFlags.h"
#import "NSDictionary+FxGripTileableEffect.h"

/*! The number under a key, or a default. */
static NSInteger FxGripCurveSetInteger(NSDictionary *dictionary, NSString *key, NSInteger defaultValue)
{
	NSNumber *number = dictionary[key];
	return [number isKindOfClass:NSNumber.class] ? number.integerValue : defaultValue;
}

/*!
	@abstract	The custom parameter whose value is an FxGripCurveSetData.
	@discussion	Introduced in FxGrip 0.1.0. */
@implementation FxGripCurveSetParameter

+ (nullable NSString *)parameterTypeString
{
	return kFxParameterType_Curves;
}

+ (FxParameterType)parameterType
{
	return FxParameterType_Curves;
}

+ (NSSet<Class> *_Nullable)customValueClasses
{
	return [NSSet setWithObject:FxGripCurveSetData.class];
}

/*! The channels of a record, each with a key. */
+ (nonnull NSArray<NSDictionary *> *)channelsOfParameter:(nonnull NSDictionary *)parameter
{
	NSArray *declared = parameter[kFxGripCurveSetKey_Channels];
	NSMutableArray<NSDictionary *> *channels = [NSMutableArray array];
	for (NSDictionary *channel in [declared isKindOfClass:NSArray.class] ? declared : @[]) {
		if ([channel isKindOfClass:NSDictionary.class] && [channel[kFxGripCurveSetKey_Key] isKindOfClass:NSString.class]) {
			[channels addObject:channel];
		}
	}
	if (channels.count > 0) {
		return channels;
	}
	return @[
		@{kFxGripCurveSetKey_Key: @"luma", kFxGripCurveSetKey_Background: @(FxGripCurveBackgroundLumaRamp)},
		@{kFxGripCurveSetKey_Key: @"red", kFxGripCurveSetKey_Background: @(FxGripCurveBackgroundRedRamp)},
		@{kFxGripCurveSetKey_Key: @"green", kFxGripCurveSetKey_Background: @(FxGripCurveBackgroundGreenRamp)},
		@{kFxGripCurveSetKey_Key: @"blue", kFxGripCurveSetKey_Background: @(FxGripCurveBackgroundBlueRamp)},
	];
}

/*! Adds the flags of a control with a view of the inspector's full width. */
+ (BOOL)addParameter:(nonnull NSDictionary *)parameter toEffect:(nonnull id<FxGripEffectHost>)effect
{
	NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:parameter];
	record[kFxParameterProperty_Flags] = @(parameter.parameterFlags | kFxParameterFlag_CUSTOM_UI | kFxParameterFlag_USE_FULL_VIEW_WIDTH);
	return [super addParameter:record toEffect:effect];
}

+ (nullable NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(nonnull NSDictionary *)parameter
{
	NSDictionary *declared = parameter[kFxParameterProperty_Default];
	if (![declared isKindOfClass:NSDictionary.class] || [declared isKindOfClass:FxGripCurveSetData.class]) {
		return [super defaultCustomValueForParameter:parameter] ?: [FxGripCurveSetData new];
	}
	// Bare points belong to a curve of the channel's role and domain.
	NSMutableDictionary *curves = [NSMutableDictionary dictionaryWithDictionary:declared];
	for (NSDictionary *channel in [self channelsOfParameter:parameter]) {
		NSString *key = channel[kFxGripCurveSetKey_Key];
		if ([curves[key] isKindOfClass:NSArray.class]) {
			NSMutableDictionary *curve = [NSMutableDictionary dictionaryWithObject:curves[key] forKey:kFxGripCurveSetKey_Points];
			curve[kFxGripCurveSetKey_Role] = channel[kFxGripCurveSetKey_Role];
			curve[kFxGripCurveSetKey_Domain] = channel[kFxGripCurveSetKey_Domain];
			curves[key] = curve;
		}
	}
	return [self customValueWithPropertyList:curves] ?: [FxGripCurveSetData new];
}

/*! The curve for a value of the set's property list, or nil. */
+ (nullable FxGripCurveData *)curveWithPropertyList:(nullable id)propertyList
{
	if ([propertyList isKindOfClass:FxGripCurveData.class]) {
		return propertyList;
	}
	NSDictionary *dictionary = [propertyList isKindOfClass:NSDictionary.class] ? propertyList : nil;
	NSArray *points = dictionary != nil ? dictionary[kFxGripCurveSetKey_Points] : propertyList;
	if (![points isKindOfClass:NSArray.class]) {
		return nil;
	}
	NSMutableData *buffer = [NSMutableData data];
	for (NSArray *pair in points) {
		if (![pair isKindOfClass:NSArray.class] || pair.count != 2
			|| ![pair[0] respondsToSelector:@selector(doubleValue)] || ![pair[1] respondsToSelector:@selector(doubleValue)]) {
			return nil;
		}
		const CGPoint point = CGPointMake([pair[0] doubleValue], [pair[1] doubleValue]);
		[buffer appendBytes:&point length:sizeof(point)];
	}
	return [FxGripCurveData curveWithPoints:buffer.bytes count:points.count
									   role:(FxGripCurveRole)FxGripCurveSetInteger(dictionary, kFxGripCurveSetKey_Role, FxGripCurveRoleRemap)
									 domain:(FxGripCurveDomain)FxGripCurveSetInteger(dictionary, kFxGripCurveSetKey_Domain, FxGripCurveDomainLinear)];
}

/*! @abstract The set a dictionary of curves names, or the set itself. A neutral curve stays in the set, so a preset can put one over another. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)customValueWithPropertyList:(nonnull id)propertyList
{
	if ([propertyList isKindOfClass:FxGripCurveSetData.class]) {
		return propertyList;
	}
	if (![propertyList isKindOfClass:NSDictionary.class]) {
		return nil;
	}
	FxGripCurveSetData *set = [FxGripCurveSetData new];
	for (NSString *key in (NSDictionary *)propertyList) {
		FxGripCurveData *curve = [self curveWithPropertyList:propertyList[key]];
		if (curve == nil) {
			return nil;
		}
		set[key] = curve;
	}
	return set;
}

/*! @abstract The dictionary of curves for a set. */
+ (nullable id)propertyListWithCustomValue:(nonnull NSObject<NSSecureCoding, NSCopying> *)value
{
	if (![value isKindOfClass:FxGripCurveSetData.class]) {
		return nil;
	}
	FxGripCurveSetData *set = (FxGripCurveSetData *)value;
	NSMutableDictionary *curves = [NSMutableDictionary dictionary];
	for (NSString *key in set.curveKeys) {
		FxGripCurveData *curve = [set curveForKey:key];
		NSMutableArray *points = [NSMutableArray arrayWithCapacity:curve.pointCount];
		for (NSUInteger index = 0; index < curve.pointCount; index++) {
			const CGPoint point = [curve pointAtIndex:index];
			[points addObject:@[@(point.x), @(point.y)]];
		}
		curves[key] = @{kFxGripCurveSetKey_Points: points, kFxGripCurveSetKey_Role: @(curve.role), kFxGripCurveSetKey_Domain: @(curve.domain)};
	}
	return curves;
}

/*! @abstract The editor, with a strip for each channel of the record and the current curves. */
- (NSView *_Nullable)newParameterView
{
	FxGripCurveSetEditorView *view = [FxGripCurveSetEditorView.alloc initWithFrame:NSMakeRect(0, 0, 300, 100)];
	view.parameterEffect = self.effect;
	view.parameterID = self.parameterID;
	NSDictionary *record = FxGripHostConfigurationForParameter(self.effect, self.parameterID) ?: _data;
	for (NSDictionary *channel in [self.class channelsOfParameter:record]) {
		NSString *key = channel[kFxGripCurveSetKey_Key];
		NSString *title = channel[kFxGripCurveSetKey_Title];
		[view addEditorForKey:key
						title:[title isKindOfClass:NSString.class] ? title : key.capitalizedString
						 role:(FxGripCurveRole)FxGripCurveSetInteger(channel, kFxGripCurveSetKey_Role, FxGripCurveRoleRemap)
					   domain:(FxGripCurveDomain)FxGripCurveSetInteger(channel, kFxGripCurveSetKey_Domain, FxGripCurveDomainLinear)
				   background:(FxGripCurveBackground)FxGripCurveSetInteger(channel, kFxGripCurveSetKey_Background, FxGripCurveBackgroundGrid)];
	}
	[view updateFromCustomData:(NSObject<NSSecureCoding, NSCopying> *)self.value];
	return view;
}

@end
