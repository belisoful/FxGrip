// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Frameworks.hpp
	@brief Names the system frameworks of the library in the object file, so a plug-in that links the library links them too.
*/
#pragma once

#define AEGRIP_LINK_FRAMEWORK(name) __asm__(".linker_option \"-framework\", \"" name "\"")

AEGRIP_LINK_FRAMEWORK("Foundation");
AEGRIP_LINK_FRAMEWORK("AppKit");
AEGRIP_LINK_FRAMEWORK("AVFoundation");
AEGRIP_LINK_FRAMEWORK("AVKit");
AEGRIP_LINK_FRAMEWORK("CoreGraphics");
AEGRIP_LINK_FRAMEWORK("CoreMedia");
AEGRIP_LINK_FRAMEWORK("CoreServices");
AEGRIP_LINK_FRAMEWORK("CoreText");
AEGRIP_LINK_FRAMEWORK("ImageIO");
AEGRIP_LINK_FRAMEWORK("IOSurface");
AEGRIP_LINK_FRAMEWORK("Metal");
AEGRIP_LINK_FRAMEWORK("QuartzCore");
AEGRIP_LINK_FRAMEWORK("SceneKit");
AEGRIP_LINK_FRAMEWORK("Security");
AEGRIP_LINK_FRAMEWORK("Vision");
AEGRIP_LINK_FRAMEWORK("WebKit");

#undef AEGRIP_LINK_FRAMEWORK
