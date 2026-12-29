// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/core/PathText.hpp>

#include <utility>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#endif

AEGRIP_NAMESPACE_BEGIN

std::string pathText(const std::filesystem::path& path)
{
#if defined(_WIN32)
	const std::wstring& wide = path.native();
	const int units = static_cast<int>(wide.size());
	// Without a flag, half of a surrogate pair becomes U+FFFD in place of an error.
	const int size = WideCharToMultiByte(CP_UTF8, 0, wide.data(), units, nullptr, 0, nullptr, nullptr);
	std::string text(static_cast<std::size_t>(size), '\0');
	WideCharToMultiByte(CP_UTF8, 0, wide.data(), units, text.data(), size, nullptr, nullptr);
	return text;
#else
	return path.native();
#endif
}

std::filesystem::path pathFromText(std::string_view text)
{
#if defined(_WIN32)
	// A path made from a `u8string` throws for text that is no UTF-8. Without a flag, the wrong bytes become U+FFFD.
	const int bytes = static_cast<int>(text.size());
	const int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), bytes, nullptr, 0);
	std::wstring wide(static_cast<std::size_t>(size), L'\0');
	MultiByteToWideChar(CP_UTF8, 0, text.data(), bytes, wide.data(), size);
	return std::filesystem::path(std::move(wide));
#else
	return std::filesystem::path(text);
#endif
}

AEGRIP_NAMESPACE_END
