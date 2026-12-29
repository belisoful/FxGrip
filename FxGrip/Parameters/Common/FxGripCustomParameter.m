/*!
	@file       FxGripCustomParameter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripCustomParameter
	@abstract   Implements the parameter model for a host custom parameter that stores a coded object.
	@discussion Introduced in FxGrip 0.1.0. The class registers a custom parameter through the parameter-creation API and reads and writes its coded value at a render time. The shared method bodies come from FxGripCustomParameterLibrary.m through a textual include.
*/

#import "FxGripCustomParameter.h"
#import "FxGripParameter+Protected.h"
#import "FxGripTileableEffect.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripInterpolatingDictionary.h"
#import <BEFoundation/NSDictionary+BExtension.h>
#import <BEFoundation/BEMutable.h>
#import "NSCoder+FxPlug.h"
#import "FxGripOOBParameterAccess.h"

/*!
	@abstract	The parameter model for a host custom parameter.
	@discussion	Introduced in FxGrip 0.1.0. The class registers a custom parameter, populates its permitted data classes, and reads, writes, and encodes its coded value.
*/
@implementation FxGripCustomParameter
{
	BOOL _editing;
}

/*!
	@method		initWithDictionary:effect:
	@abstract	Initializes the parameter and populates the ordered set of permitted data classes.
	@param		dictionary	The parameter configuration dictionary.
	@param		effect		The host that owns the parameter. */
-(instancetype _Nullable) initWithDictionary:(NSDictionary*_Nonnull)dictionary effect:(nonnull id<FxGripEffectHost>)effect
{
	self = [super initWithDictionary:dictionary effect:effect];
	if(self) {
		_dataClasses = [NSOrderedSet orderedSetWithArray:@[
			[FxGripDictionary class],
			[FxGripInterpolatingDictionary class],
			[NSMutableDictionary class],
			[NSDictionary class],
			[NSMutableArray class],
			[NSArray class],
			[NSMutableString class],
			[NSString class],
			[NSMutableSet class],
			[NSSet class],
			[NSMutableOrderedSet class],
			[NSOrderedSet class],
			[NSMutableIndexSet class],
			[NSIndexSet class],
			[NSNumber class],
			[NSDecimalNumber class],
			[NSColor class],
			[NSDate class],
			[NSMutableData class],
			[NSData class],
			[NSValue class],
			[NSMutableCharacterSet class],
			[NSCharacterSet class],
			[NSNull class],
			[NSURL class],
			[NSUUID class]
		 ]].set;
	}
	return self;
}

#include "FxGripCustomParameterLibrary.m"

/*! @abstract The record's declared default, converted by customValueWithPropertyList:, or nil. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(nonnull NSDictionary *)parameter
{
	id declared = parameter.parameterDefaultValue;
	return declared != nil ? [self customValueWithPropertyList:declared] : nil;
}

- (BOOL)writeValue:(id<NSSecureCoding, NSCopying> _Nullable)value atTime:(CMTime)renderTime
{
	self.error = nil;
	[self setValue:value atTime:renderTime];
	return self.error == nil;
}

#pragma mark Edits from a view

- (BOOL)beginEditNamed:(nullable NSString *)name
{
	id<FxUndoAPI> undoAPI = self.effect.apiManager.undoAPIv1;
	if (_editing || undoAPI == nil) {
		return NO;
	}
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:self.effect];
	_editing = [undoAPI startUndoGroup:name ?: self.parameterName ?: @""];
	[access endAction];
	return _editing;
}

- (BOOL)editValue:(id<NSSecureCoding, NSCopying> _Nullable)value
{
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:self.effect];
	BOOL written = [self writeValue:value atTime:access != nil ? access.currentTime : kCMTimeZero];
	[access endAction];
	return written;
}

- (void)endEdit
{
	if (!_editing) {
		return;
	}
	_editing = NO;
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:self.effect];
	[self.effect.apiManager.undoAPIv1 endUndoGroup];
	[access endAction];
}


/*! @abstract The property list itself, a dictionary as a mutable copy. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)customValueWithPropertyList:(nonnull id)propertyList
{
	// An FxGripDictionary keeps its class. A plain dictionary is mutable, as an empty value is.
	if ([propertyList isKindOfClass:NSDictionary.class] && ![propertyList isKindOfClass:FxGripDictionary.class]) {
		return [(NSDictionary *)propertyList mutableCopyRecursive];
	}
	return [propertyList conformsToProtocol:@protocol(NSSecureCoding)] && [propertyList conformsToProtocol:@protocol(NSCopying)]
		? propertyList : nil;
}

/*! @abstract The value itself when it is a property list, or nil. */
+ (nullable id)propertyListWithCustomValue:(nonnull NSObject<NSSecureCoding, NSCopying> *)value
{
	return [NSPropertyListSerialization propertyList:value isValidForFormat:NSPropertyListXMLFormat_v1_0] ? value : nil;
}



/*!
	@method		initializeCustomData:parameterID:
	@abstract	Seeds the default custom value for a parameter.
	@param		customDefaultValue	An out pointer the subclass sets to the seed value.
	@param		parameterID			The parameter being initialized.
	@discussion	Introduced in FxGrip 0.1.0. The base implementation performs no work. A subclass overrides it to initialize a custom data object, such as an FxGripInterpolatingDictionary. */
- (void)initializeCustomData:(NSObject<NSSecureCoding, NSCopying>* _Nullable * _Nonnull)customDefaultValue parameterID:(FxParameterId)parameterID
{
	//Sub classes can initialize any custom data here.
	//	eg. if the CustomData class is FxGripInterpolatingDictionary, this is where to init its values
	
	//set *customDefaultValue
}

@end
