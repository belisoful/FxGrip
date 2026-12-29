// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FrameKernel.hpp
	@brief A Slang kernel that renders a frame, on the CPU or on the GPU the host rendered it on.

	Introduced in AEGrip 0.1.0. An effect keeps a `FrameKernel` as a member and calls `run` in
	`Effect::render`. The same call serves every render path.
*/
#pragma once

#include <aegrip/ae/effect/RenderFrame.hpp>
#include <aegrip/core/Error.hpp>
#include <aegrip/core/KernelMetadata.hpp>
#include <aegrip/core/Value.hpp>
#include <aegrip/gpu/KernelBuilds.hpp>
#include <aegrip/gpu/KernelCpu.hpp>

#include <initializer_list>
#include <memory>
#include <string_view>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The color a kernel reads and writes. Adobe's frames hold straight color. */
enum class KernelAlpha : std::uint8_t {
	Straight = 0,
	/*! The color times its alpha, which a kernel needs that filters, blends, or composites. The frame is
	    converted around the kernel, on its own device. The kernels of FxGrip and OfxGrip have this form. */
	Premultiplied,
};

/*! What one run of a kernel gets. Each name is a key of the kernel's metadata. Introduced in AEGrip 0.1.0. */
struct KernelRun {
	using Input = std::pair<std::string_view, Value>;
	/*! An image that shows with its center at another place. */
	struct Placement {
		std::string_view key;
		Point2D center;   /*!< In the frame's pixels with y down, as a point parameter gives it. */
		double scale{1};  /*!< 1 shows the image at its own size. 0 or less shows nothing of it. */
	};

	/*! A value for each uniform and constant. */
	std::vector<Input> inputs;
	/*! The layers for the textures without a key, in order. */
	std::vector<LayerRequest> sources{LayerRequest{1}};
	/*! The layers for the textures of an `imageref` and of the kernel's `frames`. One left out is transparent. */
	std::vector<std::pair<std::string_view, LayerRequest>> layers;
	/*! Pictures the effect made, for an `imageref`, a gradient (`gradientImage`), or curves (`curveSetImage`). The numbers reach the kernel as
	    they are. The size of a picture with a render scale of 1 is in full-resolution pixels. */
	std::vector<std::pair<std::string_view, std::shared_ptr<const ImageBuffer>>> pictures;
	std::vector<Placement> placements;
};

/*! A kernel with its builds. Constant after it is made, and safe on several threads at once. */
class FrameKernel {
public:
	/*! A value by the key of the kernel's metadata. */
	using Input = KernelRun::Input;

	/*! Takes a kernel that `aegrip_add_kernels` embedded: `FrameKernel(AEGRIP_KERNEL(Name))`. */
	explicit FrameKernel(const EmbeddedKernel& kernel, KernelAlpha alpha = KernelAlpha::Straight);

	/*! Whether the kernel has a build for an API. `None` is the CPU. */
	bool runsOn(GpuApi api) const noexcept { return builds_.find(api) != nullptr; }

	/*! Computes the frame's area.

		@param inputs A value for each uniform and constant that the kernel binds to a key. A key in
		              `pixelUnits` takes a length at full resolution, or a point as the frame's
		              parameters give it. The kernel gets both in the frame's pixels, with y up.
		@param sources The layers for the kernel's textures, in order.

		A wrong or missing key is a mistake in the effect's code and throws. */
	Error run(const RenderFrame& frame, std::initializer_list<Input> inputs, std::initializer_list<LayerRequest> sources = {LayerRequest{1}}) const;
	/*! The same for a kernel with images of its own. */
	Error run(const RenderFrame& frame, const KernelRun& given) const;

private:
	KernelBuilds builds_;
	KernelMetadata metadata_;
	KernelAlpha alpha_;
};

AEGRIP_NAMESPACE_END
