/*!
	@file       FxGripEffectHost.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripEffectHost
	@abstract   Implements the exported host-service resolvers for FxGripEffectHost.
	@discussion Introduced in FxGrip 0.1.0. The meta manager and parameter data resolve in two
	            steps: the host's own member when it answers, else a resolve notification whose
	            owning observer supplies the service. The resolvers use runtime dispatch so a
	            host that lacks the member incurs no link-time dependency.
*/

#import "FxGripEffectHost.h"
#import "FxGripTileableEffect+Notifications.h"
#import "FxGripTileableEffect+Parameters.h"
#import "FxGripParameter.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import <BEFoundation/NSPriorityNotificationCenter.h>
#import "FxGrip_ARC.h"

/*! The two-step service resolution: the host's own member, else a resolve notification. */
// The host may implement these through the meta and parameter-data extensions. Declaring them
// locally keeps the selectors visible without importing the extension headers, which would
// reverse the dependency this seam exists to avoid.
@protocol __FxGripHostServices <NSObject>
@optional
@property (readonly, nullable, nonatomic) FxGripMetaManager *meta;
@property (readonly, nonatomic) BOOL hasMeta;
@property (readonly, nullable, nonatomic) FxGripParameterData *parameterData;
@end

static id _Nullable FxGripHostResolveService(id<FxGripEffectHost> _Nullable host,
											 SEL member,
											 NSNotificationName name)
{
	if (host == nil) {
		return nil;
	}
	if ([host respondsToSelector:member]) {
		IMP imp = [(NSObject *)host methodForSelector:member];
		id (*getter)(id, SEL) = (id (*)(id, SEL))imp;
		return getter(host, member);
	}
	NSMutableDictionary *userInfo = @{}.mutableCopy;
	[host.notifier postNotificationName:name object:host userInfo:userInfo];
	return userInfo[FxGripTileableEffectResolvedObjectKey];
}

FxGripMetaManager * _Nullable FxGripHostMeta(id<FxGripEffectHost> _Nullable host)
{
	return FxGripHostResolveService(host, @selector(meta), FxGripTileableEffectResolveMetaName);
}

BOOL FxGripHostHasMeta(id<FxGripEffectHost> _Nullable host)
{
	if ([host respondsToSelector:@selector(hasMeta)]) {
		BOOL (*getter)(id, SEL) = (BOOL (*)(id, SEL))[(NSObject *)host methodForSelector:@selector(hasMeta)];
		return getter(host, @selector(hasMeta));
	}
	return FxGripHostMeta(host) != nil;
}

FxGripParameterData * _Nullable FxGripHostParameterData(id<FxGripEffectHost> _Nullable host)
{
	return FxGripHostResolveService(host, @selector(parameterData),
									FxGripTileableEffectResolveParameterDataName);
}

FxParameterType FxGripHostParameterType(id<FxGripEffectHost> _Nullable host, FxParameterId parameterID)
{
	// A non-positive subscript walks the host roster by ordinal, so ID 0 never reaches it.
	if (host == nil || parameterID == 0) {
		return FxParameterType_None;
	}
	if ([host respondsToSelector:@selector(objectAtIndexedSubscript:)]) {
		id<FxGripParameter> parameter = [host objectAtIndexedSubscript:(NSInteger)parameterID];
		if (parameter != nil) {
			return parameter.parameterType;
		}
	}
	NSDictionary *configuration = FxGripHostConfigurationForParameter(host, parameterID);
	return configuration ? configuration.parameterType : FxParameterType_None;
}

Class _Nullable FxGripHostParameterClass(id<FxGripEffectHost> _Nullable host, FxParameterId parameterID)
{
	if (host == nil || parameterID == 0) {
		return Nil;
	}
	if ([host respondsToSelector:@selector(objectAtIndexedSubscript:)]) {
		NSObject *parameter = (NSObject *)[host objectAtIndexedSubscript:(NSInteger)parameterID];
		if (parameter != nil) {
			return parameter.class;
		}
	}
	if (![host respondsToSelector:@selector(parameterClassWithType:)]) {
		return Nil;
	}
	return [(FxGripTileableEffect *)host parameterClassWithType:FxGripHostParameterType(host, parameterID)];
}

FxParameterType FxGripHostParameterControlType(id<FxGripEffectHost> _Nullable host, FxParameterId parameterID)
{
	FxParameterType type = FxGripHostParameterType(host, parameterID);
	if (type <= FxParameterType_Group) {
		return type;
	}
	Class parameterClass = FxGripHostParameterClass(host, parameterID);
	// The root classes have no type of their own.
	for (Class candidate = parameterClass; candidate != Nil && candidate != FxGripParameter.class
		 && [candidate isSubclassOfClass:FxGripParameter.class]; candidate = [candidate superclass]) {
		FxParameterType controlType = [candidate parameterType];
		if (controlType > FxParameterType_None && controlType <= FxParameterType_Group) {
			return controlType;
		}
	}
	return type;
}
