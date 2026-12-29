// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/effect/ClipPreferences.hpp>

OFXGRIP_NAMESPACE_BEGIN

void writeClipPreferences(const ClipPreferences& preferences, const PropertySet& outArgs)
{
	// FxPlug asks before any instance exists, through `properties:error:`, so the adapter reads the
	// struct itself.
	(void)preferences;
	(void)outArgs;
}

OFXGRIP_NAMESPACE_END
