// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/gpu/FrameExtras.hpp>

#include <aegrip/gpu/PixelStage.hpp>

#include <algorithm>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

using MakeGpuLivePublisher = std::unique_ptr<GpuLivePublisher> (*)(const std::shared_ptr<LiveImageFeed>& feed);

struct GpuLivePublishers {
	std::mutex mutex;
	std::map<GpuApi, MakeGpuLivePublisher> make;
};

GpuLivePublishers& gpuLivePublishers()
{
	static GpuLivePublishers publishers;
	return publishers;
}

/*! The part of a picture inside `area`, as the 32-bit float RGBA an upload takes. */
ImageBuffer uploadPixels(const ImageView& picture, const RectI& area)
{
	ImageDesc desc;
	desc.bounds = area;
	desc.regionOfDefinition = area;
	desc.depth = BitDepth::Float;
	desc.components = Components::RGBA;
	desc.premultiplication = Premultiplication::Premultiplied;
	ImageBuffer pixels(desc);
	// Over a transparent image, a picture keeps its values.
	compositeOver(picture, 1.0f, pixels.view(), area);
	return pixels;
}

}  // namespace

Error compositeOver(const KernelImage& frame, const FramePass& pass, const ImageView& picture, float opacity)
{
	if (!picture.valid() || picture.desc.components == Components::None) {
		return Error::make(ErrorCode::InvalidParameter, "The picture has no pixels");
	}
	const RectI limit = pass.window.empty() ? frame.bounds() : pass.window.intersect(frame.bounds());
	const RectI area = limit.intersect(picture.desc.bounds);
	const float scale = std::clamp(opacity, 0.0f, 1.0f);
	if (area.empty() || !(scale > 0)) {
		return Error::none();
	}
	PixelStage stage;
	stage.operation = PixelOperation::Over;
	stage.mix = scale;
	stage.original = frame;
	stage.destination = frame;
	stage.window = area;
	stage.threading = pass.threading;
	stage.abort = pass.abort;
	stage.image.connected = true;
	if (!frame.isGpu()) {
		stage.image.cpu = picture;
		return runPixelStage(stage);
	}
	KernelBackend* backend = KernelEngine::shared().backend(frame.gpu.api);
	if (backend == nullptr || !backend->available()) {
		return Error::make(ErrorCode::Unsupported, "No picture is drawn on this API").with("api", std::string(toString(frame.gpu.api)));
	}
	const ImageBuffer pixels = uploadPixels(picture, area);
	stage.rowsAscend = false;
	if (Error error = backend->uploadImage(frame, mirroredRows(pixels.view()), stage.image)) {
		return error;
	}
	return runPixelStage(stage);
}

Error drawText(const KernelImage& frame, const FramePass& pass, std::string_view utf8, const TextStyle& style, int x, int y)
{
	const std::optional<ImageBuffer> text = textImage(utf8, style, 0);
	if (!text) {
		return Error::make(textRenderingAvailable() ? ErrorCode::InvalidParameter : ErrorCode::Unsupported, "The text has no image");
	}
	ImageView placed = text->view();
	placed.desc.bounds = {x, y, x + placed.desc.bounds.width(), y + placed.desc.bounds.height()};
	placed.desc.regionOfDefinition = placed.desc.bounds;
	return compositeOver(frame, pass, placed);
}

void registerGpuLivePublisher(GpuApi api, MakeGpuLivePublisher make)
{
	const std::lock_guard lock(gpuLivePublishers().mutex);
	gpuLivePublishers().make[api] = make;
}

struct LiveImagePublisher::Impl {
	std::mutex mutex;
	std::map<GpuApi, std::unique_ptr<GpuLivePublisher>> devices;

	/*! The publisher of a device, or null for one no library drives. */
	GpuLivePublisher* device(GpuApi api, const std::shared_ptr<LiveImageFeed>& feed)
	{
		const std::lock_guard lock(mutex);
		std::unique_ptr<GpuLivePublisher>& own = devices[api];
		if (own == nullptr) {
			MakeGpuLivePublisher make = nullptr;
			{
				const std::lock_guard registry(gpuLivePublishers().mutex);
				const auto found = gpuLivePublishers().make.find(api);
				make = found == gpuLivePublishers().make.end() ? nullptr : found->second;
			}
			own = make == nullptr ? nullptr : make(feed);
		}
		return own.get();
	}
};

LiveImagePublisher::LiveImagePublisher(std::shared_ptr<LiveImageFeed> feed)
: feed_(feed != nullptr ? std::move(feed) : std::make_shared<LiveImageFeed>(0)), impl_(std::make_unique<Impl>())
{
}

LiveImagePublisher::~LiveImagePublisher() = default;

bool LiveImagePublisher::publish(std::size_t slot, const KernelImage& image)
{
	if (!image.connected || slot >= feed_->slotCount() || !feed_->watched()) {
		return false;
	}
	if (!image.isGpu()) {
		return feed_->publish(slot, image.cpu);
	}
	GpuLivePublisher* device = impl_->device(image.gpu.api, feed_);
	return device != nullptr && device->publish(slot, image.gpu);
}

AEGRIP_NAMESPACE_END
