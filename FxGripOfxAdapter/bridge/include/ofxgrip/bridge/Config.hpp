// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Config.hpp
	@brief The build settings OfxGrip's CMake files pass on the command line.
*/
#pragma once

/*! This build links Metal, so the kernel engine, the stages, and the live image use it. */
#ifndef OFXGRIP_HAS_METAL
#define OFXGRIP_HAS_METAL 1
#endif
