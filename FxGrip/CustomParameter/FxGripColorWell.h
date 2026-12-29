/*!
	@file       FxGripColorWell.h
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripColorWell
	@abstract   A color well for a custom control, which writes parameters and groups Undo.
	@discussion Introduced in FxGrip 0.1.0. AppKit's color panel reports each color to the well outside a
	            host callback. The well opens the host's action around the author's write and collects a
	            whole drag in the panel into one Undo step.
*/

#ifndef FxGripColorWell_h
#define FxGripColorWell_h

#import <AppKit/AppKit.h>
#import <CoreMedia/CoreMedia.h>
#import <FxGrip/FxGripEffectHost.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class      FxGripColorWell
	@abstract   A color well that calls a handler with parameter access open.
	@discussion Introduced in FxGrip 0.1.0. Add the well to the view of a custom parameter, set its
				effect, and write the color in changeHandler. The handler runs inside an
				FxGripOOBParameterAccess, so it can read and write parameters.

	The first color of an edit starts an Undo group named undoName. The group ends when the
	mouse button is up and no color has come for a quarter of a second, when the well leaves its
	window, and when it is deactivated. A host without the Undo API gets each write by itself.

	The well is its own target. Set changeHandler, not target and action.
*/
@interface FxGripColorWell : NSColorWell

/*! The effect whose parameters the handler writes. */
@property (nonatomic, weak, nullable) id<FxGripEffectHost> effect;

/*! The name of the Undo step. Defaults to "Change Color". */
@property (nonatomic, copy) NSString *undoName;

/*! Writes a color the user picked, in the sRGB color space, at the host's current time. */
@property (nonatomic, copy, nullable) void (^changeHandler)(NSColor *color, CMTime time);

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripColorWell_h */
