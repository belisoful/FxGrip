/*!
	@file       FxGripFCPXMLAPI_v1.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLAPI_v1
	@abstract   Captures the effect as an FCPXML filter and applies an FCPXML filter to it.
	@discussion Introduced in FxGrip 0.1.0. The API is FxGrip's own, in the style of Apple's FxPlug
	            APIs; no host vends it. A capture reads every runtime parameter into a
	            `filter-video` whose params are keyed by parameter ID and named by the parameter
	            name, with keyframes read through the host's keyframe API when it vends one. An
	            apply matches params by key, then by name, and writes the values through the
	            presets API so the compatibility check and the tag boundary hold; keyframed params
	            are written at each keyframe time, with host keyframes added when the keyframe API
	            is vended. The effect resource's uid is `FxPlug:` followed by the plug-in UUID.
	            That is FxGrip's own exchange form, between a workflow extension and the plug-in.

	            Final Cut Pro 13.0.1 uses another form for an FxPlug effect, because it lists the
	            effect through a Motion template: the effect resource carries the template's uid,
	            and each param key is the path of the plug-in's node inside the template followed
	            by the parameter ID. An apply reads that form: a key path yields the parameter ID
	            in its last component, and a filter whose effect names a template the plug-in
	            declares in its `templates` plugin property is compatible. The `forTemplate:`
	            captures write that form for a ``FxGripFCPXMLTemplateReference``.

	            Two values are encoded differently in that form, and the encoding follows the
	            form the document is in (`valueForm` of ``FxGripFCPXMLParam``). A color is three
	            sRGB-encoded components: an apply converts them to the linear value the plug-in
	            holds and leaves the alpha of an RGBA parameter as it is, and a capture writes
	            three sRGB-encoded components and no alpha. A plug-in that asks for
	            gamma-encoded processing (`isGammaColorParameters`) holds gamma-encoded colors,
	            so its components pass as written in both directions; that case is not in the
	            recorded evidence. A custom value is a Motion fragment
	            (``FxGripFCPXMLMotionValue``): an apply decodes it with the parameter's custom
	            value classes, and a capture writes one. FxGrip's own `FxPlug:` documents keep
	            the components as the plug-in holds them, with alpha, and the nested archive.
*/

#ifndef FxGripFCPXMLAPI_v1_h
#define FxGripFCPXMLAPI_v1_h

#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGripCommonAPI.h>
#import <FxGrip/FxGripPreset.h>
#import <FxGrip/FxGripFCPXMLDocument.h>
#import <FxGrip/FxGripFCPXMLFilter.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@enum       FxGripFCPXMLCaptureOptions
	@abstract   Options that shape a capture.
	@discussion Introduced in FxGrip 0.1.0.
*/
typedef NS_OPTIONS(NSUInteger, FxGripFCPXMLCaptureOptions) {
	/*! Values at the capture time, every parameter that carries a value, no custom values. */
	FxGripFCPXMLCaptureDefault				= 0,
	/*! Read keyframes through `FxKeyframeAPI_v3` and write a `keyframeAnimation` per animated param. */
	FxGripFCPXMLCaptureKeyframes			= 1 << 0,
	/*! Leave out parameters the host hides. */
	FxGripFCPXMLCaptureOmitHidden			= 1 << 1,
	/*! Write custom parameter values as nested archive params. */
	FxGripFCPXMLCaptureCustomValues			= 1 << 2,
};

/*!
	@enum       FxGripFCPXMLApplyOptions
	@abstract   Options that relax an apply.
	@discussion Introduced in FxGrip 0.1.0.
*/
typedef NS_OPTIONS(NSUInteger, FxGripFCPXMLApplyOptions) {
	/*! Match by key, require a compatible effect, apply keyframes, honor the tag boundary. */
	FxGripFCPXMLApplyDefault				= 0,
	/*! Apply a filter whose effect names another plug-in. */
	FxGripFCPXMLApplyIgnoreCompatibility	= 1 << 0,
	/*! Match a param by name when its key names no parameter. */
	FxGripFCPXMLApplyMatchNames				= 1 << 1,
	/*! Write only each param's initial value; leave keyframe animations unread. */
	FxGripFCPXMLApplyIgnoreKeyframes		= 1 << 2,
	/*! Write a parameter the tag boundary would exclude. */
	FxGripFCPXMLApplyIgnoreTagBoundary		= 1 << 3,
	/*! Bracket the writes in one undo group through `FxUndoAPI`. */
	FxGripFCPXMLApplyUndoGroup				= 1 << 4,
};

/*!
	@protocol   FxGripFCPXMLAPI_v1
	@abstract   The FCPXML capture and apply layer, in the style of Apple's FxPlug APIs.
	@discussion Introduced in FxGrip 0.1.0. FxGrip's own API; no host vends it.
				``FxGripFCPXMLAPI_v1-class`` is the implementation.
*/
@protocol FxGripFCPXMLAPI_v1 <NSObject>

/*! The effect uid Final Cut Pro writes for this plug-in: `FxPlug:` and the plug-in UUID. */
- (NSString *)effectUID;

/*! A new, unattached `effect` resource for this plug-in, named by its display name. */
- (FxGripFCPXMLEffect *)effectResource;

/*!
	@method     captureFilter:atTime:options:
	@abstract   Captures the effect's parameters as a `filter-video`.
	@discussion The filter references no effect resource until it is added to a document;
				`captureDocument:atTime:options:` does both.
	@param      filter	On return, the filter.
	@param      time	The time the values are read at.
	@param      options	See ``FxGripFCPXMLCaptureOptions``.
	@return     The error that stopped the capture, or nil.
*/
- (nullable NSError *)captureFilter:(FxGripFCPXMLFilter * _Nullable * _Nonnull)filter
							 atTime:(CMTime)time
							options:(FxGripFCPXMLCaptureOptions)options;

/*!
	@method     captureDocument:atTime:options:
	@abstract   Captures the effect into a document: the effect resource and one clip carrying the filter.
	@discussion The clip is named after the plug-in and lasts the effect's duration, or one second
				when the host reports none. The document is a container for the filter, for a
				file, a pasteboard, or the workflow mailbox; Final Cut Pro imports it as a clip.
*/
- (nullable NSError *)captureDocument:(FxGripFCPXMLDocument * _Nullable * _Nonnull)document
							   atTime:(CMTime)time
							  options:(FxGripFCPXMLCaptureOptions)options;

/*!
	@method     applyFilter:atTime:options:
	@abstract   Writes a filter's params into the effect's parameters.
	@discussion A param whose key is a parameter ID the effect holds writes that parameter; with
				`FxGripFCPXMLApplyMatchNames`, a param whose key matches nothing writes the
				parameter of the same name. Values write at `time`; a keyframe animation writes
				its keyframes at their own times. A filter whose effect resource names another
				plug-in is refused unless `FxGripFCPXMLApplyIgnoreCompatibility`; a filter in no
				document, which references no resource, is accepted.

				A key in Final Cut Pro's template path form, such as
				`9999/10003/10007/3/1504710273/3`, names the parameter in its last component. When
				the filter's effect is a template the plug-in declares with a key prefix, a key
				path under another prefix belongs to another node of the template and writes
				nothing, by key or by name.

				Each value reads in the form its param is in. In Final Cut Pro's form a color
				converts from sRGB encoding and an RGBA parameter keeps its alpha, and a custom
				value decodes from its Motion fragment with the parameter's custom value classes;
				a fragment that does not decode writes nothing. A parameter flagged
				`kFxParameterFlag_PRESETNOVALUE` gives no value to a capture and takes none from
				a filter. Final Cut Pro exports every parameter, so its documents carry FxGrip's
				hidden instance data, which stays unapplied for that reason.
	@return     The error that stopped the apply, or nil.
*/
- (nullable NSError *)applyFilter:(FxGripFCPXMLFilter *)filter
						   atTime:(CMTime)time
						  options:(FxGripFCPXMLApplyOptions)options;

/*!
	@method     applyDocument:atTime:options:
	@abstract   Applies the first compatible filter in a document.
	@discussion With `FxGripFCPXMLApplyIgnoreCompatibility` the first video filter applies.
*/
- (nullable NSError *)applyDocument:(FxGripFCPXMLDocument *)document
							 atTime:(CMTime)time
							options:(FxGripFCPXMLApplyOptions)options;

/*! YES when the filter's effect names this plug-in, one of its `supportedPlugins`, or a Motion
	template its `templates` plugin property declares, or when the filter references no resolvable
	effect. */
- (BOOL)isCompatibleFilter:(FxGripFCPXMLFilter *)filter;

/*! The video filters in a document whose effect names this plug-in, a supported plug-in, or a
	declared template. */
- (NSArray<FxGripFCPXMLFilter *> *)compatibleFiltersInDocument:(FxGripFCPXMLDocument *)document;

/*!
	@method     templateReferences
	@abstract   The Motion templates the plug-in declares, in order.
	@discussion Introduced in FxGrip 0.1.0. The `templates` plugin property
				(`kProPlugPlugInX_TemplatesProperty`) holds one entry or an array of entries. An
				entry is a template uid string, or a dictionary with the uid and, optionally, the
				key prefix of the plug-in's parameters inside the template and the effect's name.
				A sandboxed plug-in cannot read the template file, so the plug-in states them.
*/
- (NSArray<FxGripFCPXMLTemplateReference *> *)templateReferences;

/*!
	@method     templateReferenceForFilter:
	@abstract   The declared template a filter's effect names.
	@discussion Introduced in FxGrip 0.1.0. The name, source, and key prefix the declaration lacks
				come from the filter, so a declaration of the uid alone gains the key prefix of a
				filter Final Cut Pro exported.
	@return     The reference, or nil when the filter's effect names no declared template.
*/
- (nullable FxGripFCPXMLTemplateReference *)templateReferenceForFilter:(FxGripFCPXMLFilter *)filter;

/*!
	@method     captureFilter:forTemplate:atTime:options:
	@abstract   Captures the effect's parameters as a `filter-video` in Final Cut Pro's form.
	@discussion Introduced in FxGrip 0.1.0. The capture is that of `captureFilter:atTime:options:`
				with each key written as the template's key path, the filter named after the
				template, and the values in Final Cut Pro's form: a color as three sRGB-encoded
				components with no alpha, keyframes included, and a custom value, with
				`FxGripFCPXMLCaptureCustomValues`, as a Motion fragment. Motion's channel flags
				and the default in the fragment come from the value Final Cut Pro exported for
				the parameter when the reference carries one (`exportedCustomValues`); otherwise
				the fragment carries `FxGripFCPXMLMotionDefaultChannelFlags` and the value as
				its default. Final Cut Pro's import of the result is not verified.
	@param      filter		On return, the filter.
	@param      templateReference	The template that wraps the plug-in; it must carry a key prefix.
	@param      time		The time the values are read at.
	@param      options		See ``FxGripFCPXMLCaptureOptions``.
	@return     The error that stopped the capture, or nil.
*/
- (nullable NSError *)captureFilter:(FxGripFCPXMLFilter * _Nullable * _Nonnull)filter
						forTemplate:(FxGripFCPXMLTemplateReference *)templateReference
							 atTime:(CMTime)time
							options:(FxGripFCPXMLCaptureOptions)options;

/*!
	@method     captureDocument:forTemplate:atTime:options:
	@abstract   Captures the effect into a document in Final Cut Pro's form.
	@discussion Introduced in FxGrip 0.1.0. The effect resource carries the template's uid, name,
				and source, and the clip's filter carries the template's key paths. A nil template
				selects the first declared template that carries a key prefix.
	@return     The error that stopped the capture, or nil. A plug-in that declares no template
				with a key prefix reports `kFxGripError_FCPXML` for a nil template.
*/
- (nullable NSError *)captureDocument:(FxGripFCPXMLDocument * _Nullable * _Nonnull)document
						  forTemplate:(nullable FxGripFCPXMLTemplateReference *)templateReference
							   atTime:(CMTime)time
							  options:(FxGripFCPXMLCaptureOptions)options;

/*! A preset from a filter, labeled; the plug-in identity is this effect's. A value in Final Cut
	Pro's form reads with the parameter's type and custom value classes, as an apply reads it. */
- (FxGripPreset *)presetFromFilter:(FxGripFCPXMLFilter *)filter label:(nullable NSString *)label;

/*! A filter from a preset, referencing the plug-in's effect resource in a document; the resource
	is added to the document when absent. A nil document yields a filter referencing `r1`. */
- (FxGripFCPXMLFilter *)filterFromPreset:(FxGripPreset *)preset inDocument:(nullable FxGripFCPXMLDocument *)document;

@end

/*!
	@interface  FxGripFCPXMLAPI_v1
	@abstract   The FCPXML capture and apply layer.
	@discussion Introduced in FxGrip 0.1.0. FxGrip implements this API itself; no host vends it,
				so the wrapper is constructed without a host API.
*/
@interface FxGripFCPXMLAPI_v1 : FxGripCommonAPI <FxGripFCPXMLAPI_v1>

/*! The wrapped API, which stays nil because FxGrip implements the FCPXML API itself. */
@property (assign, readonly, nullable) id<FxGripFCPXMLAPI_v1> api;

/*!
	@method     initWithAPI:effect:
	@abstract   Creates the FCPXML API for an effect.
	@param      api		Unused; no host vends an FCPXML API, so callers pass nil.
	@param      effect	The effect whose parameters the API captures and applies.
	@return     The API, or nil when it cannot be built.
*/
- (nullable instancetype)initWithAPI:(nullable id<FxGripFCPXMLAPI_v1>)api
							  effect:(id<FxGripEffectHost>)effect;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripFCPXMLAPI_v1_h */
