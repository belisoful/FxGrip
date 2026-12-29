// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripAEEffect.h
	@brief The FxPlug plug-in around an effect of AEGrip. `AEGRIP_EFFECT` makes a subclass for each effect.
*/
#pragma once

#include "EditHost.hpp"

#include <aegrip/ae/effect/Command.hpp>
#include <aegrip/ae/effect/Effect.hpp>

namespace aegrip::fxplug {
class Module;
}

/*! A hook of the effect with the parameters and the data of the applied effect. */
using FxGripAEHook = std::function<aegrip::Error(aegrip::fxplug::EditHost &host, aegrip::Instance &instance)>;

@interface FxGripAEEffect : FxGripTileableEffect <FxGripTileableEffectCoderState, FxCustomParameterViewHost_v2>

/*! The effect in this process whose instance has the identifier, or nil. */
+ (nullable FxGripAEEffect *)effectWithInstanceIdentifier:(const std::string &)identifier;
/*! The stored form of an applied effect from the value of FxGrip's parameter data, or nothing. */
+ (aegrip::Bytes)storedInstanceInParameterData:(nullable id)value;

/*! The classes in the value of an arbitrary parameter, or nil for any other parameter. */
+ (nullable NSSet<Class> *)valueClassesOfParameter:(UInt32)parameterID module:(nonnull aegrip::fxplug::Module *)module;

/*! The effect, or null when its declaration is refused. */
@property (readonly) std::shared_ptr<const aegrip::EffectDeclaration> declaration;

/*! The stored form of the applied effect's data. */
- (aegrip::Bytes)storedInstance;

/*! Runs a hook and keeps the data it changes. The user sees an error of the hook, and its message. The host must
	allow access to the parameters. `apis` is where the parameters come from: the effect's own, or an on-screen
	control's.
	@return NO when the hook fails. */
- (BOOL)runCommand:(aegrip::Command)command
			  apis:(nullable id<FxGripAPIAccessing>)apis
			atTime:(CMTime)time
			  hook:(const FxGripAEHook &)hook;

/*! Lets the effect update what the panel shows. */
- (void)updateParameterUI;

/*! The size of the layer's image with square pixels. The last render tells it, and before the first one the viewer. */
@property (readonly) CGSize layerImageSize;
- (void)noteViewerSize:(CGSize)size pixelAspect:(double)pixelAspect;

/*! Keeps the effect's data and updates the panel after the control in the viewer changed something. */
- (void)controlDidWrite;
/*! The rows show a change of any parameter. */
- (void)addRowView:(nonnull NSView *)view;

@end
