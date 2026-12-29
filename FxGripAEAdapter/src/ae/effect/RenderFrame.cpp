// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/RenderFrame.hpp>

#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <map>
#include <cstring>
#include <exception>
#include <mutex>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! A mistake in the effect's code. The bridge's catch boundary reports it. */
[[noreturn]] void misuse(std::string why)
{
	throw AEGripException(Error::make(ErrorCode::Render, "The effect failed.", std::move(why)));
}

/*! What is wrong with pixels the host handed over. */
Error problemWith(const HostPixels& pixels)
{
	const auto broken = [](std::string why) { return Error::make(ErrorCode::HostCall, "The host handed over a frame that AEGrip cannot use.", std::move(why)); };
	if (pixels.bounds.empty()) {
		return Error::none();
	}
	if (pixels.data == nullptr) {
		return broken("the frame has no memory");
	}
	if (pixels.rowBytes < static_cast<std::ptrdiff_t>(pixelBytesOf(pixels.format)) * pixels.bounds.width()) {
		return broken("a row holds fewer bytes than its pixels");
	}
	if (pixels.api != GpuApi::None && pixels.rows != RowOrder::TopFirst) {
		return broken("a GPU frame does not start at the top row");
	}
	return Error::none();
}

/*! The storage type of a depth, and its white for the integer ones. The row loops run once per pixel of
    a frame, so they convert in place where `readComponent` would be a call per channel. */
template <BitDepth kDepth>
struct Storage {
	using Type = std::uint8_t;
	static constexpr float kWhite = 255.0f;
};
template <>
struct Storage<BitDepth::UInt15> {
	using Type = std::uint16_t;
	static constexpr float kWhite = 32768.0f;
};
template <>
struct Storage<BitDepth::Half> {
	using Type = std::uint16_t;
};
template <>
struct Storage<BitDepth::Float> {
	using Type = float;
};

template <BitDepth kDepth>
float toFloat(typename Storage<kDepth>::Type stored) noexcept
{
	if constexpr (kDepth == BitDepth::Float) {
		return stored;
	} else if constexpr (kDepth == BitDepth::Half) {
		return halfToFloat(stored);
	} else {
		return static_cast<float>(stored) / Storage<kDepth>::kWhite;
	}
}

template <BitDepth kDepth>
typename Storage<kDepth>::Type fromFloat(float value) noexcept
{
	if constexpr (kDepth == BitDepth::Float) {
		return value;
	} else if constexpr (kDepth == BitDepth::Half) {
		return floatToHalf(value);
	} else {
		// The first comparison sends a NaN to 0, as `writeComponent` does.
		const float inside = value > 0.0f ? std::min(value, 1.0f) : 0.0f;
		return static_cast<typename Storage<kDepth>::Type>(inside * Storage<kDepth>::kWhite + 0.5f);
	}
}

template <BitDepth kDepth, ChannelOrder kOrder>
void decode(const std::uint8_t* from, std::span<PixelF> to) noexcept
{
	typename Storage<kDepth>::Type stored[4];
	for (PixelF& pixel : to) {
		std::memcpy(stored, from, sizeof stored);
		pixel = {toFloat<kDepth>(stored[channelIndex(kOrder, 0)]), toFloat<kDepth>(stored[channelIndex(kOrder, 1)]), toFloat<kDepth>(stored[channelIndex(kOrder, 2)]), toFloat<kDepth>(stored[channelIndex(kOrder, 3)])};
		from += sizeof stored;
	}
}

template <BitDepth kDepth, ChannelOrder kOrder>
void encode(std::span<const PixelF> from, std::uint8_t* to) noexcept
{
	typename Storage<kDepth>::Type stored[4];
	for (const PixelF& pixel : from) {
		stored[channelIndex(kOrder, 0)] = fromFloat<kDepth>(pixel.r);
		stored[channelIndex(kOrder, 1)] = fromFloat<kDepth>(pixel.g);
		stored[channelIndex(kOrder, 2)] = fromFloat<kDepth>(pixel.b);
		stored[channelIndex(kOrder, 3)] = fromFloat<kDepth>(pixel.a);
		std::memcpy(to, stored, sizeof stored);
		to += sizeof stored;
	}
}

/*! Calls `use` with the depth and the order of a format as types. */
template <typename Use>
void withLayout(PixelFormat format, const Use& use)
{
	switch (format) {
	case PixelFormat::Argb8:
		return use.template operator()<BitDepth::UInt8, ChannelOrder::ARGB>();
	case PixelFormat::Argb16:
		return use.template operator()<BitDepth::UInt15, ChannelOrder::ARGB>();
	case PixelFormat::Argb32f:
		return use.template operator()<BitDepth::Float, ChannelOrder::ARGB>();
	case PixelFormat::Bgra8:
		return use.template operator()<BitDepth::UInt8, ChannelOrder::BGRA>();
	case PixelFormat::Bgra16f:
		return use.template operator()<BitDepth::Half, ChannelOrder::BGRA>();
	case PixelFormat::Bgra32f:
		return use.template operator()<BitDepth::Float, ChannelOrder::BGRA>();
	}
}

/*! The part of a row of `count` pixels from `left` that lies inside the bounds. */
struct Overlap {
	std::size_t skip{0};
	std::size_t count{0};
};

Overlap overlapOf(const PixelRect& bounds, int left, int y, std::size_t count) noexcept
{
	if (bounds.empty() || y < bounds.top || y >= bounds.bottom) {
		return {};
	}
	const std::int64_t first = std::max<std::int64_t>(left, bounds.left);
	const std::int64_t end = std::min<std::int64_t>(static_cast<std::int64_t>(left) + static_cast<std::int64_t>(count), bounds.right);
	return end <= first ? Overlap{} : Overlap{static_cast<std::size_t>(first - left), static_cast<std::size_t>(end - first)};
}

/*! The functions that draw a mark, one for each kind of device. */
struct GpuWatermarks {
	std::mutex mutex;
	std::map<GpuApi, GpuWatermark> draw;
};

GpuWatermarks& gpuWatermarks()
{
	static GpuWatermarks watermarks;
	return watermarks;
}

}  // namespace

std::string_view toString(PixelFormat format) noexcept
{
	switch (format) {
	case PixelFormat::Argb8:
		return "argb8";
	case PixelFormat::Argb16:
		return "argb16";
	case PixelFormat::Argb32f:
		return "argb32f";
	case PixelFormat::Bgra8:
		return "bgra8";
	case PixelFormat::Bgra16f:
		return "bgra16f";
	case PixelFormat::Bgra32f:
		return "bgra32f";
	}
	return "unknown";
}

std::uint8_t* FrameImage::address(int x, int y) const noexcept
{
	const PixelRect& b = pixels_.bounds;
	const std::ptrdiff_t row = pixels_.rows == RowOrder::TopFirst ? y - b.top : b.bottom - 1 - y;
	return static_cast<std::uint8_t*>(pixels_.data) + row * pixels_.rowBytes + static_cast<std::ptrdiff_t>(x - b.left) * static_cast<std::ptrdiff_t>(pixelBytesOf(pixels_.format));
}

void FrameImage::readRow(int left, int y, std::span<PixelF> out) const noexcept
{
	const Overlap inside = empty() || isGpu() ? Overlap{} : overlapOf(pixels_.bounds, left, y, out.size());
	std::fill(out.begin(), out.end(), PixelF{});
	if (inside.count == 0) {
		return;
	}
	const std::uint8_t* from = address(left + static_cast<int>(inside.skip), y);
	withLayout(pixels_.format, [&]<BitDepth kDepth, ChannelOrder kOrder>() { decode<kDepth, kOrder>(from, out.subspan(inside.skip, inside.count)); });
}

void FrameImage::writeRow(int left, int y, std::span<const PixelF> in) const noexcept
{
	const Overlap inside = empty() || isGpu() ? Overlap{} : overlapOf(pixels_.bounds, left, y, in.size());
	if (inside.count == 0) {
		return;
	}
	std::uint8_t* to = address(left + static_cast<int>(inside.skip), y);
	withLayout(pixels_.format, [&]<BitDepth kDepth, ChannelOrder kOrder>() { encode<kDepth, kOrder>(in.subspan(inside.skip, inside.count), to); });
}

PixelF FrameImage::at(int x, int y) const noexcept
{
	PixelF out;
	readRow(x, y, {&out, 1});
	return out;
}

PixelF FrameImage::sample(double x, double y) const noexcept
{
	const PixelRect& b = pixels_.bounds;
	// Outside this range no pixel contributes. The test also keeps a NaN out of the conversion below.
	if (empty() || !(x > b.left - 1.0 && x < b.right + 1.0 && y > b.top - 1.0 && y < b.bottom + 1.0)) {
		return {};
	}
	const double left = std::floor(x - 0.5);
	const double top = std::floor(y - 0.5);
	const float across = static_cast<float>(x - 0.5 - left);
	const float down = static_cast<float>(y - 0.5 - top);
	PixelF upper[2];
	PixelF lower[2];
	readRow(static_cast<int>(left), static_cast<int>(top), upper);
	readRow(static_cast<int>(left), static_cast<int>(top) + 1, lower);
	if (across == 0.0f && down == 0.0f) {
		return upper[0];
	}
	PixelF sum;
	const auto add = [&sum](const PixelF& pixel, float weight) {
		const PixelF p = pixel.premultiplied();
		sum = {sum.r + p.r * weight, sum.g + p.g * weight, sum.b + p.b * weight, sum.a + p.a * weight};
	};
	add(upper[0], (1 - across) * (1 - down));
	add(upper[1], across * (1 - down));
	add(lower[0], (1 - across) * down);
	add(lower[1], across * down);
	return sum.straight();
}

ImageView cpuView(const HostPixels& pixels, int layerHeight, double pixelAspect)
{
	ImageView view;
	view.desc.bounds = pixels.bounds.toRectI(layerHeight);
	view.desc.regionOfDefinition = view.desc.bounds;
	view.desc.depth = depthOf(pixels.format);
	view.desc.channelOrder = channelOrderOf(pixels.format);
	view.desc.premultiplication = Premultiplication::Unpremultiplied;
	view.desc.pixelAspect = pixelAspect;
	if (pixels.api != GpuApi::None) {
		return view;
	}
	// A view starts at the bottom row, wherever that row is in memory.
	auto* first = static_cast<std::uint8_t*>(pixels.data);
	view.data = pixels.rows == RowOrder::TopFirst ? first + static_cast<std::ptrdiff_t>(pixels.bounds.height() - 1) * pixels.rowBytes : first;
	view.rowBytes = pixels.rows == RowOrder::TopFirst ? -pixels.rowBytes : pixels.rowBytes;
	return view;
}

KernelImage FrameImage::forKernel(int layerHeight, const RenderInfo& info) const
{
	KernelImage image;
	if (empty()) {
		return image;
	}
	const ImageView view = cpuView(pixels_, layerHeight, info.pixelAspect);
	ImageDesc desc = view.desc;
	desc.field = info.field;
	desc.renderScale = info.downsample;
	image.connected = true;
	if (isGpu()) {
		image.gpu.api = pixels_.api;
		image.gpu.device = pixels_.device;
		image.gpu.queue = pixels_.queue;
		image.gpu.handle = pixels_.data;
		image.gpu.desc = desc;
		image.gpu.rowBytes = pixels_.rowBytes;
		return image;
	}
	image.cpu = {desc, view.data, view.rowBytes};
	return image;
}

const FrameImage& RenderFrame::layer(LayerRequest request) const
{
	for (const Layer& layer : layers_) {
		if (layer.request == request) {
			return layer.image;
		}
	}
	misuse("render reads the layer request " + std::to_string(request.number) + ", which preRender did not make");
}

Error RenderFrame::forEachRow(const std::function<void(int left, int y, std::span<PixelF> row)>& work) const
{
	if (isGpu()) {
		misuse("render reads the pixels of a GPU frame. A kernel does that");
	}
	ThreadingService& threads = host_.threading();
	const unsigned height = static_cast<unsigned>(area_.height());
	if (height == 0) {
		return Error::none();
	}
	// Several bands per thread keep the threads busy where rows differ in cost, and bound the time to
	// notice an abort.
	const unsigned bands = threads.isSpawnedThread() ? 1 : std::clamp(threads.cpuCount() * 4, 1u, height);
	std::atomic<bool> stopped{false};
	std::mutex mutex;
	std::exception_ptr failure;
	const auto run = [&](unsigned index, unsigned count) {
		const auto edge = [&](unsigned band) { return area_.top + static_cast<int>(static_cast<std::uint64_t>(height) * band / count); };
		// An exception must not leave through the host's thread.
		try {
			std::vector<PixelF> row(static_cast<std::size_t>(area_.width()));
			for (int y = edge(index); y < edge(index + 1); ++y) {
				if (stopped || aborted()) {
					stopped = true;
					return;
				}
				work(area_.left, y, row);
				output_.writeRow(area_.left, y, row);
			}
		} catch (...) {
			stopped = true;
			const std::lock_guard lock(mutex);
			if (failure == nullptr) {
				failure = std::current_exception();
			}
		}
	};
	Error error;
	if (bands == 1) {
		run(0, 1);
	} else {
		error = threads.parallelFor(bands, run);
	}
	if (failure != nullptr) {
		std::rethrow_exception(failure);
	}
	if (error) {
		return error;
	}
	return stopped ? Error::cancelled() : Error::none();
}

Error RenderFrame::copy(LayerRequest source) const
{
	const FrameImage& image = layer(source);
	// Every format goes through floats and back without a change.
	return forEachRow([&image](int left, int y, std::span<PixelF> row) { image.readRow(left, y, row); });
}

void registerGpuWatermark(GpuApi api, GpuWatermark draw)
{
	const std::lock_guard lock(gpuWatermarks().mutex);
	gpuWatermarks().draw[api] = draw;
}

Error RenderFrame::draw(const Watermark& mark) const
{
	const RenderInfo& frame = info();
	const KernelImage image = output_.forKernel(frame.layerHeight, frame);
	const RectI window = area_.toRectI(frame.layerHeight);
	const Point2D size{static_cast<double>(frame.layerWidth), static_cast<double>(frame.layerHeight)};
	if (!isGpu()) {
		mark.composite(image.cpu, window, size);
		return Error::none();
	}
	GpuWatermark draw = nullptr;
	{
		const std::lock_guard lock(gpuWatermarks().mutex);
		const auto found = gpuWatermarks().draw.find(image.gpu.api);
		draw = found == gpuWatermarks().draw.end() ? nullptr : found->second;
	}
	// A frame without its mark must not leave the effect.
	return draw == nullptr ? Error::make(ErrorCode::Unsupported, "The effect failed.", "no function draws a watermark on this device") : draw(image.gpu, window, size, mark);
}

void RenderFrame::bind(KernelDispatch& dispatch, std::initializer_list<LayerRequest> sources) const
{
	const RenderInfo& frame = info();
	dispatch.destination = output_.forKernel(frame.layerHeight, frame);
	dispatch.window = area_.toRectI(frame.layerHeight);
	dispatch.imageBounds = snapshot_.largestResult().toRectI(frame.layerHeight);
	dispatch.pixelScale = frame.downsample;
	// Adobe's GPU frames start at the top row, and the CPU backend follows them.
	dispatch.rowsAscend = false;
	dispatch.threading = &host_.threading();
	dispatch.abort = [&host = host_]() { return host.aborted(); };
	dispatch.sources.clear();
	for (const LayerRequest source : sources) {
		dispatch.sources.push_back(kernelImage(source));
	}
}

Error RenderFrame::load()
{
	if (snapshot_.result().empty()) {
		return Error::none();
	}
	// The layers come first. After Effects gives out the output only after the first layer.
	for (const LayerCheckout& checkout : snapshot_.layers()) {
		FrameImage image;
		if (checkout.extent.connected && !checkout.extent.available.empty()) {
			Result<HostPixels> pixels = host_.layer(checkout);
			if (!pixels.ok()) {
				return pixels.error();
			}
			if (Error problem = problemWith(pixels.value())) {
				return problem.with("image", std::to_string(checkout.request.number));
			}
			image = FrameImage(pixels.value());
		}
		layers_.push_back({checkout.request, image});
	}
	Result<HostPixels> output = host_.output();
	if (!output.ok()) {
		return output.error();
	}
	if (Error problem = problemWith(output.value())) {
		return problem.with("image", "output");
	}
	output_ = FrameImage(output.value());
	area_ = snapshot_.result().intersect(output_.bounds());
	for (const Layer& layer : layers_) {
		if (!area_.empty() && !layer.image.empty() && layer.image.host().api != output_.host().api) {
			return Error::make(ErrorCode::HostCall, "The host handed over a frame that AEGrip cannot use.", "a layer and the output are not on the same device");
		}
	}
	return Error::none();
}

Error RenderFrame::run(const EffectDeclaration& declaration, const RenderSnapshot& snapshot, RenderHost& host)
{
	RenderFrame frame(snapshot, host);
	if (Error error = frame.load()) {
		return error;
	}
	return frame.area_.empty() ? Error::none() : declaration.render(frame);
}

AEGRIP_NAMESPACE_END
