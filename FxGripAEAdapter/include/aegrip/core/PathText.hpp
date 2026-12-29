// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PathText.hpp
	@brief Paths from UTF-8 text and back.

	Introduced in AEGrip 0.1.0. On Windows a path converts to and from a `std::string` in the system's code
	page. A character that the page lacks then changes, or `string()` throws. AEGrip's text is UTF-8 on
	every system.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <filesystem>
#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! A path as UTF-8 text. It never fails: a part of a name that is no Unicode becomes U+FFFD. Introduced in
    AEGrip 0.1.0. */
std::string pathText(const std::filesystem::path& path);

/*! The path that UTF-8 text names. It never fails: on Windows bytes that are no UTF-8 become U+FFFD, so damaged
    text names a file that does not exist. Introduced in AEGrip 0.1.0. */
std::filesystem::path pathFromText(std::string_view text);

AEGRIP_NAMESPACE_END
