// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PluginRegistry.hpp
	@brief The plug-in's effects, and the macro that registers them.
	@discussion The FxPlug form of OfxGrip's header. Any number of files in one plug-in can use
	`OFXGRIP_BUNDLE`, because the macro defines no symbol the host looks up. Each effect becomes an
	Objective-C class that `FxGripDynamicRegistrar` finds.
*/
#pragma once

#include <ofxgrip/core/Types.hpp>

#include <cstddef>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

class NativeSlot;

class PluginRegistry {
public:
	static PluginRegistry& instance();

	/*! Registers the factory of an adapter through the adapter's `registerEffectFactory`. */
	template <typename Factory>
	int registerFactory(std::unique_ptr<Factory> factory) { return registerEffectFactory(std::move(factory)); }

	/*! Adds the versions of one identifier, the current one first, and makes their classes. Returns
	    the index of the first, or -1 when the identifier is already registered. */
	int add(std::vector<std::unique_ptr<NativeSlot>> slots);

	int count() const;
	/*! The slot at an index, or null. */
	NativeSlot* slot(int index) const;
	/*! The slot of an identifier and a major version, or null. */
	NativeSlot* slot(const std::string& identifier, unsigned major) const;

	/*! Runs a registration function. The path of the plug-in that holds it is the effects' bundle
	    path. Returns true, so a constant can hold the call. */
	bool runRegistration(void (*registerFunction)()) noexcept;
	/*! The path of the plug-in whose registration function runs. */
	const std::string& registeringBundle() const noexcept { return registeringBundle_; }

private:
	PluginRegistry();
	~PluginRegistry();

	mutable std::recursive_mutex mutex_;
	std::vector<std::unique_ptr<NativeSlot>> slots_;
	std::string registeringBundle_;
};

OFXGRIP_NAMESPACE_END

/*! Registers the effects of a file when the plug-in is loaded. `registerFunction` is a `void()` that
    calls `registerEffect` once for each effect. */
#define OFXGRIP_BUNDLE(registerFunction)                                                                                       \
	namespace {                                                                                                                 \
	[[maybe_unused]] const bool ofxgripBundleRegistered = ::ofxgrip::PluginRegistry::instance().runRegistration(registerFunction); \
	}
