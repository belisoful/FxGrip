// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "Tiles.hpp"

#include "Module.hpp"

#include <algorithm>
#include <cmath>
#include <exception>
#include <mutex>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

/*! A thousandth of a pixel is what a transform loses to rounding. */
constexpr double kNear = 1e-3;

int down(double value) noexcept
{
	return static_cast<int>(std::floor(value + kNear));
}

int up(double value) noexcept
{
	return static_cast<int>(std::ceil(value - kNear));
}

struct ImageRect {
	double left;
	double bottom;
	double right;
	double top;
};

ImageRect imageRectOf(FxImageTile* tile, const Placement& place) noexcept
{
	const FxRect b = tile.imagePixelBounds;
	const double low = (b.bottom - place.moveY) / place.scaleY;
	const double high = (b.top - place.moveY) / place.scaleY;
	return {(b.left - place.moveX) / place.scaleX, std::min(low, high), (b.right - place.moveX) / place.scaleX, std::max(low, high)};
}

/*! A pixel of the tile for a pixel of the layer: `tile = scale * layer + move`, for the edges of pixels. */
struct Steps {
	double scaleX;
	double moveX;
	double scaleY;
	double moveY;

	Steps(const LayerGrid& grid, const Placement& place) noexcept
	: scaleX(place.scaleX / grid.scaleX), moveX(grid.left * place.scaleX + place.moveX), scaleY(-place.scaleY / grid.scaleY), moveY(grid.top * place.scaleY + place.moveY)
	{
	}
	double x(double layer) const noexcept { return scaleX * layer + moveX; }
	double y(double layer) const noexcept { return scaleY * layer + moveY; }
	/*! Whether each pixel of the layer is a pixel of the tile. The error may not grow over the area. */
	bool isExact(const PixelRect& area) const noexcept
	{
		const auto whole = [](double value) { return std::abs(value - std::round(value)) <= kNear; };
		const auto same = [](double from, double to, int count) { return std::abs(std::abs(to - from) - count) <= kNear; };
		return whole(x(area.left)) && whole(y(area.top)) && same(x(area.left), x(area.right), area.width()) && same(y(area.top), y(area.bottom), area.height());
	}
};

/*! The premultiplied color between pixels. Outside the tile is transparent. */
simd_float4 between(FxGripTilePixels* pixels, double x, double y)
{
	const double left = std::floor(x - 0.5);
	const double bottom = std::floor(y - 0.5);
	const auto across = static_cast<float>(x - 0.5 - left);
	const auto along = static_cast<float>(y - 0.5 - bottom);
	const auto at = [&](int dx, int dy) { return [pixels pixelAtX:static_cast<NSInteger>(left) + dx y:static_cast<NSInteger>(bottom) + dy]; };
	return simd_mix(simd_mix(at(0, 0), at(1, 0), simd_make_float4(across)), simd_mix(at(0, 1), at(1, 1), simd_make_float4(across)), simd_make_float4(along));
}

simd_float4 toStraight(simd_float4 rgba) noexcept
{
	const float alpha = rgba.w;
	const simd_float3 color = alpha > 0 ? rgba.xyz / alpha : rgba.xyz;
	return simd_make_float4(color.z, color.y, color.x, alpha);
}

simd_float4 toPremultiplied(simd_float4 bgra) noexcept
{
	return simd_make_float4(bgra.zyx * bgra.w, bgra.w);
}

Error failure(const char* what, NSError* reason)
{
	return Error::make(ErrorCode::HostCall, "The application handed over a frame that cannot be used.", what).with("reason", fromNSString(reason.localizedDescription));
}

thread_local bool spawned = false;

}  // namespace

std::optional<Placement> Placement::of(FxImageTile* tile)
{
	FxMatrix44* transform = tile.pixelTransform;
	if (transform == nil) {
		return Placement{};
	}
	// A long arm shows a small turn.
	constexpr double kReach = 1000;
	const FxPoint2D origin = [transform transform2DPoint:FxPoint2D{0, 0}];
	const FxPoint2D right = [transform transform2DPoint:FxPoint2D{kReach, 0}];
	const FxPoint2D above = [transform transform2DPoint:FxPoint2D{0, kReach}];
	const FxPoint2D corner = [transform transform2DPoint:FxPoint2D{kReach, kReach}];
	const Placement out{(right.x - origin.x) / kReach, (above.y - origin.y) / kReach, origin.x, origin.y};
	const bool isUpright = std::abs(right.y - origin.y) <= kNear && std::abs(above.x - origin.x) <= kNear && std::abs(corner.x - right.x) <= kNear && std::abs(corner.y - above.y) <= kNear;
	const bool isKnown = out.scaleY > 0 || (out.scaleY < 0 && tile.imageOrigin == kFxImageOrigin_TOP_LEFT);
	return isUpright && isKnown && out.scaleX > 0 ? std::optional(out) : std::nullopt;
}

Placement Placement::ofRows(FxImageTile* tile) const noexcept
{
	const FxRect held = tile.tilePixelBounds;
	return scaleY > 0 ? *this : Placement{scaleX, -scaleY, moveX, held.bottom + held.top - moveY};
}

LayerGrid gridOfInput(FxImageTile* input, const Placement& inputPlace, const Placement& destination) noexcept
{
	const ImageRect image = imageRectOf(input, inputPlace);
	const int left = down(image.left * destination.scaleX + destination.moveX);
	const int right = up(image.right * destination.scaleX + destination.moveX);
	const double y1 = image.bottom * destination.scaleY + destination.moveY;
	const double y2 = image.top * destination.scaleY + destination.moveY;
	const int low = down(std::min(y1, y2));
	const int high = up(std::max(y1, y2));
	const int topRow = destination.scaleY > 0 ? high : low;
	return {(left - destination.moveX) / destination.scaleX, (topRow - destination.moveY) / destination.scaleY, destination.scaleX, std::abs(destination.scaleY), std::max(right - left, 0), std::max(high - low, 0)};
}

LayerGrid gridOfWell(FxImageTile* well, const Placement& wellPlace, const Placement& destination) noexcept
{
	const ImageRect image = imageRectOf(well, wellPlace);
	return {image.left, image.top, destination.scaleX, std::abs(destination.scaleY), std::max(up((image.right - image.left) * destination.scaleX), 0), std::max(up((image.top - image.bottom) * std::abs(destination.scaleY)), 0)};
}

FxRect toTileRect(const PixelRect& area, const LayerGrid& grid, const Placement& place) noexcept
{
	if (area.empty()) {
		return FxGripRectZero();
	}
	const Steps steps(grid, place);
	const FxRect rect = FxGripRectMake(down(steps.x(area.left)), down(std::min(steps.y(area.top), steps.y(area.bottom))), up(steps.x(area.right)), up(std::max(steps.y(area.top), steps.y(area.bottom))));
	// Resampling reads one pixel more on each side.
	return steps.isExact(area) ? rect : FxGripRectInset(rect, -1, -1);
}

PixelRect fromTileRect(FxRect rect, const LayerGrid& grid, const Placement& place) noexcept
{
	if (FxGripRectIsEmpty(rect)) {
		return {};
	}
	const auto x = [&](double pixel) { return ((pixel - place.moveX) / place.scaleX - grid.left) * grid.scaleX; };
	const auto y = [&](double pixel) { return (grid.top - (pixel - place.moveY) / place.scaleY) * grid.scaleY; };
	const double y1 = y(rect.top);
	const double y2 = y(rect.bottom);
	return {down(x(rect.left)), down(std::min(y1, y2)), up(x(rect.right)), up(std::max(y1, y2))};
}

Result<SharedFrame> SharedFrame::make(id<MTLDevice> device, const PixelRect& bounds)
{
	SharedFrame frame;
	frame.bounds = bounds;
	frame.rowBytes = static_cast<std::ptrdiff_t>(bounds.width()) * static_cast<std::ptrdiff_t>(sizeof(simd_float4));
	if (bounds.empty()) {
		return frame;
	}
	frame.buffer = [device newBufferWithLength:static_cast<NSUInteger>(frame.rowBytes) * static_cast<NSUInteger>(bounds.height()) options:MTLResourceStorageModeShared];
	if (frame.buffer == nil) {
		return Error::make(ErrorCode::Memory, "There is not enough memory for a frame.").with("width", std::to_string(bounds.width())).with("height", std::to_string(bounds.height()));
	}
	return frame;
}

HostPixels SharedFrame::pixels(id<MTLCommandQueue> queue) const noexcept
{
	HostPixels out;
	out.format = PixelFormat::Bgra32f;
	out.bounds = bounds;
	out.rowBytes = rowBytes;
	out.rows = RowOrder::TopFirst;
	if (queue == nil) {
		out.data = buffer.contents;
		return out;
	}
	out.data = (__bridge void*)buffer;
	out.api = GpuApi::Metal;
	out.device = (__bridge void*)buffer.device;
	out.queue = (__bridge void*)queue;
	return out;
}

Result<SharedFrame> readTile(FxImageTile* tile, const LayerGrid& grid, const Placement& place, const PixelRect& area, id<MTLDevice> device)
{
	Result<SharedFrame> made = SharedFrame::make(device, area);
	if (!made.ok() || area.empty()) {
		return made;
	}
	NSError* reason = nil;
	FxGripTilePixels* pixels = [FxGripTilePixels pixelsOfTile:tile error:&reason];
	if (pixels == nil) {
		return failure("the pixels of a source cannot be read", reason);
	}
	const Steps steps(grid, place.ofRows(tile));
	const bool isExact = steps.isExact(area);
	auto* first = static_cast<simd_float4*>(made.value().buffer.contents);
	const auto width = static_cast<std::size_t>(area.width());
	const FxRect held = pixels.bounds;
	dispatch_apply(static_cast<std::size_t>(area.height()), DISPATCH_APPLY_AUTO, ^(std::size_t row) {
		simd_float4* to = first + row * width;
		const int y = area.top + static_cast<int>(row);
		if (!isExact) {
			const double fromY = steps.y(y + 0.5);
			for (std::size_t i = 0; i < width; ++i) {
				to[i] = toStraight(between(pixels, steps.x(area.left + static_cast<int>(i) + 0.5), fromY));
			}
			return;
		}
		const auto fromY = static_cast<int>(std::lround(steps.y(y))) - 1;
		const auto fromX = static_cast<int>(std::lround(steps.x(area.left)));
		const int begin = std::clamp(held.left - fromX, 0, area.width());
		const int end = std::clamp(held.right - fromX, begin, area.width());
		std::fill(to, to + width, simd_make_float4(0));
		if (fromY < held.bottom || fromY >= held.top) {
			return;
		}
		const simd_float4* from = pixels.pixels + static_cast<std::ptrdiff_t>(fromY - held.bottom) * static_cast<std::ptrdiff_t>(pixels.width) + (fromX - held.left);
		for (int i = begin; i < end; ++i) {
			to[i] = toStraight(from[i]);
		}
	});
	return made;
}

Error writeTile(FxImageTile* tile, const LayerGrid& grid, const Placement& place, const SharedFrame* frame)
{
	NSError* reason = nil;
	FxGripTilePixels* pixels = [FxGripTilePixels pixelsForTile:tile error:&reason];
	if (pixels == nil) {
		return failure("the destination cannot be written", reason);
	}
	if (frame != nullptr && !frame->bounds.empty()) {
		const PixelRect bounds = frame->bounds;
		const FxRect covered = toTileRect(bounds, grid, place.ofRows(tile));
		const FxRect held = pixels.bounds;
		const auto* first = static_cast<const simd_float4*>(frame->buffer.contents);
		const auto width = static_cast<std::ptrdiff_t>(bounds.width());
		simd_float4* to = pixels.pixels;
		const auto toWidth = static_cast<std::ptrdiff_t>(pixels.width);
		const int left = std::max(covered.left, held.left);
		const int right = std::min(covered.right, held.right);
		dispatch_apply(static_cast<std::size_t>(bounds.height()), DISPATCH_APPLY_AUTO, ^(std::size_t row) {
			const int y = covered.top - 1 - static_cast<int>(row);
			if (y < held.bottom || y >= held.top) {
				return;
			}
			const simd_float4* from = first + static_cast<std::ptrdiff_t>(row) * width;
			simd_float4* line = to + static_cast<std::ptrdiff_t>(y - held.bottom) * toWidth;
			for (int x = left; x < right; ++x) {
				line[x - held.left] = toPremultiplied(from[x - covered.left]);
			}
		});
	}
	return [pixels writeToTile:tile error:&reason] ? Error::none() : failure("the destination cannot be written", reason);
}

unsigned SystemThreads::cpuCount()
{
	return static_cast<unsigned>(std::max<NSUInteger>(NSProcessInfo.processInfo.activeProcessorCount, 1));
}

Error SystemThreads::parallelFor(unsigned count, const std::function<void(unsigned index, unsigned count)>& work)
{
	__block std::exception_ptr failed;
	std::mutex mutex;
	std::mutex* lock = &mutex;
	const auto* job = &work;
	dispatch_apply(count, DISPATCH_APPLY_AUTO, ^(std::size_t index) {
		const bool former = spawned;
		spawned = true;
		// An exception cannot leave a block of the system's.
		try {
			(*job)(static_cast<unsigned>(index), count);
		} catch (...) {
			const std::lock_guard guard(*lock);
			failed = std::current_exception();
		}
		spawned = former;
	});
	if (failed) {
		std::rethrow_exception(failed);
	}
	return Error::none();
}

bool SystemThreads::isSpawnedThread()
{
	return spawned;
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
