/*!
	@file       FxGripPreset+FCPXML.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripPreset+FCPXML
	@abstract   Converts between a preset and an FCPXML filter.
	@discussion Introduced in FxGrip 0.1.0. A preset's parameter values become the `param`
	            children of a `filter-video`, keyed by parameter ID, and a filter's params become
	            a preset's values. The conversion needs no host; ``FxGripFCPXMLValue`` encodes each
	            value by its shape. ``FxGripFCPXMLAPI_v1`` adds the host-aware capture and apply.
*/

#ifndef FxGripPreset_FCPXML_h
#define FxGripPreset_FCPXML_h

#import <FxGrip/FxGripPreset.h>
#import <FxGrip/FxGripFCPXMLFilter.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@abstract   The preset to FCPXML conversions.
	@discussion Introduced in FxGrip 0.1.0.
*/
@interface FxGripPreset (FCPXML)

/*!
	@method     fcpxmlFilterWithEffectIdentifier:parameterNames:
	@abstract   A `filter-video` carrying the preset's values as params.
	@discussion Each value becomes a param whose `key` is the parameter ID and whose `name` is
				the name the dictionary supplies, or `Parameter <id>` when it supplies none. A
				custom value becomes a nested archive param. The filter's name is the preset's
				display name.
	@param      identifier	The effect resource identifier the filter references.
	@param      names		Display names keyed by parameter ID, or nil.
*/
- (FxGripFCPXMLFilter *)fcpxmlFilterWithEffectIdentifier:(NSString *)identifier
										  parameterNames:(nullable NSDictionary<NSNumber *, NSString *> *)names;

/*!
	@method     presetWithFCPXMLFilter:
	@abstract   A preset from a filter's params.
	@discussion A param whose key is a whole number contributes its value under that parameter
				ID, and so does a param whose key is in Final Cut Pro's template path form, under
				the ID in the path's last component. A param whose key names no parameter ID is
				skipped, because a preset keys by ID. A nested archive param decodes to its
				object. Each value reads in the form its param is in (`valueForm`): in Final Cut
				Pro's form a color converts from sRGB encoding and carries no alpha, and a custom
				value decodes with the property-list classes allowed. The conversion has no
				parameter types, so three or four numbers read as a color. The API's
				`presetFromFilter:label:` reads with the plug-in's parameter types and custom
				value classes. The plug-in UUID comes from the filter's effect resource when the filter
				sits in a document and the resource names an FxPlug plug-in; a resource that
				names a Motion template yields none. The name comes from the filter's name
				override or name.
*/
+ (instancetype)presetWithFCPXMLFilter:(FxGripFCPXMLFilter *)filter;

/*! Writes one preset value into a param, as a value string or a nested archive. */
+ (void)writeValue:(nullable id)value toParam:(FxGripFCPXMLParam *)param;

/*! Reads a param's value as a preset value, in the form the param is in and with the type
	inferred from the value's shape; see `valueFromParam:type:form:archiveClasses:`. */
+ (nullable id)valueFromParam:(FxGripFCPXMLParam *)param archiveClasses:(nullable NSSet<Class> *)classes;

/*!
	@method     valueFromParam:type:form:archiveClasses:
	@abstract   Reads a param's value as a preset value.
	@discussion Introduced in FxGrip 0.1.0. A nested archive param decodes to its object. A
				value that is a Motion fragment, which Final Cut Pro writes for a custom
				parameter of a template-wrapped plug-in, decodes to the custom value it holds.
				Any other value reads through `valueForString:type:form:` of
				``FxGripFCPXMLValue``.
	@param      param	The param.
	@param      type	The parameter type, or `FxParameterType_None` to infer it from the value's shape.
	@param      form	The form the value is in; `valueForm` of the param answers it.
	@param      classes	The classes a custom value may contain; nil allows the property-list classes.
	@return     The value, or nil when the param carries none or a custom value does not decode.
*/
+ (nullable id)valueFromParam:(FxGripFCPXMLParam *)param
						 type:(FxParameterType)type
						 form:(FxGripFCPXMLValueForm)form
			   archiveClasses:(nullable NSSet<Class> *)classes;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripPreset_FCPXML_h */
