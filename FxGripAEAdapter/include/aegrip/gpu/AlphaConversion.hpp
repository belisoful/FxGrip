// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  AlphaConversion.hpp
	@brief Converts a frame between straight and premultiplied color, on the frame's own device.

	Introduced in AEGrip 0.1.0. Adobe's frames hold straight color, and FxGrip's and OfxGrip's effects
	compute on premultiplied color. The pass also changes the channel order and the depth.
*/
#pragma once

#include <aegrip/gpu/KernelEngine.hpp>

#include <functional>

AEGRIP_NAMESPACE_BEGIN

/*! What a conversion needs from the render around it. */
struct AlphaPass {
	/*! Whether row 0 of a GPU frame is the bottom row. */
	bool rowsAscend{false};
	ThreadingService* threading{nullptr};
	std::function<bool()> abort;
};

/*! A copy of an image in premultiplied 32-bit float RGBA, over the same bounds. A premultiplied RGBA
    float image comes back as it is, and so does an image that is not connected. The result owns its
    pixels. */
Error premultipliedImage(const KernelImage& image, const AlphaPass& pass, KernelImage& out);
/*! An image that a render writes before `writePremultiplied`: premultiplied 32-bit float RGBA, clear on
    the CPU, on the device of `like`. */
Error makePremultipliedImage(const KernelImage& like, const RectI& bounds, KernelImage& out);
/*! Writes a premultiplied image into a frame, over a window, in the frame's own alpha, order, and depth. */
Error writePremultiplied(const KernelImage& image, const KernelImage& frame, const RectI& window, const AlphaPass& pass);
/*! Copies a frame into another one of the same alpha, over a window. The channel order and the depth may
    differ. */
Error copyFrame(const KernelImage& source, const KernelImage& frame, const RectI& window, const AlphaPass& pass);

AEGRIP_NAMESPACE_END
