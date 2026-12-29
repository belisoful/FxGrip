// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxPlugImages.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {
namespace {

std::shared_ptr<void> held(id object)
{
	return {const_cast<void*>(CFBridgingRetain(object)), [](void* p) { CFRelease(p); }};
}

TileImage placed(FxGripTilePixels *pixels, FxImageTile *tile, const FrameGeometry& geometry)
{
	return {pixels, geometry.bounds(tile, tile.tilePixelBounds), geometry.bounds(tile, tile.imagePixelBounds)};
}

}  // namespace

TileImage readTile(FxImageTile *tile, const FrameGeometry& geometry, NSError **error)
{
	return placed([FxGripTilePixels pixelsOfTile:tile error:error], tile, geometry);
}

TileImage makeTile(FxImageTile *tile, const FrameGeometry& geometry, NSError **error)
{
	return placed([FxGripTilePixels pixelsForTile:tile error:error], tile, geometry);
}

FrameImage frameImage(const TileImage& tile, const std::vector<Components>& components, const FrameGeometry& geometry, id<MTLCommandQueue> queue)
{
	const bool color = components.empty() || std::find(components.begin(), components.end(), Components::RGBA) != components.end();
	FrameImage image;
	ImageDesc& desc = image.view.desc;
	desc.bounds = tile.bounds;
	desc.regionOfDefinition = tile.extent;
	desc.depth = BitDepth::Float;
	desc.components = color ? Components::RGBA : components.front();
	desc.premultiplication = Premultiplication::Premultiplied;
	desc.pixelAspect = geometry.pixelAspect;
	desc.renderScale = geometry.renderScale;

	id<MTLBuffer> buffer = tile.pixels.buffer;
	std::size_t rowBytes = tile.pixels.rowBytes;
	if (!color) {
		const std::size_t count = componentCount(desc.components);
		rowBytes = desc.minimumRowBytes();
		const auto width = static_cast<std::size_t>(tile.bounds.width());
		const auto height = static_cast<std::size_t>(tile.bounds.height());
		buffer = [buffer.device newBufferWithLength:std::max<std::size_t>(rowBytes * height, 16) options:MTLResourceStorageModeShared];
		for (std::size_t y = 0; y < height; ++y) {
			const auto* from = reinterpret_cast<const simd_float4*>(reinterpret_cast<const std::uint8_t*>(tile.pixels.pixels) + y * tile.pixels.rowBytes);
			auto* to = reinterpret_cast<float*>(static_cast<std::uint8_t*>(buffer.contents) + y * rowBytes);
			for (std::size_t x = 0; x < width; ++x) {
				if (desc.components == Components::Alpha) {
					to[x] = from[x].w;
				} else {
					for (std::size_t c = 0; c < count; ++c) {
						to[x * count + c] = from[x][static_cast<int>(c)];
					}
				}
			}
		}
		if (desc.components == Components::RGB) {
			desc.premultiplication = Premultiplication::Opaque;
		}
	}
	image.owner = color ? held(tile.pixels) : held(buffer);
	image.view.rowBytes = static_cast<std::ptrdiff_t>(rowBytes);
	if (queue == nil) {
		image.view.data = static_cast<std::uint8_t*>(buffer.contents);
		return image;
	}
	image.gpu.api = GpuApi::Metal;
	image.gpu.device = (__bridge void*)buffer.device;
	image.gpu.queue = (__bridge void*)queue;
	image.gpu.handle = (__bridge void*)buffer;
	image.gpu.desc = desc;
	image.gpu.rowBytes = image.view.rowBytes;
	return image;
}

FrameImage fullSizeImage(const TileImage& tile, const FrameGeometry& geometry)
{
	FrameImage image = frameImage(tile, {}, geometry, nil);
	const Point2D scale = geometry.renderScale;
	if (std::abs(scale.x - 1.0) < 1e-6 && std::abs(scale.y - 1.0) < 1e-6) {
		return image;
	}
	const auto enlarged = [&](const RectI& r) {
		return RectI{static_cast<int>(std::lround(r.x1 / scale.x)), static_cast<int>(std::lround(r.y1 / scale.y)), static_cast<int>(std::lround(r.x2 / scale.x)), static_cast<int>(std::lround(r.y2 / scale.y))};
	};
	const ImageView from = image.view;
	FrameImage out = image;
	ImageDesc& desc = out.view.desc;
	desc.bounds = enlarged(from.desc.bounds);
	desc.regionOfDefinition = enlarged(from.desc.regionOfDefinition);
	desc.renderScale = {1, 1};
	const auto width = static_cast<std::size_t>(desc.bounds.width());
	const auto height = static_cast<std::size_t>(desc.bounds.height());
	const auto pixels = std::make_shared<std::vector<simd_float4>>(width * height);
	const int columns = from.desc.bounds.width();
	const int rows = from.desc.bounds.height();
	for (std::size_t y = 0; y < height; ++y) {
		const int row = std::clamp(static_cast<int>((static_cast<double>(y) + 0.5) * scale.y), 0, rows - 1);
		const auto* line = reinterpret_cast<const simd_float4*>(static_cast<const std::uint8_t*>(from.data) + row * from.rowBytes);
		for (std::size_t x = 0; x < width; ++x) {
			(*pixels)[y * width + x] = line[std::clamp(static_cast<int>((static_cast<double>(x) + 0.5) * scale.x), 0, columns - 1)];
		}
	}
	out.view.data = reinterpret_cast<std::uint8_t*>(pixels->data());
	out.view.rowBytes = static_cast<std::ptrdiff_t>(width * sizeof(simd_float4));
	out.owner = pixels;
	return out;
}

void copyPixels(const TileImage& from, const TileImage& to)
{
	const RectI both = from.bounds.intersect(to.bounds);
	if (both.empty()) {
		return;
	}
	for (int y = both.y1; y < both.y2; ++y) {
		const auto* source = reinterpret_cast<const std::uint8_t*>(from.pixels.pixels) + static_cast<std::size_t>(y - from.bounds.y1) * from.pixels.rowBytes + static_cast<std::size_t>(both.x1 - from.bounds.x1) * sizeof(simd_float4);
		auto* target = reinterpret_cast<std::uint8_t*>(to.pixels.pixels) + static_cast<std::size_t>(y - to.bounds.y1) * to.pixels.rowBytes + static_cast<std::size_t>(both.x1 - to.bounds.x1) * sizeof(simd_float4);
		std::memcpy(target, source, static_cast<std::size_t>(both.width()) * sizeof(simd_float4));
	}
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
