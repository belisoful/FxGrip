// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "Render.hpp"

#include "EditHost.hpp"
#include "Module.hpp"

#include <aegrip/ae/effect/RenderFrame.hpp>

#include <algorithm>
#include <cstring>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

/*! A queue of FxGrip's for the time of a render. */
class Queue {
public:
	explicit Queue(FxImageTile* tile) : queue_([FxGripMTLDeviceCache commandQueueForImageTile:tile]) {}
	~Queue() { [FxGripMTLDeviceCache returnCommandQueue:queue_]; }
	Queue(const Queue&) = delete;
	Queue& operator=(const Queue&) = delete;
	id<MTLCommandQueue> get() const noexcept { return queue_; }
	/*! Returns when the queue's work is done. */
	void finish() const
	{
		id<MTLCommandBuffer> last = [queue_ commandBuffer];
		[last commit];
		[last waitUntilCompleted];
	}

private:
	id<MTLCommandQueue> queue_;
};

class TileHost final : public RenderHost {
public:
	/*! Without a queue the render runs on the processor. */
	TileHost(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, const RenderSnapshot& snapshot, id<MTLDevice> device, id<MTLCommandQueue> queue)
	: declaration_(declaration), images_(images), snapshot_(snapshot), device_(device), queue_(queue), profile_(hostProfile(state.hasScene))
	{
	}
	const SharedFrame* written() const noexcept { return output_.buffer == nil ? nullptr : &output_; }

	const HostProfile& profile() const noexcept override { return profile_; }
	Result<HostPixels> layer(const LayerCheckout& checkout) override
	{
		const std::uint32_t layer = checkout.layer == kParameterIdRoot ? 0u : static_cast<std::uint32_t>(checkout.layer);
		const RenderImages::Source* source = images_.source(layer, checkout.time);
		if (source == nullptr || source->tile == nil) {
			return Error::make(ErrorCode::HostCall, "The application handed over no frame.").with("layer", std::to_string(layer));
		}
		Result<SharedFrame> frame = readTile(source->tile, source->grid, source->place, checkout.extent.available, device_);
		if (!frame.ok()) {
			return frame.error();
		}
		if (layer == 0 && checkout.time == snapshot_.info().time && checkout.extent.available == source->rect && hasButton()) {
			LastInput::keep(snapshot_.instanceId(), checkout.time, frame.value(), snapshot_.info().pixelAspect);
		}
		layers_.push_back(frame.value());
		return layers_.back().pixels(queue_);
	}
	Result<HostPixels> output() override
	{
		Result<SharedFrame> frame = SharedFrame::make(device_, snapshot_.result());
		if (!frame.ok()) {
			return frame.error();
		}
		output_ = frame.value();
		std::memset(output_.buffer.contents, 0, output_.buffer.length);
		return output_.pixels(queue_);
	}
	ThreadingService& threading() override { return threads_; }
	// FxPlug does not tell a plug-in that it no longer needs a frame.
	bool aborted() override { return false; }

private:
	/*! Only a button asks for the frame in the viewer. */
	bool hasButton() const
	{
		const auto& specs = declaration_.params().specs();
		return std::any_of(specs.begin(), specs.end(), [](const ParamSpec& spec) { return spec.type == ParamType::Button; });
	}

	const EffectDeclaration& declaration_;
	const RenderImages& images_;
	const RenderSnapshot& snapshot_;
	id<MTLDevice> device_;
	id<MTLCommandQueue> queue_;
	HostProfile profile_;
	std::vector<SharedFrame> layers_;
	SharedFrame output_;
	SystemThreads threads_;
};

PixelRect requestedOf(const EffectDeclaration& declaration, const RenderImages& images, FxRect tile)
{
	const PixelRect asked = fromTileRect(tile, images.grid(), images.destination());
	return declaration.descriptor().expandsOutput ? asked : asked.intersect(images.grid().rect());
}

Error renderOn(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, const PixelRect& requested, FxImageTile* destination, const Queue* queue)
{
	RenderInfo info = images.info(state, requested);
	info.gpu = queue != nullptr;
	const auto snapshot = replay(declaration, state, images, info);
	if (!snapshot.ok()) {
		return snapshot.error();
	}
	id<MTLDevice> device = [FxGripMTLDeviceCache metalDeviceFromID:destination.deviceRegistryID];
	TileHost host(declaration, state, images, *snapshot.value(), device, queue == nullptr ? nil : queue->get());
	Error failed;
	try {
		failed = RenderFrame::run(declaration, *snapshot.value(), host);
	} catch (...) {
		failed = caught();
	}
	if (queue != nullptr) {
		// The frames live as long as the work on them.
		queue->finish();
	}
	return failed ? failed : writeTile(destination, images.grid(), images.destination(), host.written());
}

}  // namespace

Result<FxRect> outputRect(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images)
{
	const PixelRect layer = images.grid().rect();
	if (!declaration.descriptor().expandsOutput) {
		return toTileRect(layer, images.grid(), images.destination());
	}
	RenderInfo info = images.info(state, layer);
	info.gpu = declaration.descriptor().rendersOnGpu;
	const auto snapshot = replay(declaration, state, images, info);
	if (!snapshot.ok()) {
		return snapshot.error();
	}
	return toTileRect(snapshot.value()->largestResult(), images.grid(), images.destination());
}

Result<FxRect> sourceRect(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, std::size_t source, FxRect destinationTile)
{
	const PixelRect requested = requestedOf(declaration, images, destinationTile);
	if (source >= images.sources().size() || images.sources()[source].tile == nil || requested.empty()) {
		return FxGripRectZero();
	}
	RenderInfo info = images.info(state, requested);
	info.gpu = declaration.descriptor().rendersOnGpu;
	const auto snapshot = replay(declaration, state, images, info);
	if (!snapshot.ok()) {
		return snapshot.error();
	}
	const RenderImages::Source& wanted = images.sources()[source];
	PixelRect area;
	for (const LayerCheckout& checkout : snapshot.value()->layers()) {
		const std::uint32_t layer = checkout.layer == kParameterIdRoot ? 0u : static_cast<std::uint32_t>(checkout.layer);
		if (images.source(layer, checkout.time) == &wanted) {
			area = area.unite(checkout.extent.available);
		}
	}
	return FxGripRectIntersection(toTileRect(area, wanted.grid, wanted.place), wanted.tile.imagePixelBounds);
}

Error renderTile(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, FxImageTile* destination)
{
	const PixelRect requested = requestedOf(declaration, images, destination.tilePixelBounds);
	if (requested.empty()) {
		return writeTile(destination, images.grid(), images.destination(), nullptr);
	}
	if (declaration.flags().has(EffectFlag::GpuFloat)) {
		const Queue queue(destination);
		Error failed = queue.get() == nil ? Error::make(ErrorCode::MissingHostFeature, "No command queue of the graphics card is free.") : renderOn(declaration, state, images, requested, destination, &queue);
		if (!failed) {
			return failed;
		}
		logOnce(declaration.descriptor().name + ": the graphics card did not render, so the processor does. " + failed.describe());
	}
	return renderOn(declaration, state, images, requested, destination, nullptr);
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
