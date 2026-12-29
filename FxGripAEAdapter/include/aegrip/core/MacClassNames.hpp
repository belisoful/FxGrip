// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#pragma once
/*! @file
    @brief The per-bundle Objective-C class prefix.

    Introduced in AEGrip 0.1.0. Every bundle in a host process shares one Objective-C
    class table, so two bundles that define a class of the same name clash. A bundle compiles its
    Objective-C classes under a prefix made from its bundle identifier and the AEGrip version
    (`aegrip_add_plugin`). The bundle records the prefix in its own copy of AEGrip when it
    loads, and the Mac module looks its classes up by the prefixed name. */

#include <aegrip/core/Types.hpp>

#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The class prefix for a bundle identifier and an AEGrip version: `OG_`, then the identifier
    and the version with every character outside `[A-Za-z0-9]` replaced by `_`, then `_`.
    `com.example.gain` on 0.5.0 gives `OG_com_example_gain_0_5_0_`. Introduced in
    AEGrip 0.1.0. */
std::string macClassPrefixFor(std::string_view bundleIdentifier, std::string_view version);

/*! Records this binary's class prefix. The bundle's generated source calls it once at load.
    Introduced in AEGrip 0.1.0. */
void setMacClassPrefix(std::string_view prefix);

/*! This binary's class prefix, or empty where no bundle recorded one. Introduced in
    AEGrip 0.1.0. */
std::string macClassPrefix();

/*! The name a class compiles to in this binary: the prefix, then `name`. Introduced in
    AEGrip 0.1.0. */
std::string macClassName(std::string_view name);

AEGRIP_NAMESPACE_END
