// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Module.hpp
	@brief The effects of the binary, and the FxPlug parameters each one gets.
*/
#pragma once

#import <Foundation/Foundation.h>

#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/ae/host/HostProfile.hpp>

#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! What the effects keep in FxGrip's parameter data is on the record of its own parameter. */
inline constexpr std::uint32_t kParameterDataId = 9998;
/*! The identifiers the adapter takes from the range that AEGrip keeps from authors and leaves unused. */
inline constexpr std::uint32_t kOptionsButtonId = 9992;
inline constexpr std::uint32_t kInstanceStateId = 9996;
/*! The depth of a 3D point is a slider of its own, this far above the point. */
inline constexpr std::uint32_t kDepthOffset = 5000;

/*! The FxPlug parameter that holds a declared one. */
std::uint32_t hostIdOf(const ParamSpec& spec) noexcept;

/*! An effect of the binary. It lives as long as the process. */
class Module {
public:
	Module(EffectEntry::Make make, std::string className) : make_(make), className_(std::move(className)) {}
	Module(const Module&) = delete;
	Module& operator=(const Module&) = delete;

	const std::string& className() const noexcept { return className_; }
	std::string overlayClassName() const { return className_ + "_Overlay"; }

	/*! The effect, made at the first call. Null where AEGrip or the adapter refuses its declaration, which
	    the log then explains. */
	std::shared_ptr<const EffectDeclaration> declaration();

	/*! The declared parameter behind an FxPlug one, or null. */
	const ParamSpec* specOf(std::uint32_t hostId);

	NSString* uuid();
	NSString* overlayUuid();

private:
	void declare();
	std::vector<Error> problemsOfParameters(const ParamTable& params);

	EffectEntry::Make make_;
	std::string className_;
	std::once_flag declared_;
	std::shared_ptr<const EffectDeclaration> declaration_;
	std::map<std::uint32_t, const ParamSpec*> specs_;
};

/*! The effect of a plug-in class or of its overlay class, or null. */
Module* moduleOf(Class pluginClass);
/*! The effect with a match name, or null. */
Module* moduleNamed(std::string_view matchName);

/*! The abilities an effect finds in an FxPlug host. */
HostProfile hostProfile(bool hasScene);

/*! The version 5 UUID of a name in the adapter's own namespace: the same name gives the same UUID. */
NSString* stableUuid(const std::string& name);

NSString* toNSString(const std::string& text);
std::string fromNSString(NSString* text);
NSError* toNSError(const Error& error);
/*! The exception in flight as an error. */
Error caught() noexcept;
/*! Logs a text the first time it comes. */
void logOnce(const std::string& text);

/*! The group the binary states, or nil. */
NSString* groupName();
NSString* groupUuid();

}  // namespace fxplug

AEGRIP_NAMESPACE_END
