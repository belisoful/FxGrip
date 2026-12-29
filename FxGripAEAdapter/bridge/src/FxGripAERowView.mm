// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripAERowView.h"

#include "Controls.hpp"

using namespace aegrip;
using namespace aegrip::fxplug;

@implementation FxGripAERowView {
	// The host can keep the view longer than the effect.
	__weak FxGripAEEffect *_effect;
	std::shared_ptr<const EffectDeclaration> _declaration;
	std::unique_ptr<ControlSession> _session;
}

- (instancetype)initWithEffect:(FxGripAEEffect *)effect parameter:(const ParamSpec &)spec
{
	self = [super initWithFrame:NSMakeRect(0, 0, spec.controlWidth, spec.controlHeight)];
	if (self != nil) {
		_effect = effect;
		_declaration = effect.declaration;
		const ParameterId parameter = spec.id;
		const EffectDeclaration *declaration = _declaration.get();
		_session = std::make_unique<ControlSession>(declaration->params(), [declaration, parameter](UiParameters &params) { return declaration->effect().createControl(parameter, params); });
		[effect addRowView:self];
	}
	return self;
}

- (NSSize)intrinsicContentSize
{
	return self.frame.size;
}

- (BOOL)acceptsFirstResponder
{
	return YES;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event
{
	return YES;
}

- (void)updateTrackingAreas
{
	[super updateTrackingAreas];
	for (NSTrackingArea *area in [self.trackingAreas copy]) {
		[self removeTrackingArea:area];
	}
	[self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow owner:self userInfo:nil]];
}

/*! The row in the view, with y down. */
- (RowMap)map
{
	return RowMap(0, 0, self.bounds.size.width, self.bounds.size.height);
}

- (void)drawRect:(NSRect)dirtyRect
{
	FxGripAEEffect *effect = _effect;
	if (effect == nil) {
		return;
	}
	FxGripOOBParameterAccess *access = [effect startContext];
	CGContextRef context = NSGraphicsContext.currentContext.CGContext;
	const double ratio = self.window != nil ? self.window.backingScaleFactor : 1;
	[effect runCommand:Command::Event apis:effect.apiManager atTime:access.currentTime hook:[&](EditHost &host, Instance &instance) {
		ContextDrawKit kit(context, CGAffineTransformIdentity, 1);
		self->_session->draw(kit, host.currentTime().seconds(), ratio, accessTo(self->_declaration, host, instance, ControlPanel::EffectControls, false), [self map]);
		return Error::none();
	}];
	access.active = NO;
}

- (ControlReply)handleEvent:(NSEvent *)event action:(ControlAction)action
{
	FxGripAEEffect *effect = _effect;
	ControlReply reply;
	if (effect == nil) {
		return reply;
	}
	const NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
	ControlEvent control;
	control.action = action;
	control.point = {point.x, self.bounds.size.height - point.y};
	control.modifiers = modifiersOf(event.modifierFlags);
	control.clicks = action == ControlAction::Press ? static_cast<int>(event.clickCount) : 1;
	control.keySymbol = action == ControlAction::Key && event.charactersIgnoringModifiers.length > 0 ? keySymbolOf([event.charactersIgnoringModifiers characterAtIndex:0]) : 0;
	const bool isWritable = action != ControlAction::Hover && action != ControlAction::Exit;
	FxGripOOBParameterAccess *access = isWritable ? [effect startContextFlush] : [effect startContext];
	[effect runCommand:Command::Event apis:effect.apiManager atTime:access.currentTime hook:[&](EditHost &host, Instance &instance) {
		control.time = host.currentTime().seconds();
		reply = self->_session->handle(control, accessTo(self->_declaration, host, instance, ControlPanel::EffectControls, isWritable), [self map]);
		return Error::none();
	}];
	if (isWritable && reply.handled) {
		[effect updateParameterUI];
	}
	access.active = NO;
	if (reply.redraw) {
		self.needsDisplay = YES;
	}
	return reply;
}

- (void)mouseDown:(NSEvent *)event
{
	[self.window makeFirstResponder:self];
	[self handleEvent:event action:ControlAction::Press];
}

- (void)mouseDragged:(NSEvent *)event
{
	[self handleEvent:event action:ControlAction::Drag];
}

- (void)mouseUp:(NSEvent *)event
{
	[self handleEvent:event action:ControlAction::Release];
}

- (void)mouseMoved:(NSEvent *)event
{
	NSCursor *cursor = cursorOf([self handleEvent:event action:ControlAction::Hover].cursor);
	[cursor != nil ? cursor : NSCursor.arrowCursor set];
}

- (void)mouseExited:(NSEvent *)event
{
	[self handleEvent:event action:ControlAction::Exit];
	[NSCursor.arrowCursor set];
}

- (void)keyDown:(NSEvent *)event
{
	if (![self handleEvent:event action:ControlAction::Key].handled) {
		[super keyDown:event];
	}
}

@end
