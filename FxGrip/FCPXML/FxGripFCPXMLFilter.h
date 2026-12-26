/*!
	@file       FxGripFCPXMLFilter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLFilter
	@abstract   The `filter-video`, `filter-audio`, and `filter-video-mask` elements.
	@discussion Introduced in FxGrip 0.1.0. A filter applies an `effect` resource to its parent
	            story element, with `param` children for the effect's parameters and up to two
	            `data` children (`effectData`, `effectConfig`) for opaque effect state. A
	            `filter-video-mask` wraps a video filter in shape or color masks. This is the
	            element an FxPlug effect occupies in a Final Cut Pro project.
*/

#ifndef FxGripFCPXMLFilter_h
#define FxGripFCPXMLFilter_h

#import <FxGrip/FxGripFCPXMLElement.h>
#import <FxGrip/FxGripFCPXMLParam.h>

@class FxGripFCPXMLEffect, FxGripFCPXMLResources, FxGripFCPXMLMotionValue;

NS_ASSUME_NONNULL_BEGIN

/*! The `data` key Final Cut Pro uses for opaque effect state. */
FOUNDATION_EXPORT NSString *const FxGripFCPXMLDataKeyEffectData;
/*! The `data` key Final Cut Pro uses for an effect's configuration. */
FOUNDATION_EXPORT NSString *const FxGripFCPXMLDataKeyEffectConfig;

// Entry keys of the `templates` plugin property (`kProPlugPlugInX_TemplatesProperty`), for an
// entry that is a dictionary. An entry that is a string is the uid alone.

/*! String: the template's effect uid, such as `~/Effects.localized/My Effects/Glow/Glow.moef`. */
#define kFxGripTemplateProperty_UID			@"uid"
/*! String: the key path prefix of the plug-in's parameters inside the template, such as
	`9999/10003/10007/3/1504710273`. */
#define kFxGripTemplateProperty_KeyPrefix	@"keyPrefix"
/*! String: the effect's name in Final Cut Pro. Default: the template's name. */
#define kFxGripTemplateProperty_Name		@"name"

/*!
	@class      FxGripFCPXMLData
	@abstract   A `data` element: a keyed chunk of base64 data.
	@discussion Introduced in FxGrip 0.1.0.
*/
@interface FxGripFCPXMLData : FxGripFCPXMLElement

/*! The data key. */
@property (readwrite, copy, nullable) NSString *key;
/*! The decoded bytes; nil when the content is not base64. */
@property (readwrite, copy, nullable) NSData *data;

/*! A data element with a key and bytes. */
+ (instancetype)dataWithKey:(NSString *)key data:(NSData *)data;

@end

/*!
	@class      FxGripFCPXMLFilter
	@abstract   A `filter-video` or `filter-audio`.
	@discussion Introduced in FxGrip 0.1.0. Params are addressed by key first and by name
				second, because a key identifies a parameter across localizations.
*/
@interface FxGripFCPXMLFilter : FxGripFCPXMLElement

/*! The identifier of the effect resource (`ref`). */
@property (readwrite, copy, nullable) NSString *effectIdentifier;
/*! The effect's name as shown in the inspector. */
@property (readwrite, copy, nullable) NSString *filterName;
/*! The user's override of the effect's name. */
@property (readwrite, copy, nullable) NSString *nameOverride;
/*! YES unless `enabled="0"`. */
@property (readwrite) BOOL enabled;
/*! The audio preset identifier, for a `filter-audio`. */
@property (readwrite, copy, nullable) NSString *presetIdentifier;
/*! YES for a `filter-video`. */
@property (readonly) BOOL isVideo;
/*! YES for a `filter-audio`. */
@property (readonly) BOOL isAudio;

/*! The params, in document order. */
@property (readonly, copy) NSArray<FxGripFCPXMLParam *> *params;
/*! The data elements, in document order. */
@property (readonly, copy) NSArray<FxGripFCPXMLData *> *dataElements;

/*! A video filter for an effect resource identifier. */
+ (instancetype)videoFilterWithEffectIdentifier:(nullable NSString *)identifier name:(nullable NSString *)name;
/*! An audio filter for an effect resource identifier. */
+ (instancetype)audioFilterWithEffectIdentifier:(nullable NSString *)identifier name:(nullable NSString *)name;

/*! The param with a key, or nil. */
- (nullable FxGripFCPXMLParam *)paramWithKey:(NSString *)key;
/*! The param with a name, or nil. */
- (nullable FxGripFCPXMLParam *)paramNamed:(NSString *)name;
/*! The param with a key, else the param with a name, or nil. */
- (nullable FxGripFCPXMLParam *)paramWithKey:(nullable NSString *)key orName:(nullable NSString *)name;
/*! Appends a param after the last param, keeping data elements first. */
- (void)addParam:(FxGripFCPXMLParam *)param;
/*! Removes a param. */
- (void)removeParam:(FxGripFCPXMLParam *)param;
/*! Sets a param's value, creating the param when absent; matches by key, then by name. */
- (FxGripFCPXMLParam *)setValue:(nullable NSString *)value forParamNamed:(NSString *)name key:(nullable NSString *)key;

/*! The data element with a key, or nil. */
- (nullable FxGripFCPXMLData *)dataForKey:(NSString *)key;
/*! Sets the data for a key, creating the element when absent; nil removes it. */
- (void)setData:(nullable NSData *)data forKey:(NSString *)key;

/*! The effect resource the filter references, resolved through the document, or nil. */
@property (readonly, nullable) FxGripFCPXMLEffect *effect;

/*! The template key prefix the filter's params share: nil when no param key is in the template
	path form, and nil when the params carry different prefixes, which is the case for a template
	that wraps several plug-in nodes. Introduced in FxGrip 0.1.0. */
@property (readonly, nullable) NSString *templateKeyPrefix;

@end

/*!
	@class      FxGripFCPXMLTemplateReference
	@abstract   How Final Cut Pro names a Motion template that wraps an FxPlug plug-in.
	@discussion Introduced in FxGrip 0.1.0. Final Cut Pro 13.0.1 lists an FxPlug effect through a
				Motion template. It names the effect by the template's uid, and it keys each
				parameter by the path of the plug-in's node inside the template followed by the
				parameter ID. The node ids differ from template to template, so they come from one
				of two places: the plug-in declares them in its `templates` plugin property, or
				they are read from a filter Final Cut Pro exported. A reference is immutable.
				Two references are equal when their uid, name, source, and key prefix are.
*/
@interface FxGripFCPXMLTemplateReference : NSObject <NSCopying>

/*! The template's effect uid. */
@property (readonly, copy) NSString *uid;
/*! The effect's name, or nil to use the template's name. */
@property (readonly, copy, nullable) NSString *name;
/*! The template file's URL string (`src`), where Final Cut Pro wrote one. It names a path on one
	machine, so a declaration carries none. */
@property (readonly, copy, nullable) NSString *source;
/*! The key path prefix of the plug-in's parameters inside the template, or nil when unknown. */
@property (readonly, copy, nullable) NSString *keyPrefix;
/*! The custom values of the filter the reference was read from or completed with, by parameter
	ID. A capture for the template takes Motion's channel flags and the default of a custom
	parameter from here, and writes its own where the parameter has no entry. Empty for a
	reference that comes from a declaration alone. */
@property (readonly, copy) NSDictionary<NSNumber *, FxGripFCPXMLMotionValue *> *exportedCustomValues;

/*!
	@method     referenceWithUID:name:source:keyPrefix:
	@abstract   A reference from its parts.
	@return     The reference, or nil when the uid is not a template's path or the key prefix is
				not a template key prefix.
*/
+ (nullable instancetype)referenceWithUID:(NSString *)uid
									 name:(nullable NSString *)name
								   source:(nullable NSString *)source
								keyPrefix:(nullable NSString *)keyPrefix;

/*! A reference from one entry of the `templates` plugin property: a uid string, or a dictionary
	with the `kFxGripTemplateProperty_*` keys. nil for a malformed entry. */
+ (nullable instancetype)referenceWithPropertyListEntry:(nullable id)entry;

/*! The references a `templates` plugin property declares, in order. The value is one entry or an
	array of entries; malformed entries are left out. */
+ (NSArray<FxGripFCPXMLTemplateReference *> *)referencesWithPropertyList:(nullable id)propertyList;

/*!
	@method     referenceWithFilter:
	@abstract   A reference read from a filter Final Cut Pro exported.
	@discussion The uid, name, and source come from the filter's effect resource, the key
				prefix from the filter's params, and the exported custom values from the params
				whose value is a Motion fragment.
	@return     The reference, or nil when the filter's effect is not a Motion template.
*/
+ (nullable instancetype)referenceWithFilter:(FxGripFCPXMLFilter *)filter;

/*! A reference with the name, source, key prefix, and exported custom values this one lacks
	taken from a filter Final Cut Pro exported. The filter's effect must carry the same uid;
	otherwise the result is this reference. */
- (instancetype)referenceCompletedFromFilter:(FxGripFCPXMLFilter *)filter;

/*! The key Final Cut Pro writes for a parameter: the key prefix, a slash, and the parameter ID.
	The parameter ID alone when the reference has no key prefix. */
- (NSString *)keyForParameterID:(NSUInteger)parameterID;

/*! The parameter ID a key names for this template's plug-in node: a whole-number key, or a
	template key path under the reference's key prefix. A template key path under another prefix
	belongs to another node and yields nil; a reference without a key prefix accepts any prefix. */
- (nullable NSNumber *)parameterIDForKey:(nullable NSString *)key;

/*! The effect resource for this template in a `resources` element, added when absent, with the
	reference's name and source. */
- (FxGripFCPXMLEffect *)effectInResources:(FxGripFCPXMLResources *)resources;

@end

/*!
	@class      FxGripFCPXMLFilterMask
	@abstract   A `filter-video-mask`: a video filter restricted to shape or color masks.
	@discussion Introduced in FxGrip 0.1.0. The mask shapes are generic elements named
				`mask-shape` and `mask-isolation`.
*/
@interface FxGripFCPXMLFilterMask : FxGripFCPXMLElement

/*! YES unless `enabled="0"`. */
@property (readwrite) BOOL enabled;
/*! YES when the mask is inverted. */
@property (readwrite) BOOL inverted;
/*! The mask elements, `mask-shape` and `mask-isolation`. */
@property (readonly, copy) NSArray<FxGripFCPXMLElement *> *masks;
/*! The filter applied inside the mask, or nil. */
@property (readonly, nullable) FxGripFCPXMLFilter *innerFilter;
/*! The color-correction filter applied outside the mask, or nil. */
@property (readonly, nullable) FxGripFCPXMLFilter *outerFilter;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripFCPXMLFilter_h */
