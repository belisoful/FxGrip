// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  RemoteWindow.h
	@brief An instance's window in FxPlug: the host makes it, and the plug-in puts its view into it.
*/
#pragma once

#include <ofxgrip/core/NativeWindow.hpp>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! Makes the window of the instance whose callback runs. Null outside a callback, and where the host offers no
    `FxRemoteWindowAPI`. The host answers later, and its view then takes the content. */
std::unique_ptr<NativeWindow> makeRemoteWindow(const WindowRequest& request, std::function<void()> closed);

}  // namespace bridge
OFXGRIP_NAMESPACE_END
