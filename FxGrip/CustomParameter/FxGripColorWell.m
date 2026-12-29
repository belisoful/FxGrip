/*!
	@file       FxGripColorWell.m
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripColorWell
	@abstract   Implements the color well that writes parameters and groups Undo.
	@discussion Introduced in FxGrip 0.1.0. Each color opens and closes its own host action, so no
	            action stays open between two events. Only the Undo group spans them.
*/

#import "FxGripColorWell.h"
#import "FxGripOOBParameterAccess.h"
#import "FxGrip_ARC.h"

// How long the panel stays quiet before an edit counts as finished.
static const NSTimeInterval kFxGripColorWellQuietInterval = 0.25;

/*!
	@abstract	A color well that calls a handler with parameter access open.
	@discussion	Introduced in FxGrip 0.1.0. The well is its own target, and a timer in the common
				run loop modes ends the Undo group.
*/
@implementation FxGripColorWell
{
	BOOL _undoGroupOpen;
}

- (instancetype)initWithFrame:(NSRect)frame
{
	self = [super initWithFrame:frame];
	if (self != nil) {
		[self fxg_prepare];
	}
	return self;
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder
{
	self = [super initWithCoder:coder];
	if (self != nil) {
		[self fxg_prepare];
	}
	return self;
}

- (void)fxg_prepare
{
	_undoName = @"Change Color";
	self.target = self;
	self.action = @selector(fxg_takePickedColor:);
}

- (void)fxg_takePickedColor:(nullable id)sender
{
	id<FxGripEffectHost> effect = self.effect;
	NSColor *color = [self.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
	if (effect == nil || color == nil || self.changeHandler == nil) {
		return;
	}
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:effect];
	if (!_undoGroupOpen) {
		_undoGroupOpen = [effect.apiManager.undoAPIv1 startUndoGroup:self.undoName];
	}
	self.changeHandler(color, access.currentTime);
	[access endAction];
	[self fxg_scheduleEditEnd];
}

- (void)fxg_scheduleEditEnd
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fxg_endEditWhenReleased) object:nil];
	if (_undoGroupOpen) {
		[self performSelector:@selector(fxg_endEditWhenReleased)
				   withObject:nil
				   afterDelay:kFxGripColorWellQuietInterval
					  inModes:@[ NSRunLoopCommonModes ]];
	}
}

- (void)fxg_endEditWhenReleased
{
	if (NSEvent.pressedMouseButtons != 0) {
		[self fxg_scheduleEditEnd];
		return;
	}
	[self fxg_endEdit];
}

- (void)fxg_endEdit
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fxg_endEditWhenReleased) object:nil];
	if (!_undoGroupOpen) {
		return;
	}
	_undoGroupOpen = NO;
	id<FxGripEffectHost> effect = self.effect;
	if (effect == nil) {
		return;
	}
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:effect];
	[effect.apiManager.undoAPIv1 endUndoGroup];
	[access endAction];
}

/*! @abstract Opens the color panel above the host's windows. */
- (void)activate:(BOOL)exclusive
{
	[super activate:exclusive];
	// The plug-in's process is never the active one, and a panel hides with its application by default.
	NSColorPanel *panel = NSColorPanel.sharedColorPanel;
	panel.hidesOnDeactivate = NO;
	[panel orderFrontRegardless];
}

/*! @abstract Ends the edit and its Undo group. */
- (void)deactivate
{
	[self fxg_endEdit];
	[super deactivate];
}

/*! @abstract Closes the panel with the control, since the panel stays open without the host. */
- (void)viewWillMoveToWindow:(nullable NSWindow *)newWindow
{
	[super viewWillMoveToWindow:newWindow];
	if (newWindow == nil) {
		BOOL wasActive = self.isActive;
		[self deactivate];
		if (wasActive && NSColorPanel.sharedColorPanelExists) {
			[NSColorPanel.sharedColorPanel orderOut:nil];
		}
	}
}

- (void)dealloc
{
	NARC_RELEASE(_undoName);
	NARC_RELEASE(_changeHandler);
	SUPER_DEALLOC();
}

@end
