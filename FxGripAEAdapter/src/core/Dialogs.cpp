// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/core/Dialogs.hpp>

#include <mutex>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

#if defined(__APPLE__)
// Defined by the Mac platform module (src/mac/Dialogs.mm).
std::shared_ptr<Dialogs> makeMacDialogs();
#elif defined(_WIN32)
// Defined by the Windows platform sources (src/win/Dialogs.cpp).
std::shared_ptr<Dialogs> makeWindowsDialogs();
#endif

namespace {

std::mutex gMutex;
std::shared_ptr<Dialogs> gReplacement;

}  // namespace

std::shared_ptr<Dialogs> dialogs()
{
	{
		const std::lock_guard lock(gMutex);
		if (gReplacement != nullptr) {
			return gReplacement;
		}
	}
#if defined(__APPLE__)
	return isWindowThread() ? makeMacDialogs() : nullptr;
#elif defined(_WIN32)
	return isWindowThread() ? makeWindowsDialogs() : nullptr;
#else
	return nullptr;
#endif
}

void setDialogs(std::shared_ptr<Dialogs> replacement)
{
	const std::lock_guard lock(gMutex);
	gReplacement.swap(replacement);
}

AEGRIP_NAMESPACE_END
