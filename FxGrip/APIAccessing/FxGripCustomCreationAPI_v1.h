/*!
	@file       FxGripCustomCreationAPI_v1.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripCustomCreationAPI_v1
	@abstract   The creation API for FxGrip's custom inspector controls.
	@discussion Introduced in FxGrip 0.1.0. The API is FxGrip's own; no host vends it. Each method
	            mirrors the shape of Apple's addFloatSliderWithName:… and registers one FxGrip
	            control during the plug-in's -addParameters. Controls include sections, dividers,
	            banners, capsules, status lights, progress bars, switches, random fields, web views,
	            video views, and live-image strips. Every method returns YES when the host accepts
	            the parameter.
*/

#ifndef FxGripCustomCreationAPI_v1_h
#define FxGripCustomCreationAPI_v1_h

#import <Foundation/Foundation.h>
#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGripEffectHost.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@protocol   FxGripCustomCreationAPI_v1
	@abstract   Creates FxGrip's custom parameters, in the style of Apple's FxPlug creation APIs.
	@discussion Introduced in FxGrip 0.1.0. FxGrip's own API. Each method mirrors the shape of
				Apple's addFloatSliderWithName:… and registers one FxGrip control during the
				plug-in's -addParameters. FxGripCustomCreationAPI_v1 is the implementation.
*/
@protocol FxGripCustomCreationAPI_v1 <NSObject>

/*! A styled section header spanning the inspector width. */
- (BOOL)addSectionWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
			parameterFlags:(FxParameterFlags)flags;

/*! A horizontal rule spanning the inspector width. */
- (BOOL)addDividerWithParameterID:(UInt32)parameterID
				   parameterFlags:(FxParameterFlags)flags;

/*! A full-width colored strip with a bold title and an optional subtitle. */
- (BOOL)addBannerWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
					title:(nullable NSString *)title
				 subtitle:(nullable NSString *)subtitle
		   parameterFlags:(FxParameterFlags)flags;

/*! A pill badge sized to its text. */
- (BOOL)addCapsuleWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
					 title:(nullable NSString *)title
			parameterFlags:(FxParameterFlags)flags;

/*! A read-only status light: a colored dot (a BEDotState) with a label. */
- (BOOL)addStatusWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
					state:(NSInteger)state
					label:(nullable NSString *)label
		   parameterFlags:(FxParameterFlags)flags;

/*! A status light with a progress bar; fraction 0…1, or negative for indeterminate. */
- (BOOL)addProgressWithName:(NSString *)name
				parameterID:(UInt32)parameterID
					  state:(NSInteger)state
					  label:(nullable NSString *)label
				   fraction:(double)fraction
			 parameterFlags:(FxParameterFlags)flags;

/*! A boolean presented as a switch. */
- (BOOL)addSwitchWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
			 defaultValue:(BOOL)defaultValue
		   parameterFlags:(FxParameterFlags)flags;

/*! An integer field with a stepper and a reload button drawing uniformly in min…max. */
- (BOOL)addRandomWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
			 defaultValue:(NSInteger)defaultValue
				  minimum:(NSInteger)minimum
				  maximum:(NSInteger)maximum
					 step:(NSInteger)step
		   parameterFlags:(FxParameterFlags)flags;

/*! A whitelisted web page embedded in the inspector. A nil whitelist allows every site. */
- (BOOL)addWebViewWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
					   URL:(nullable NSString *)urlString
				 whitelist:(nullable NSArray<NSString *> *)whitelist
					height:(double)height
			parameterFlags:(FxParameterFlags)flags;

/*! A whitelisted video player. A direct-media or file URL plays natively; other URLs embed. */
- (BOOL)addVideoViewWithName:(NSString *)name
				 parameterID:(UInt32)parameterID
						 URL:(nullable NSString *)urlString
				   whitelist:(nullable NSArray<NSString *> *)whitelist
					  height:(double)height
					autoplay:(BOOL)autoplay
						loop:(BOOL)loop
			  parameterFlags:(FxParameterFlags)flags;

/*! A strip of live image slots fed from the render pass, one slot per label. A nil labels
	array makes one unlabeled slot. */
- (BOOL)addLiveImageWithName:(NSString *)name
				 parameterID:(UInt32)parameterID
					  labels:(nullable NSArray<NSString *> *)labels
					  height:(double)height
			  parameterFlags:(FxParameterFlags)flags;

@end


/*!
	@interface  FxGripCustomCreationAPI_v1
	@abstract   Creates FxGrip's custom parameters in the style of Apple's creation APIs.
	@discussion Introduced in FxGrip 0.1.0. The counterpart of FxParameterCreationAPI for the
				controls FxGrip adds to the inspector: each method mirrors Apple's
				addFloatSliderWithName:… shape, builds the parameter's configuration dictionary,
				and registers it through the effect host. The API is vended by
				FxGripAPIAccessing's customCreationAPIv1, so an existing plug-in that wraps its
				API manager (directly or through FxGripPluginHost) creates FxGrip controls with
				no other FxGrip adoption.

	Every method returns YES when the host accepted the parameter. Call during the
	plug-in's -addParameters, like Apple's creation API.

	An effect that inherits from ``FxGripTileableEffect-class`` declares its controls in its
	configuration. The effect takes a control's class, and with it the view, from there. A control
	added only through this API has no view in such an effect.
*/
@interface FxGripCustomCreationAPI_v1 : NSObject <FxGripCustomCreationAPI_v1>

/*!
	@method		initWithEffect:
	@abstract	Creates the custom-creation API for an effect host.
	@discussion	The API needs an effect host to register parameters through, so
				``FxGripAPIAccessing-protocol``'s `customCreationAPIv1` answers nil when the
				manager has none.
	@param		effect	The effect host the created parameters are registered with.
	@return		The creation API, or nil when the effect host is unusable.
*/
- (nullable instancetype)initWithEffect:(id<FxGripEffectHost>)effect;

/*! The effect host the created parameters are registered with. */
@property (readonly, nonnull, assign) id<FxGripEffectHost> effect;

/*! A styled section header spanning the inspector width. */
- (BOOL)addSectionWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
			parameterFlags:(FxParameterFlags)flags;

/*! A horizontal rule spanning the inspector width. */
- (BOOL)addDividerWithParameterID:(UInt32)parameterID
				   parameterFlags:(FxParameterFlags)flags;

/*! A full-width colored strip with a bold title and an optional subtitle. */
- (BOOL)addBannerWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
					title:(nullable NSString *)title
				 subtitle:(nullable NSString *)subtitle
		   parameterFlags:(FxParameterFlags)flags;

/*! A pill badge sized to its text. */
- (BOOL)addCapsuleWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
					 title:(nullable NSString *)title
			parameterFlags:(FxParameterFlags)flags;

/*! A read-only status light: a colored dot (a BEDotState) with a label. */
- (BOOL)addStatusWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
					state:(NSInteger)state
					label:(nullable NSString *)label
		   parameterFlags:(FxParameterFlags)flags;

/*! A status light with a progress bar; fraction 0…1, or negative for indeterminate. */
- (BOOL)addProgressWithName:(NSString *)name
				parameterID:(UInt32)parameterID
					  state:(NSInteger)state
					  label:(nullable NSString *)label
				   fraction:(double)fraction
			 parameterFlags:(FxParameterFlags)flags;

/*! A boolean presented as a switch. */
- (BOOL)addSwitchWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
			 defaultValue:(BOOL)defaultValue
		   parameterFlags:(FxParameterFlags)flags;

/*! An integer field with a stepper and a reload button drawing uniformly in min…max. */
- (BOOL)addRandomWithName:(NSString *)name
			  parameterID:(UInt32)parameterID
			 defaultValue:(NSInteger)defaultValue
				  minimum:(NSInteger)minimum
				  maximum:(NSInteger)maximum
					 step:(NSInteger)step
		   parameterFlags:(FxParameterFlags)flags;

/*! A whitelisted web page embedded in the inspector. A nil whitelist allows every site. */
- (BOOL)addWebViewWithName:(NSString *)name
			   parameterID:(UInt32)parameterID
					   URL:(nullable NSString *)urlString
				 whitelist:(nullable NSArray<NSString *> *)whitelist
					height:(double)height
			parameterFlags:(FxParameterFlags)flags;

/*! A whitelisted video player. A direct-media or file URL plays natively; other URLs embed. */
- (BOOL)addVideoViewWithName:(NSString *)name
				 parameterID:(UInt32)parameterID
						 URL:(nullable NSString *)urlString
				   whitelist:(nullable NSArray<NSString *> *)whitelist
					  height:(double)height
					autoplay:(BOOL)autoplay
						loop:(BOOL)loop
			  parameterFlags:(FxParameterFlags)flags;

/*! A strip of live image slots fed from the render pass, one slot per label. A nil labels
	array makes one unlabeled slot. */
- (BOOL)addLiveImageWithName:(NSString *)name
				 parameterID:(UInt32)parameterID
					  labels:(nullable NSArray<NSString *> *)labels
					  height:(double)height
			  parameterFlags:(FxParameterFlags)flags;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripCustomCreationAPI_v1_h */
