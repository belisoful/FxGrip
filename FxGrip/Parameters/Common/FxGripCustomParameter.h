/*!
	@file       FxGripCustomParameter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripCustomParameter
	@abstract   The parameter model for a host custom parameter that stores an arbitrary coded object.
	@discussion Introduced in FxGrip 0.1.0. The class registers a custom parameter whose value is an object conforming to NSSecureCoding and NSCopying. It reads and writes the value at a render time. It conforms to FxGripStateParameter and encodes the value into the FxPlug plugin-state coder. A subclass overrides initializeCustomData:parameterID: to seed the default value.
*/

#ifndef FxGripCustomParameter_h
#define FxGripCustomParameter_h

#import <FxGrip/FxGripParameter.h>

/*!
	@protocol	FxGripCustomParameter
	@abstract	The interface a custom parameter exposes for its coded value.
	@discussion	Introduced in FxGrip 0.1.0. The protocol declares the set of permitted data classes and value access at a render time and at time zero.
*/
@protocol FxGripCustomParameter <FxGripParameter>
/*! @abstract The classes the custom value is permitted to be an instance of. */
@property (readonly) NSSet<Class> * _Nonnull dataClasses;

/*! @abstract Reads the custom value at time zero. */
- (id<NSSecureCoding, NSCopying> _Nullable)value;
/*! @abstract Reads the custom value at a render time. */
- (id<NSSecureCoding, NSCopying> _Nullable)valueAtTime:(CMTime)renderTime;
/*! @abstract Writes the custom value at time zero. */
- (void)setValue:(id<NSSecureCoding, NSCopying> _Nullable)value;
/*! @abstract Writes the custom value at a render time. */
- (void)setValue:(id<NSSecureCoding, NSCopying> _Nullable)value atTime:(CMTime)renderTime;

@end



/*!
	@class		FxGripCustomParameter
	@abstract	The parameter model for a host custom parameter.
	@discussion	Introduced in FxGrip 0.1.0. The class maps the declared configuration to a host custom parameter and exposes its coded value at a render time.
*/
@interface FxGripCustomParameter :
FxGripParameter <FxGripCustomParameter, FxGripStateParameter>

/*!
	@method		initWithDictionary:effect:
	@abstract	Initializes the parameter and populates the permitted data classes.
	@param		dictionary	The parameter configuration dictionary.
	@param		effect		The host that owns the parameter. */
-(instancetype _Nullable) initWithDictionary:(NSDictionary*_Nonnull)dictionary effect:(id<FxGripEffectHost>_Nonnull)effect;

/*! @abstract The FxPlug type key string this class registers. */
+ (nullable NSString*)parameterTypeString;
/*! @abstract The FxParameterType this class registers. */
+ (FxParameterType)parameterType;
/*!
	@method		defaultCustomValueForParameter:
	@abstract	The value a new custom parameter starts with.
	@param		parameter	The parameter configuration dictionary.
	@return		The default value, or nil for an empty mutable dictionary.
	@discussion	Introduced in FxGrip 0.1.0. addParameter:toEffect: calls this once for each parameter
				it creates and hands the value to the host. The base passes the record's `default` to
				customValueWithPropertyList:, and returns nil for a record without one. A subclass whose
				value is an object of its own class overrides either method, so the parameter never holds
				a value of another class. customValueClasses names the class for decoding. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(nonnull NSDictionary *)parameter;

/*!
	@method		customValueWithPropertyList:
	@abstract	The custom value for what a record's `default` or a preset holds.
	@param		propertyList	A property list, or a value that is already of the parameter's class.
	@return		The value, or nil when the argument does not describe one.
	@discussion	Introduced in FxGrip 0.1.0. The base returns the argument, and a mutable copy of a
				dictionary. A subclass whose value is an object of its own class overrides this to read
				its property-list form, and returns an object of that class as it is. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)customValueWithPropertyList:(nonnull id)propertyList;

/*!
	@method		propertyListWithCustomValue:
	@abstract	The property-list form of a custom value, for a preset file.
	@param		value	A value of the parameter.
	@return		The property list, or nil when the value has none.
	@discussion	Introduced in FxGrip 0.1.0. The base returns a value that is a property list as it is, and
				nil for any other. A subclass overrides this with the inverse of
				customValueWithPropertyList:. A value without a property-list form is not part of the
				preset that generatePreset:fromLabel: makes, except in a plain `custom` parameter. */
+ (nullable id)propertyListWithCustomValue:(nonnull NSObject<NSSecureCoding, NSCopying> *)value;

/*!
	@method		addParameter:toEffect:
	@abstract	Registers the custom parameter with the effect's host.
	@param		parameter	The parameter configuration dictionary.
	@param		effect		The host that receives the parameter.
	@return		YES when the host creates the parameter.
	@discussion	Introduced in FxGrip 0.1.0. The initial value is defaultCustomValueForParameter:, or an
				empty mutable dictionary when that returns nil. */
+ (BOOL)addParameter:(nonnull NSDictionary *)parameter toEffect:(nonnull id<FxGripEffectHost>)effect;

/*! @abstract Reads the custom value at time zero. */
- (id<NSSecureCoding, NSCopying> _Nullable)value;
/*! @abstract Reads the custom value at a render time. */
- (id<NSSecureCoding, NSCopying> _Nullable)valueAtTime:(CMTime)renderTime;
/*! @abstract Writes the custom value at time zero. */
- (void)setValue:(id<NSSecureCoding, NSCopying> _Nullable)value;
/*! @abstract Writes the custom value at a render time. */
- (void)setValue:(id<NSSecureCoding, NSCopying> _Nullable)value atTime:(CMTime)renderTime;

/*!
	@method		writeValue:atTime:
	@abstract	Writes the custom value at a render time and reports whether the host took it.
	@param		value		The custom value to set.
	@param		renderTime	The time to set the value at.
	@return		YES when the host took the value. NO sets `error`.
	@discussion	Introduced in FxGrip 0.1.0. The method clears `error` and calls setValue:atTime:, so a
				subclass that overrides setValue:atTime: is part of the write. */
- (BOOL)writeValue:(id<NSSecureCoding, NSCopying> _Nullable)value atTime:(CMTime)renderTime;

/*!
	@method		beginEditNamed:
	@abstract	Opens one Undo step for a series of writes from the parameter's view.
	@param		name	The name of the step in the Edit menu, or nil for the parameter's name.
	@return		YES when the host opened the step. NO when it has no Undo API, or an edit is open.
	@discussion	Introduced in FxGrip 0.1.0. A view that follows a drag calls this on mouse down,
				editValue: for each change, and endEdit on mouse up. The writes happen without an Undo
				step of their own when the host has none. Call the three methods on the main thread. */
- (BOOL)beginEditNamed:(nullable NSString *)name;

/*!
	@method		editValue:
	@abstract	Writes a value from the parameter's view, at the host's current time.
	@param		value	The custom value to set.
	@return		YES when the host took the value.
	@discussion	Introduced in FxGrip 0.1.0. The write runs in an out-of-band action of its own, so the
				host shows it at once. Outside beginEditNamed: and endEdit it is one Undo step. */
- (BOOL)editValue:(id<NSSecureCoding, NSCopying> _Nullable)value;

/*!
	@method		endEdit
	@abstract	Closes the Undo step that beginEditNamed: opened.
	@discussion	Introduced in FxGrip 0.1.0. Without an open step the method does nothing, so a view
				may call it on every mouse up and when it leaves its window. */
- (void)endEdit;

/*! @abstract Encodes the value into the plugin-state coder. */
- (void)encodeWithCoder:(NSCoder *_Nonnull)coder;

@end

#endif
