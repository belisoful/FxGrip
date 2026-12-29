// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripAERowView.h
	@brief The control of a parameter in the host's panel. The effect draws it and handles the mouse.
*/
#pragma once

#import "FxGripAEEffect.h"

@interface FxGripAERowView : NSView
- (nonnull instancetype)initWithEffect:(nonnull FxGripAEEffect *)effect parameter:(const aegrip::ParamSpec &)spec NS_DESIGNATED_INITIALIZER;
- (nonnull instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(nonnull NSCoder *)coder NS_UNAVAILABLE;
@end
