// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InputFrames.hpp
	@brief Reading the effect's input outside a render, and showing the progress of that.

	Introduced in AEGrip 0.1.0. A button that analyzes a layer reads its frames one by one with
	`ParamChange::readInput`. After Effects renders each frame when it is asked for.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Image.hpp>

#include <functional>

AEGRIP_NAMESPACE_BEGIN

/*! The work on a frame, which is valid until the work returns. The pixels are straight 32-bit float ARGB,
    y up. The description's region of definition is the layer. */
using InputUse = std::function<Error(const ImageView& frame)>;

/*! A progress window. It closes when the object ends. */
class ProgressDialog {
public:
	ProgressDialog() = default;
	virtual ~ProgressDialog() = default;
	ProgressDialog(const ProgressDialog&) = delete;
	ProgressDialog& operator=(const ProgressDialog&) = delete;
	/*! Shows how much is done, 0 to 1. Returns false once the user cancelled. */
	virtual bool update(double fraction)
	{
		(void)fraction;
		return true;
	}
};

AEGRIP_NAMESPACE_END
