// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  EntryPoint.hpp
	@brief Makes an FxPlug plug-in from an `Effect`.

	This header takes the place of AEGrip's own `EntryPoint.hpp`, which exports the functions an Adobe host
	calls. An effect's source states `AEGRIP_EFFECT(MyEffect)` once, at global scope. Here the statement makes
	an Objective-C class that FxGrip's dynamic registrar finds. A binary holds any number of effects, each in
	a source file of its own.
*/
#pragma once

#include <aegrip/ae/effect/Effect.hpp>

#include <memory>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! Makes the plug-in class of an effect while the binary loads. The effect itself is made when a host
    first asks for it. */
class EffectEntry {
public:
	using Make = std::unique_ptr<Effect> (*)();
	EffectEntry(Make make, const char* effectClass, const char* file) noexcept;
};

/*! The group of the effects browser that holds every effect of the binary. Without one, each effect goes
    into the group its descriptor's category names. The texts must be literals. */
class PluginGroup {
public:
	PluginGroup(const char* name, const char* uuid) noexcept;
};

}  // namespace fxplug

AEGRIP_NAMESPACE_END

/*! Makes a class derived from `Effect` a plug-in. */
#define AEGRIP_EFFECT(EffectClass)                                                                       \
	static const ::aegrip::fxplug::EffectEntry aegripEffectEntry(                                         \
		[]() -> std::unique_ptr<::aegrip::Effect> { return std::make_unique<EffectClass>(); }, #EffectClass, __FILE__);
