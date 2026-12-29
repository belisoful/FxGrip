// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  KernelBackends.hpp
	@brief Registers the GPU kernel backends of this build with the kernel engine.
	@discussion The FxPlug form of OfxGrip's header, which brings the build's settings along.
*/
#pragma once

#include <ofxgrip/bridge/Config.hpp>
#include <ofxgrip/core/Types.hpp>

OFXGRIP_NAMESPACE_BEGIN

/*! The first call registers Metal. It comes before the first render, from an effect's description. */
void registerKernelBackends();

OFXGRIP_NAMESPACE_END
