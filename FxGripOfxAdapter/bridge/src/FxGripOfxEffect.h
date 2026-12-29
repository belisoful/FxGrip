// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripOfxEffect.h
	@brief The FxPlug effect class in front of a native OfxGrip effect.
	@discussion Each registered effect gets a subclass at load, and a second class for its overlay. The
	subclass has the plug-in's registration, and `FxGripDynamicRegistrar` finds it.
*/
#pragma once

#import <FxGrip/FxGrip.h>

#include <ofxgrip/bridge/NativeSlot.hpp>

#include <memory>

@interface FxGripOfxEffect : FxGripTileableEffect <FxGripRegisteredPlugin, FxGripTileableEffectCoderState>
/*! The effect version the class stands for, or null for the base class. */
@property (class, readonly) ofxgrip::NativeSlot *slot;
@end

/*! Makes the classes of a slot. */
void FxGripOfxMakeClasses(ofxgrip::NativeSlot *slot);
/*! The slot of a class or of the class it derives from. */
ofxgrip::NativeSlot *FxGripOfxSlotOfClass(Class cls);
/*! The name of a slot's class. */
NSString *FxGripOfxClassName(const ofxgrip::NativeSlot& slot);
/*! The plug-in UUID of a slot: a name-based UUID of the identifier and the major version. `part`
    names a second plug-in of the effect. */
NSString *FxGripOfxPluginUUID(const ofxgrip::NativeSlot& slot, NSString *part);
/*! The registration dictionary both classes of a slot give the registrar. */
NSDictionary *FxGripOfxRegistration(Class cls, ofxgrip::NativeSlot& slot, NSString *part, NSString *protocolName);
/*! An error of the adapter as FxPlug takes it. */
NSError *FxGripOfxError(const ofxgrip::Error& error);
