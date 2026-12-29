// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Suites.hpp
	@brief The way from an imported class to FxPlug.
	@discussion The FxPlug form of OfxGrip's header. An OpenFX host hands a plug-in its suites once.
	FxPlug hands each effect object its own API manager, so the record is one object's.
*/
#pragma once

#include <ofxgrip/bridge/Host.hpp>
#include <ofxgrip/core/Error.hpp>
#include <ofxgrip/ofx/api/NukeExtensions.hpp>
#include <ofxgrip/ofx/api/PropertySet.hpp>
#include <ofxgrip/ofx/api/SuiteAvailability.hpp>

#include <memory>

OFXGRIP_NAMESPACE_BEGIN

struct Suites {
	std::shared_ptr<bridge::EffectHost> host;
	bool ready() const noexcept { return host != nullptr; }
};

OFXGRIP_NAMESPACE_END
