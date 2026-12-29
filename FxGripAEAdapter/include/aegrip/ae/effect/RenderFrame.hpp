// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  RenderFrame.hpp
	@brief The pixels of one render: the layers `preRender` requested, and the output.

	Introduced in AEGrip 0.1.0. Positions are layer pixels with y down, as in `PreRender`. Color is
	straight: it is not multiplied by alpha, as Adobe hosts hand it to an effect.

	A kernel works with y up. `bind` hands it every image in one space whose origin is the lower left
	corner of the layer the effect is on, so a layer of another size stays aligned at the top left.
*/
#pragma once

#include <aegrip/ae/effect/PixelFormat.hpp>
#include <aegrip/ae/effect/PixelRect.hpp>
#include <aegrip/ae/effect/RenderSnapshot.hpp>
#include <aegrip/ae/host/HostProfile.hpp>
#include <aegrip/core/Error.hpp>
#include <aegrip/core/Image.hpp>
#include <aegrip/core/Services.hpp>
#include <aegrip/core/Watermark.hpp>
#include <aegrip/gpu/KernelEngine.hpp>

#include <cstddef>
#include <functional>
#include <initializer_list>
#include <span>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

class Effect;
class EffectDeclaration;

/*! Pixels the host owns. */
struct HostPixels {
	PixelFormat format{PixelFormat::Argb8};
	/*! The layer pixels the memory holds. */
	PixelRect bounds;
	/*! The first byte of the first row in memory, or the GPU's buffer. */
	void* data{nullptr};
	/*! The bytes from one row to the next in memory. */
	std::ptrdiff_t rowBytes{0};
	/*! Which row comes first in memory. A GPU frame starts at the top row. */
	RowOrder rows{RowOrder::TopFirst};
	/*! `None` for memory the CPU reads. */
	GpuApi api{GpuApi::None};
	void* device{nullptr};
	void* queue{nullptr};
};

/*! A view of CPU pixels in the kernel engine's coordinates: y up, from the bottom row of a layer that is
    `layerHeight` pixels high. The colors are straight. */
ImageView cpuView(const HostPixels& pixels, int layerHeight, double pixelAspect = 1.0);

/*! What a render needs from the host. The bridge implements it for each render path. */
class RenderHost {
public:
	virtual ~RenderHost() = default;
	virtual const HostProfile& profile() const noexcept = 0;
	/*! The pixels of a layer the pre-render requested. Called once per connected layer. */
	virtual Result<HostPixels> layer(const LayerCheckout& checkout) = 0;
	/*! The pixels to write. */
	virtual Result<HostPixels> output() = 0;
	virtual ThreadingService& threading() = 0;
	/*! Whether the user or the host cancelled the render. Called from any thread. */
	virtual bool aborted() = 0;
};

/*! One image of a render. An image without pixels reads as transparent black. */
class FrameImage {
public:
	FrameImage() = default;

	const PixelRect& bounds() const noexcept { return pixels_.bounds; }
	PixelFormat format() const noexcept { return pixels_.format; }
	bool empty() const noexcept { return pixels_.data == nullptr || pixels_.bounds.empty(); }
	bool isGpu() const noexcept { return pixels_.api != GpuApi::None; }
	/*! The memory as the host handed it over. */
	const HostPixels& host() const noexcept { return pixels_; }

	/*! A pixel of a CPU image. Transparent black outside the bounds. */
	PixelF at(int x, int y) const noexcept;
	/*! The color at a point, blended from the four pixels around it by their alpha. The center of the
	    pixel (0, 0) is at (0.5, 0.5). */
	PixelF sample(double x, double y) const noexcept;
	/*! Reads pixels from (left, y) rightward. Pixels outside the bounds are transparent black. */
	void readRow(int left, int y, std::span<PixelF> out) const noexcept;
	/*! Writes pixels from (left, y) rightward. Pixels outside the bounds are dropped. An integer
	    format clamps to 0 through 1 and rounds. */
	void writeRow(int left, int y, std::span<const PixelF> in) const noexcept;

	/*! The image as the kernel engine takes it. */
	KernelImage forKernel(int layerHeight, const RenderInfo& info) const;

private:
	friend class RenderFrame;
	explicit FrameImage(const HostPixels& pixels) noexcept : pixels_(pixels) {}
	std::uint8_t* address(int x, int y) const noexcept;
	HostPixels pixels_;
};

/*! Blends a mark over a GPU frame whose first row is the top one. */
using GpuWatermark = Error (*)(const GpuImage& image, const RectI& window, Point2D frameSize, const Watermark& mark);
/*! Registers the function that draws a mark on a kind of device. A library that drives a GPU calls it at
    its start, before any render. */
void registerGpuWatermark(GpuApi api, GpuWatermark draw);

/*! The object `Effect::render` works with. Its functions are safe on several threads at once. */
class RenderFrame {
public:
	const RenderSnapshot& snapshot() const noexcept { return snapshot_; }
	const RenderInfo& info() const noexcept { return snapshot_.info(); }
	const HostProfile& profile() const noexcept { return host_.profile(); }

	/*! A parameter's value at the frame's time. */
	template <typename Handle>
	decltype(auto) value(Handle handle) const
	{
		return snapshot_.value(handle);
	}
	/*! The key of the chosen popup entry. */
	const std::string& entry(PopupParam popup) const { return snapshot_.entry(popup); }
	/*! The mask a path parameter names, as `RenderSnapshot::path` gives it. */
	const PathData& path(PathParam path) const { return snapshot_.path(path); }
	/*! The author's sequence data as it was at pre-render. */
	template <FlatValue T>
	const T& instanceData() const
	{
		return snapshot_.template instanceData<T>();
	}
	/*! What `PreRender::keep` stored. */
	template <typename T>
	const T& kept() const
	{
		return snapshot_.template kept<T>();
	}

	/*! The output pixels to write. */
	const PixelRect& area() const noexcept { return area_; }
	const FrameImage& output() const noexcept { return output_; }
	/*! A layer `preRender` requested. Empty for a layer parameter set to None. */
	const FrameImage& layer(LayerRequest request) const;
	/*! Whether the frame lives on a GPU. Then only a kernel reads or writes it. */
	bool isGpu() const noexcept { return output_.isGpu(); }
	/*! Whether to stop. `forEachPixel` and a bound kernel ask by themselves. */
	bool aborted() const { return host_.aborted(); }
	/*! The threads of this render. */
	ThreadingService& threading() const { return host_.threading(); }

	/*! Computes every output pixel: `work(x, y)` returns its color. Rows run on several threads. The
	    result is `Cancelled` when the host stopped the render. */
	template <typename Work>
	Error forEachPixel(const Work& work) const
	{
		return forEachRow([&](int left, int y, std::span<PixelF> row) {
			for (std::size_t i = 0; i < row.size(); ++i) {
				row[i] = work(left + static_cast<int>(i), y);
			}
		});
	}
	/*! Computes every output pixel from the pixel of a layer at the same place:
	    `work(color, x, y)`. */
	template <typename Work>
	Error forEachPixel(LayerRequest source, const Work& work) const
	{
		const FrameImage& image = layer(source);
		return forEachRow([&](int left, int y, std::span<PixelF> row) {
			image.readRow(left, y, row);
			for (std::size_t i = 0; i < row.size(); ++i) {
				row[i] = work(row[i], left + static_cast<int>(i), y);
			}
		});
	}
	/*! Computes the output a row at a time: `work(left, y, row)` fills the row. */
	Error forEachRow(const std::function<void(int left, int y, std::span<PixelF> row)>& work) const;
	/*! Copies a layer to the output. */
	Error copy(LayerRequest source) const;
	/*! Draws a mark over the output, on the CPU or the GPU. It is placed on the layer. */
	Error draw(const Watermark& mark) const;

	/*! Fills in what a kernel dispatch takes from the frame: the destination, the window, the image
	    bounds, the scale, the row direction, the threads, and the positional sources in order. */
	void bind(KernelDispatch& dispatch, std::initializer_list<LayerRequest> sources = {kFirstLayer}) const;
	/*! A layer as an image that `KernelDispatch::keyedImages` or `frames` takes. */
	KernelImage kernelImage(LayerRequest request) const { return layer(request).forKernel(info().layerHeight, info()); }

	/*! Gets the pixels from the host, checks them, and calls the effect's `render`. The framework calls
	    this once per render, on any thread. A render with no output pixels ends at once. */
	static Error run(const EffectDeclaration& declaration, const RenderSnapshot& snapshot, RenderHost& host);

private:
	/*! `Effect::kInput`, which this header cannot name. */
	static constexpr LayerRequest kFirstLayer{1};
	struct Layer {
		LayerRequest request;
		FrameImage image;
	};
	RenderFrame(const RenderSnapshot& snapshot, RenderHost& host) noexcept : snapshot_(snapshot), host_(host) {}
	Error load();

	const RenderSnapshot& snapshot_;
	RenderHost& host_;
	PixelRect area_;
	FrameImage output_;
	std::vector<Layer> layers_;
};

AEGRIP_NAMESPACE_END
