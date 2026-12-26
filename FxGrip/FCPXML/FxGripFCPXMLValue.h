/*!
	@file       FxGripFCPXMLValue.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLValue
	@abstract   Encodes FxPlug parameter values as FCPXML `param` value strings, and back.
	@discussion Introduced in FxGrip 0.1.0. The encodings follow Final Cut Pro's own `param`
	            attributes: a color is `r g b a` (alpha omitted for an RGB parameter), a point is
	            `x y`, a toggle is `0` or `1`, an integer or menu index is a whole number, a float
	            is a decimal, and a string is itself. The preset side uses the encodings
	            ``FxGripPreset`` reads and writes (`red`/`green`/`blue`/`alpha` and `x`/`y`
	            dictionaries, `NSNumber`, `NSString`), so a preset value converts without a host.
	            A custom parameter value is a secure keyed archive carried as base64 in a nested
	            `archive` param, which ``FxGripFCPXMLAPI_v1`` writes and reads.

	            Final Cut Pro writes two values in a form of its own for a plug-in under a Motion
	            template, `FxGripFCPXMLValueFormFinalCutPro`: a color is three sRGB-encoded
	            components, and a custom value is the base64 of a Motion `ozml` fragment, which
	            ``FxGripFCPXMLMotionValue`` reads and writes.
*/

#ifndef FxGripFCPXMLValue_h
#define FxGripFCPXMLValue_h

#import <Foundation/Foundation.h>
#import <FxGrip/FxGripTypes.h>

NS_ASSUME_NONNULL_BEGIN

/*! The nested param name that carries a custom value's archive. */
FOUNDATION_EXPORT NSString *const FxGripFCPXMLValueArchiveParamName;
/*! The `auxValue` that marks a nested archive param. */
FOUNDATION_EXPORT NSString *const FxGripFCPXMLValueArchiveMarker;

/*!
	@enum       FxGripFCPXMLValueForm
	@abstract   The form a `param` value is written in.
	@discussion Introduced in FxGrip 0.1.0. The form follows the document: a param under a
	            Motion template's effect, or keyed by a template key path, is in Final Cut Pro's
	            form. `valueForm` of ``FxGripFCPXMLParam`` answers it.
*/
typedef NS_ENUM(NSInteger, FxGripFCPXMLValueForm) {
	/*! FxGrip's own documents. A color is its components as the plug-in holds them, with alpha
		for an RGBA parameter. A custom value is a nested `archive` param. */
	FxGripFCPXMLValueFormFxGrip = 0,
	/*! Final Cut Pro's documents for a plug-in under a Motion template. A color is three
		sRGB-encoded components with no alpha. A custom value is the base64 of a Motion `ozml`
		fragment. */
	FxGripFCPXMLValueFormFinalCutPro = 1,
};

/*! The `version` Final Cut Pro 13.0.1 writes on the `ozml` fragment of a custom value. */
FOUNDATION_EXPORT NSString *const FxGripFCPXMLMotionDocumentVersion;
/*! The channel flags Final Cut Pro 13.0.1 writes for a visible custom parameter, 12884901904.
	The meaning of the bits is not established. */
FOUNDATION_EXPORT const unsigned long long FxGripFCPXMLMotionDefaultChannelFlags;

/*!
	@class      FxGripFCPXMLValue
	@abstract   The parameter value codec between preset encodings and FCPXML strings.
	@discussion Introduced in FxGrip 0.1.0. Every method is a pure class method.
*/
@interface FxGripFCPXMLValue : NSObject

/*!
	@method     stringForValue:type:
	@abstract   The FCPXML string for a preset-encoded value.
	@param      value	An `NSNumber`, `NSString`, or a color or point dictionary.
	@param      type	The parameter type, or `FxParameterType_None` to infer it from the value's shape.
	@return     The string, or nil for a value with no string form (a custom object).
*/
+ (nullable NSString *)stringForValue:(nullable id)value type:(FxParameterType)type;

/*!
	@method     valueForString:type:
	@abstract   The preset-encoded value an FCPXML string carries.
	@param      string	The `value` attribute.
	@param      type	The parameter type that decides the shape; `FxParameterType_None` infers it
				from the token count: one token is a number, two a point, three or four a color,
				anything else a string.
	@return     The value, or nil for an empty string.
*/
+ (nullable id)valueForString:(nullable NSString *)string type:(FxParameterType)type;

/*!
	@method     stringForValue:type:form:
	@abstract   The FCPXML string for a preset-encoded value, in a given form.
	@discussion Introduced in FxGrip 0.1.0. In Final Cut Pro's form a color writes as three
				components, each sRGB-encoded from the linear value the plug-in holds; the alpha
				of an RGBA value is not written. Every other type writes as in FxGrip's form.
				A custom value has no string in either form.
	@param      value	An `NSNumber`, `NSString`, or a color or point dictionary.
	@param      type	The parameter type, or `FxParameterType_None` to infer it from the value's shape.
	@param      form	The form to write.
	@return     The string, or nil for a value with no string form.
*/
+ (nullable NSString *)stringForValue:(nullable id)value type:(FxParameterType)type form:(FxGripFCPXMLValueForm)form;

/*!
	@method     valueForString:type:form:
	@abstract   The preset-encoded value an FCPXML string carries, read in a given form.
	@discussion Introduced in FxGrip 0.1.0. In Final Cut Pro's form the first three components
				of a color convert from sRGB encoding to linear. The form carries no alpha, so
				the value has no alpha entry and an RGBA parameter keeps the alpha it has; a
				fourth component, when one is present, reads as the alpha. Pass the parameter
				type where it is known: with `FxParameterType_None` three or four numbers read
				as a color.
	@param      string	The `value` attribute.
	@param      type	The parameter type that decides the shape, or `FxParameterType_None`.
	@param      form	The form the string is in.
	@return     The value, or nil for an empty string.
*/
+ (nullable id)valueForString:(nullable NSString *)string type:(FxParameterType)type form:(FxGripFCPXMLValueForm)form;

/*!
	@method     sRGBEncodedValueForLinearValue:
	@abstract   One color component in sRGB encoding.
	@discussion Introduced in FxGrip 0.1.0. The piecewise sRGB curve, mirrored for a negative
				value and continued above one. Final Cut Pro 13.0.1 exports a plug-in value of
				0.25 as 0.537099.
*/
+ (double)sRGBEncodedValueForLinearValue:(double)linear;
/*! The linear value of an sRGB-encoded color component; the inverse of
	`sRGBEncodedValueForLinearValue:`. Introduced in FxGrip 0.1.0. */
+ (double)linearValueForSRGBEncodedValue:(double)encoded;

/*! The parameter type a preset-encoded value's shape implies, or `FxParameterType_None`. */
+ (FxParameterType)inferredTypeForValue:(nullable id)value;

/*! Numbers joined by single spaces, each with up to fifteen significant digits. */
+ (NSString *)stringForNumbers:(NSArray<NSNumber *> *)numbers;
/*! The numbers a space-separated string holds; empty when any token is not a number. */
+ (NSArray<NSNumber *> *)numbersForString:(nullable NSString *)string;
/*! One number with up to fifteen significant digits; whole numbers write without a fraction. */
+ (NSString *)stringForDouble:(double)value;
/*! A color as `r g b` or `r g b a`; pass `NAN` to omit alpha. */
+ (NSString *)stringForRed:(double)red green:(double)green blue:(double)blue alpha:(double)alpha;
/*! A point as `x y`. */
+ (NSString *)stringForX:(double)x y:(double)y;

/*!
	@method     archiveStringForObject:
	@abstract   A secure keyed archive of an object, base64 encoded.
	@return     The string, or nil when the object cannot be archived.
*/
+ (nullable NSString *)archiveStringForObject:(nullable id<NSSecureCoding>)object;

/*!
	@method     objectForArchiveString:classes:
	@abstract   The object a base64 secure keyed archive holds.
	@param      string	The archive string.
	@param      classes	The classes the archive may contain; nil allows the property-list classes.
	@return     The object, or nil when the archive does not decode.
*/
+ (nullable id)objectForArchiveString:(nullable NSString *)string classes:(nullable NSSet<Class> *)classes;

/*!
	@method     isMotionEncodedString:
	@abstract   YES when a value string is a base64 Motion document.
	@discussion Introduced in FxGrip 0.1.0. Final Cut Pro writes the value of a custom parameter
				of a template-wrapped FxPlug plug-in as the base64 of a Motion `ozml` fragment
				that holds the data in Motion's own encoding. ``FxGripFCPXMLMotionValue`` reads
				such a string.
*/
+ (BOOL)isMotionEncodedString:(nullable NSString *)string;

/*!
	@method     motionStringForData:
	@abstract   Data in the text encoding Motion uses inside an `ozml` document.
	@discussion Introduced in FxGrip 0.1.0. The bytes are an eight-byte big-endian length, the
				byte 0x2A, the data, and zero bytes up to a multiple of three. Every three bytes
				write as four characters of the alphabet `*-0…9A…Za…z`, six bits each, most
				significant first. The custom values Final Cut Pro 13.0.1 exports and the data
				values of its own templates all have this shape; what the byte 0x2A stands for is
				not established.
	@return     The string, or nil for nil data.
*/
+ (nullable NSString *)motionStringForData:(nullable NSData *)data;

/*!
	@method     dataForMotionString:
	@abstract   The data a string in Motion's text encoding holds.
	@discussion Introduced in FxGrip 0.1.0. Whitespace is skipped.
	@return     The data, or nil when the string has a character outside the alphabet, is
				shorter than its header, lacks the 0x2A byte, or is shorter than its stated length.
*/
+ (nullable NSData *)dataForMotionString:(nullable NSString *)string;

/*!
	@method     customDataForObject:
	@abstract   A custom parameter value as an FxPlug host stores it.
	@discussion Introduced in FxGrip 0.1.0. The data is a keyed archive with two entries:
				`BlindDataObject`, the data of a second keyed archive that holds the value under
				`Custom Data`, and `DataIsLegacy`, the number NO.
	@return     The data, or nil when the object cannot be archived with secure coding.
*/
+ (nullable NSData *)customDataForObject:(nullable id<NSSecureCoding>)object;

/*!
	@method     objectForCustomData:classes:
	@abstract   The custom parameter value in data an FxPlug host stored.
	@param      data	The outer keyed archive.
	@param      classes	The classes the value may contain; nil allows the property-list classes.
	@return     The value, or nil when the data does not decode, holds legacy data, or holds a
				class outside the allowed ones.
*/
+ (nullable id)objectForCustomData:(nullable NSData *)data classes:(nullable NSSet<Class> *)classes;

@end

/*!
	@class      FxGripFCPXMLMotionValue
	@abstract   The value of a custom parameter as Final Cut Pro writes it.
	@discussion Introduced in FxGrip 0.1.0. For a plug-in under a Motion template, Final Cut Pro
	            13.0.1 writes a custom parameter's `value` as the base64 of a Motion `ozml`
	            fragment. The `ozml` root carries a version and holds two elements: a `factory`
	            that names Motion's channel class, and a `parameter` with the attributes `name`,
	            `id`, and `flags`. The `parameter` holds the elements `flags`,
	            `numberOfKeypoints`, `defaultVal`, and `dataValue`.

	            `defaultVal` and `dataValue` hold the parameter's default and its value, each as
	            the data `customDataForObject:` of ``FxGripFCPXMLValue`` makes, in the text
	            encoding of `motionStringForData:`. An instance reads such a string, gives up the
	            value, and writes the same text for the same parts, byte for byte.

	            The writer is modeled on one recorded export. Three parts are copied from it and
	            not understood: the `factory` element, the channel `flags`, and whether Final Cut
	            Pro needs `defaultVal`. A value read from an export keeps its flags and default;
	            a new value starts with `FxGripFCPXMLMotionDefaultChannelFlags`, and writes its
	            value as the default when it has none. Final Cut Pro's import of a written value
	            is not verified. Keypoints of an animated custom value are not read.
*/
@interface FxGripFCPXMLMotionValue : NSObject <NSCopying>

/*!
	@method     motionValueWithString:
	@abstract   The custom value in a `param` value string.
	@return     The value, or nil when the string is no base64 `ozml` fragment with a `parameter`
				element.
*/
+ (nullable instancetype)motionValueWithString:(nullable NSString *)string;

/*! A new value for a parameter, with the default channel flags and no data. */
+ (instancetype)motionValueWithParameterName:(NSString *)name parameterID:(NSUInteger)parameterID;

/*! The parameter's name. */
@property (nonatomic, copy) NSString *parameterName;
/*! The FxPlug parameter ID. */
@property (nonatomic, assign) NSUInteger parameterID;
/*! Motion's flags for the parameter's channel, written as the `flags` attribute and element. */
@property (nonatomic, assign) unsigned long long channelFlags;
/*! The `version` of the `ozml` fragment. */
@property (nonatomic, copy) NSString *documentVersion;
/*! The number of keypoints the fragment declares. The writer writes zero. */
@property (nonatomic, readonly) NSUInteger keypointCount;
/*! The parameter's default, as an FxPlug host stores it; nil when the fragment has none. */
@property (nonatomic, copy, nullable) NSData *defaultData;
/*! The parameter's value, as an FxPlug host stores it; nil when the fragment has none. */
@property (nonatomic, copy, nullable) NSData *data;

/*! The `param` value string: the base64 of the `ozml` fragment. Nil without `data`. */
@property (nonatomic, readonly, nullable) NSString *string;

/*!
	@method     objectWithClasses:
	@abstract   The custom value the fragment holds.
	@param      classes	The classes the value may contain; nil allows the property-list classes.
	@return     The value, or nil when it does not decode.
*/
- (nullable id)objectWithClasses:(nullable NSSet<Class> *)classes;
/*! The parameter's default value, decoded as `objectWithClasses:` decodes the value. */
- (nullable id)defaultObjectWithClasses:(nullable NSSet<Class> *)classes;

/*!
	@method     setObject:
	@abstract   Replaces the value.
	@return     NO, with the value unchanged, when the object cannot be archived.
*/
- (BOOL)setObject:(nullable id<NSSecureCoding>)object;
/*! Replaces the default as `setObject:` replaces the value. */
- (BOOL)setDefaultObject:(nullable id<NSSecureCoding>)object;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripFCPXMLValue_h */
