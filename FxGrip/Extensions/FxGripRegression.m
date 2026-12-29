/*!
	@file       FxGripRegression.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripRegression
	@abstract   Implements the DEBUG-only plist validation pass.
	@discussion Introduced in FxGrip 0.1.0. The pass runs on load, checking the plugin UUID and version
	            and reporting each problem without blocking the load.
*/

#import "FxGripRegression.h"
#import "FxGripTileableEffect.h"
#import "FxGripTileableEffect+Extensions.h"
#import "FxGripTileableEffect+Notifications.h"
#import "NSDictionary+FxGripTileableEffect.h"

#import "FxGripDynamicParameterAPI_v4.h"
#import <BEFoundation/NSString+BExtension.h>
#import <BEFoundation/NSNotification+MutableUserInfo.h>

/*!
	@abstract   Validates a plugin's plist properties at load time.
	@discussion Introduced in FxGrip 0.1.0. A DEBUG-only pass that reports problems; it never
				blocks the plugin from loading. It checks:
				- the plist UUID string parses as a UUID and the effect's resolved pluginUUID
				  is present;
				- the version is an integer Number, warning when it is a digit String and
				  reporting an error for any other value;
				- the parameter records of the effect and its extensions.
*/
@implementation FxGripRegression


/*!
	@method		extLoadWithEffect:
	@abstract	Runs the UUID and version validation checks on load.
	@return		YES once the extension binds, whatever the checks report.
	@discussion	Introduced in FxGrip 0.1.0. Both checks report and continue. */
- (BOOL)extLoadWithEffect:(id<FxGripTileableEffect>)effect
{
	if(![super extLoadWithEffect:effect]) {
		return NO;
	}

	// Both checks report and continue: the pass never blocks the plugin from loading.
	[self validatePluginUUID:effect];
	[self validatePluginVersion:effect];

	return YES;
}

/*! The records are checked after every other extension added its own. */
- (NSInteger)ncPriority:(nullable NSNotificationName)aName
{
	NSInteger priority = [super ncPriority:aName];
	return [aName isEqualToString:FxGripTileableEffectAddParametersName] ? priority + 1000 : priority;
}

- (void)extAddParameters:(nonnull NSNotification *)notification
{
	for (NSString *problem in [self.class problemsOfParameters:notification.userInfo.fxEffectParameters ?: @[]]) {
		NSLog(@"🚨 Plugin UUID %@: %@", self.effect.pluginUUID, problem);
	}
}

+ (nonnull NSArray<NSString*> *)problemsOfParameters:(nonnull NSArray<NSDictionary*> *)parameters
{
	NSMutableArray<NSString*> *problems = [NSMutableArray array];
	NSMutableDictionary<NSNumber*, NSDictionary*> *records = [NSMutableDictionary dictionaryWithCapacity:parameters.count];
	for (NSDictionary *parameter in parameters) {
		NSNumber *pid = parameter[kFxParameterProperty_Id];
		NSString *name = [NSString stringWithFormat:@"parameter %@ \"%@\"", pid, parameter[kFxParameterProperty_Name]];
		if (![pid isKindOfClass:NSNumber.class] || pid.longLongValue < 1 || pid.longLongValue > kFxParameterId_Maximum) {
			[problems addObject:[name stringByAppendingFormat:@" has an ID outside 1 to %d.", kFxParameterId_Maximum]];
			continue;
		}
		if (![parameter[kFxParameterProperty_Name] isKindOfClass:NSString.class]) {
			[problems addObject:[name stringByAppendingString:@" has no name."]];
		}
		if (records[pid] != nil) {
			[problems addObject:[name stringByAppendingFormat:@" has the ID of \"%@\", so only the later record counts.", records[pid][kFxParameterProperty_Name]]];
		}
		records[pid] = parameter;
	}
	for (NSDictionary *parameter in parameters) {
		NSNumber *parent = parameter[kFxParameterProperty_ParentId];
		if (![parent isKindOfClass:NSNumber.class] || parent.unsignedIntValue == kFxParameterId_TopLevelGroup) {
			continue;
		}
		if (records[parent] == nil || records[parent].parameterType != FxParameterType_Group) {
			[problems addObject:[NSString stringWithFormat:@"parameter %@ \"%@\" has the parent %@, which is no group. The parameter is not created.",
								 parameter[kFxParameterProperty_Id], parameter[kFxParameterProperty_Name], parent]];
		}
	}
	return problems;
}

/*! Reports when either the plist UUID string does not parse or the resolved pluginUUID is
	absent. Returns YES when both are valid. */
- (BOOL)validatePluginUUID:(nonnull id<FxGripTileableEffect>)effect
{
	NSString *uuidString = effect.pluginProperties[kProPlugPlugIn_UuidProperty];
	NSUUID *parsedUUID = [uuidString isKindOfClass:NSString.class] ? [NSUUID.alloc initWithUUIDString:uuidString] : nil;

	NSString *resolvedUUID = effect.pluginUUID;
	BOOL hasResolvedUUID = [resolvedUUID isKindOfClass:NSString.class] && resolvedUUID.length > 0;

	if (parsedUUID && hasResolvedUUID) {
		return YES;
	}

	NSLog(@"🚨 Plugin %@ of class %@ does not have a valid UUID '%@'. A qualified UUID can be generated on the command line with `uuidgen`. Or you can use this new valid UUID: %@",
		  effect.pluginProperties[kProPlugPlugIn_DisplayNameProperty],
		  effect.pluginProperties[kProPlugPlugIn_ClassNameProperty],
		  [uuidString isKindOfClass:NSString.class] ? uuidString : @"(null)",
		  NSUUID.UUID.UUIDString);
	return NO;
}

/*! Reports when the version is not an integer Number. A digit String is accepted with a
	warning; any other value is an error. Returns YES when the version is a usable integer. */
- (BOOL)validatePluginVersion:(nonnull id<FxGripTileableEffect>)effect
{
	id version = effect.pluginProperties[kProPlugPlugIn_VersionProperty];
	if ([version isKindOfClass:NSNumber.class]) {
		return YES;
	}

	if ([version isKindOfClass:NSString.class] && [(NSString *)version isDigits]) {
		NSLog(@"⚠️ Plugin UUID %@ is using a String (value: %@) for the version instead of the preferred integer Number.", effect.pluginUUID, version);
		return YES;
	}

	// A non-digit String or any other type cannot be handled. -description answers on every
	// object, so an array or dictionary version reports instead of crashing.
	NSLog(@"🚨 Plugin UUID %@ is using version '%@' but versioning can only handle an integer for the version.", effect.pluginUUID, [version description]);
	return NO;
}

@end




/*!
	@abstract	The effect-side accessors for the regression extension.
	@discussion	Introduced in FxGrip 0.1.0. isRegression reads the plugin property that gates the
				extension.
*/
@implementation FxGripTileableEffect (Regression)

- (FxGripRegression*)regression
{
	return [self extensionForClass:FxGripRegression.class];
}

- (BOOL)isRegression
{
	return self.pluginProperties.pluginRegression;
}


- (nonnull FxGripRegression*)newRegressionExtension
{
	return [FxGripRegression.alloc init];
}

@end
