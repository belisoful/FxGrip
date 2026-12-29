// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  RemoteWindow.hpp
	@brief The window of an applied effect in FxPlug: the host makes it, and the plug-in puts its view into it.
*/
#pragma once

#include "HostFramework.hpp"

#include <aegrip/core/NativeWindow.hpp>

@class FxGripAEEffect;

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! States whose windows open on this thread while it lives. */
class WindowOwner {
public:
	explicit WindowOwner(FxGripAEEffect* effect) noexcept;
	~WindowOwner();
	WindowOwner(const WindowOwner&) = delete;
	WindowOwner& operator=(const WindowOwner&) = delete;

private:
	FxGripAEEffect* effect_;
	const WindowOwner* former_;
	friend std::unique_ptr<NativeWindow> makeRemoteWindow(const WindowRequest& request, std::function<void()> closed);
};

/*! Makes AEGrip's windows with `makeRemoteWindow`. */
void registerRemoteWindows() noexcept;

/*! A window of the effect whose hook runs. Null outside a hook, and where the host offers no
    `FxRemoteWindowAPI`. The host answers later, and its view then takes the content. */
std::unique_ptr<NativeWindow> makeRemoteWindow(const WindowRequest& request, std::function<void()> closed);

}  // namespace fxplug

AEGRIP_NAMESPACE_END
