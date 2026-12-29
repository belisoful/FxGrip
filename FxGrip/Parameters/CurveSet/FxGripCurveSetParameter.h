/*!
	@file       FxGripCurveSetParameter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripCurveSetParameter
	@abstract   Declares the custom parameter that holds a set of curves with their editor.
	@discussion Introduced in FxGrip 0.1.0. The value is an FxGripCurveSetData, and the inspector shows an FxGripCurveSetEditorView with a strip for each channel of the record.
*/

#ifndef FxGripCurveSetParameter_h
#define FxGripCurveSetParameter_h

#import <FxGrip/FxGripCustomParameter.h>
#import <FxGrip/FxGripCurveSetData.h>

/*! The record key of the channels: an array of dictionaries, in the order of the strips. */
#define kFxGripCurveSetKey_Channels		@"channels"
/*! The channel's name in the value. */
#define kFxGripCurveSetKey_Key			@"key"
/*! The strip's title. Default: the name, capitalized. */
#define kFxGripCurveSetKey_Title		@"title"
/*! The FxGripCurveRole of the channel. Default: FxGripCurveRoleRemap. */
#define kFxGripCurveSetKey_Role			@"role"
/*! The FxGripCurveDomain of the channel. Default: FxGripCurveDomainLinear. */
#define kFxGripCurveSetKey_Domain		@"domain"
/*! The FxGripCurveBackground of the strip. Default: FxGripCurveBackgroundGrid. */
#define kFxGripCurveSetKey_Background	@"background"
/*! The points of a curve that is written as a dictionary, with its role and domain. */
#define kFxGripCurveSetKey_Points		@"points"

/*!
	@class      FxGripCurveSetParameter
	@abstract   A set of curves with its editor in the inspector, of the type `curves`.
	@discussion Introduced in FxGrip 0.1.0. A record without `channels` has the channels `luma`, `red`,
				`green`, and `blue`, each a remap over its own ramp.

	```objc
	@{ @"id" : @3, @"type" : kFxParameterType_Curves, @"name" : @"Curves",
	   @"channels" : @[ @{ @"key" : @"luma", @"background" : @(FxGripCurveBackgroundLumaRamp) },
						@{ @"key" : @"hueVsSat", @"title" : @"Hue vs Sat", @"role" : @(FxGripCurveRoleMultiplierHalf),
						   @"domain" : @(FxGripCurveDomainCircular), @"background" : @(FxGripCurveBackgroundHueSpectrum) } ],
	   @"default" : @{ @"luma" : @[ @[ @0, @0.1 ], @[ @1, @0.9 ] ] } }
	```

	A `default` and a preset write a curve as an array of points or as a dictionary with `points`, `role`,
	and `domain`. An array in a `default` has the role and domain of its channel. An array in a preset is a
	remap in the linear domain. A channel that is not named is neutral, and `curveForKey:` returns nil for it.

	The effect adopts FxCustomParameterViewHost_v2, as for every control with a view. The render reads the
	value with `[coder decodeObjectOfClass:FxGripCurveSetData.class atIndex:parameterID]`.
*/
@interface FxGripCurveSetParameter : FxGripCustomParameter

@end

#endif /* FxGripCurveSetParameter_h */
