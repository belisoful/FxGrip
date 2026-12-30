/*!
	@file       FxGripTileableEffect+CustomUI.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffect+CustomUI
	@abstract   Implements custom parameter view creation for the effect.
	@discussion Introduced in FxGrip 0.1.0. The host calls createViewForParameterID: for each
	            parameter flagged for custom UI. The view comes from the parameter's
	            newParameterView and is attached to an unattached parameter.
*/

#import "FxGripTileableEffect+CustomUI.h"
#import "FxGripTileableEffect+Parameters.h"
#import "FxGripParameter.h"
#import "FxGripAPIAccessing.h"
#import "FxGripCustomViewDataDelegate.h"
#import "FxGripOOBParameterAccess.h"
#import "FxGrip_ARC.h"

/*! Declared for the host callbacks a category answers; FxGripTileableEffect.m implements it. */
@interface FxGripTileableEffect (FxGripDuplicatedInstance)
- (void)fxg_prepareDuplicatedInstance;
@end

/*!
	@abstract	The category that creates and attaches custom parameter views.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripTileableEffect (CustomUI)

/*!
	@method		createViewForParameterID:
	@abstract	Creates the custom view for a parameter and attaches it to the parameter.
	@param		parameterID	The parameter flagged for custom UI.
	@return		The parameter's custom view, or nil when its class provides none.
	@discussion	Introduced in FxGrip 0.1.0. The view comes from the parameter's newParameterView. A
				parameter that attaches a view of its own there keeps it, and any other receives the
				created one, which takes the place of an earlier view. The view then shows the stored
				value when the parameter's class says so in viewShowsStoredValue. */
- (NSView *_Nullable)createViewForParameterID:(UInt32)parameterID
{
	[self fxg_prepareDuplicatedInstance];
	id parameter = self[(NSInteger)parameterID];
	if (![parameter respondsToSelector:@selector(newParameterView)]) {
		return nil;
	}
	NSView *earlier = [parameter respondsToSelector:@selector(customView)] ? [parameter customView] : nil;
	NSView *view = [parameter newParameterView];
	if (view == nil) {
		NSLog(@"%s Error: parameter %u is flagged for custom UI and provides no view.", __func__, parameterID);
		return nil;
	}
	// A parameter that wraps its delegate view (the divider's box inside its container)
	// attaches the wrapped view itself; any other gets the returned one.
	if ([parameter respondsToSelector:@selector(attachCustomView:)]
		&& [parameter respondsToSelector:@selector(customView)]
		&& [parameter customView] == earlier) {
		[parameter attachCustomView:view];
	}
	if ([[parameter class] respondsToSelector:@selector(viewShowsStoredValue)] && [[parameter class] viewShowsStoredValue]) {
		[self fxg_showStoredValueOfParameter:parameterID];
	}
	return view;
}

/*! Shows a parameter's stored value in its view. The read needs an action of its own, and the host is
	still in its call for the view, so it happens after that call. */
- (void)fxg_showStoredValueOfParameter:(FxParameterId)parameterID
{
	__weak FxGripTileableEffect *weakSelf = self;
	dispatch_async(dispatch_get_main_queue(), ^{
		FxGripTileableEffect *effect = weakSelf;
		if (effect == nil) {
			return;
		}
		FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:effect];
		NSObject<NSSecureCoding, NSCopying> *value = nil;
		[effect.apiManager.paramGetAPIv6 getCustomParameterValue:&value
												   fromParameter:parameterID
														  atTime:access != nil ? access.currentTime : kCMTimeZero];
		[access endAction];
		[effect fxg_showCustomValue:value ofParameter:parameterID];
	});
}

- (void)fxg_showCustomValue:(nullable NSObject<NSSecureCoding, NSCopying> *)value ofParameter:(FxParameterId)parameterID
{
	id parameter = value != nil ? self.parameters[@(parameterID)] : nil;
	if (![parameter respondsToSelector:@selector(customView)] || [parameter customView] == nil) {
		return;
	}
	if (NSThread.isMainThread) {
		[self fxg_updateViewsOfParameter:parameter value:value];
		return;
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		[self fxg_updateViewsOfParameter:parameter value:value];
	});
}

/*! Hands the parameters that have a view in a container their values at the host's current time, unless the views show
	that time already. Returns the time the views show. Main thread. */
- (CMTime)fxg_showValuesInView:(nonnull NSView *)container unlessShownAtTime:(CMTime)shownTime
{
	NSMutableArray<FxGripParameter *> *shown = [NSMutableArray array];
	for (FxGripParameter *parameter in self.parameters.allValues) {
		if (![parameter respondsToSelector:@selector(customViews)] || ![parameter.class viewShowsStoredValue]) {
			continue;
		}
		for (NSView *view in parameter.customViews) {
			if ([view isDescendantOf:container]) {
				[shown addObject:parameter];
				break;
			}
		}
	}
	if (shown.count == 0) {
		return shownTime;
	}
	NSMutableDictionary<NSNumber *, NSObject<NSSecureCoding, NSCopying> *> *values = [NSMutableDictionary dictionary];
	// Outside an action, Motion keeps giving an effect that is not selected an earlier time.
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:self];
	const CMTime time = access.currentTime;
	if (!CMTIME_IS_VALID(time) || (CMTIME_IS_VALID(shownTime) && CMTimeCompare(time, shownTime) == 0)) {
		[access endAction];
		return shownTime;
	}
	for (FxGripParameter *parameter in shown) {
		NSObject<NSSecureCoding, NSCopying> *value = nil;
		if ([self.apiManager.paramGetAPIv6 getCustomParameterValue:&value fromParameter:parameter.parameterID atTime:time] && value != nil) {
			values[@(parameter.parameterID)] = value;
		}
	}
	[access endAction];
	for (FxGripParameter *parameter in shown) {
		NSObject<NSSecureCoding, NSCopying> *value = values[@(parameter.parameterID)];
		if (value != nil) {
			[self fxg_updateViewsOfParameter:parameter value:value];
		}
	}
	return time;
}

/*! Hands a value to every view of a parameter, the one in the plug-in's window included. Main thread. */
- (void)fxg_updateViewsOfParameter:(id)parameter value:(nonnull NSObject<NSSecureCoding, NSCopying> *)value
{
	NSView *latest = [parameter customView];
	NSArray<NSView *> *views = latest != nil ? @[latest] : @[];
	if ([parameter respondsToSelector:@selector(customViews)]) {
		views = [parameter customViews];
	}
	for (NSView *view in views) {
		if ([view respondsToSelector:@selector(updateFromCustomData:)]) {
			[(id<FxGripCustomViewDataDelegate>)view updateFromCustomData:value];
		}
	}
}

@end
