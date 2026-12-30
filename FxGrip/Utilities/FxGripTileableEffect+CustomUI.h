/*!
	@file       FxGripTileableEffect+CustomUI.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffect+CustomUI
	@abstract   The category that hosts custom parameter views for the effect.
	@discussion Introduced in FxGrip 0.1.0. The base implements createViewForParameterID: without
	            claiming the FxCustomParameterViewHost_v2 protocol. A plugin with custom controls
	            declares that protocol on its own subclass, and a plugin without them advertises
	            nothing to the host. The created view comes from the runtime parameter's
	            newParameterView and is attached to the parameter so data pushes reach it.
*/

#ifndef FxGripTileableEffect_CustomUI_h
#define FxGripTileableEffect_CustomUI_h

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <FxGrip/FxGripTileableEffect.h>

/*!
	@abstract   The custom parameter view host.
	@discussion Introduced in FxGrip 0.1.0. The base implements
				createViewForParameterID: but claims no protocol: a plugin with custom
				controls declares FxCustomParameterViewHost_v2 conformance on its own
				subclass, and a plugin without them advertises nothing to the host.

	The host application calls createViewForParameterID: during parameter
	setup for each parameter flagged kFxParameterFlag_CUSTOM_UI. The view
	comes from the runtime parameter instance's newParameterView, and the
	created view is attached to the parameter (attachCustomView:) so data
	pushes can reach it.

	No host tells a view about a value. FxGrip calls the view's
	updateFromCustomData: when the parameter changes, when the effect sets the
	value through the setting API, and with the stored value after the view is
	created, unless the parameter's class turns that off in viewShowsStoredValue.
	A parameter with several views, such as one in the inspector and one in the
	plug-in's window, hands the value to each of them. While that window is
	open, a move of the playhead does the same.
*/
@interface FxGripTileableEffect (CustomUI)

/*! Creates the custom view for a parameter; nil when the parameter's class provides
	none. The result is retained per the FxCustomParameterViewHost_v2 contract. */
- (NSView *_Nullable)createViewForParameterID:(UInt32)parameterID NS_RETURNS_RETAINED;

@end

#endif /* FxGripTileableEffect_CustomUI_h */
