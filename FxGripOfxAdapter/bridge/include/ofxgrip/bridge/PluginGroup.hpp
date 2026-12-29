// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PluginGroup.hpp
	@brief The effect browser's group for the plug-in's effects.
*/
#pragma once

#include <ofxgrip/core/Types.hpp>

#include <string>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! Puts every effect of the plug-in in one group, whatever `grouping` an effect states. A saved
    project does not name the group. Without a call each effect is in the group of its own `grouping`. */
void setPluginGroup(std::string name, std::string uuid);

}  // namespace bridge
OFXGRIP_NAMESPACE_END

/*! Sets the group when the plug-in is loaded. */
#define OFXGRIP_FXPLUG_GROUP(name, uuid)                                                                      \
	namespace {                                                                                                \
	[[maybe_unused]] const bool ofxgripPluginGroupSet = (::ofxgrip::bridge::setPluginGroup(name, uuid), true); \
	}
