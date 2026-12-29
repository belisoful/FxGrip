// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Uuid.hpp
	@brief Random identifiers for records and messages.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! A random version 4 UUID in uppercase. Any thread may call it. Introduced in AEGrip 0.1.0. */
std::string makeUuid();

AEGRIP_NAMESPACE_END
