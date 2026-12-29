// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/FrameStage.hpp>

#include <aegrip/gpu/AlphaConversion.hpp>
#include <aegrip/gpu/PixelStage.hpp>

#include <algorithm>
#include <cmath>
#include <optional>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr PixelRect kEverything{-PixelRect::kFar, -PixelRect::kFar, PixelRect::kFar, PixelRect::kFar};

int whole(double side) noexcept
{
	return static_cast<int>(std::clamp<double>(side, -PixelRect::kFar, PixelRect::kFar));
}

/*! How far the filter shows a layer past its edge, in the layer's pixels. A move by whole pixels keeps every
    pixel as it is. */
int spreadOf(ResampleFilter filter, const Transform2D& matrix) noexcept
{
	const Point2D moved = matrix.apply({0, 0}).value_or(Point2D{});
	const bool keepsPixels = (Transform2D::translation({-std::rint(moved.x), -std::rint(moved.y)}) * matrix).isIdentity();
	return filter == ResampleFilter::Nearest || keepsPixels ? 0 : resampleReach(filter);
}

/*! A stage between premultiplied copies of a frame's images. */
class Pass {
public:
	explicit Pass(const RenderFrame& frame)
	{
		frame.bind(bound_, {});
		alpha_ = {.rowsAscend = bound_.rowsAscend, .threading = bound_.threading, .abort = bound_.abort};
	}
	Error read(const RenderFrame& frame, LayerRequest layer, KernelImage& out) const { return premultipliedImage(frame.kernelImage(layer), alpha_, out); }
	/*! Fills in what every stage has, runs it, and writes its result to the frame. */
	template <typename Stage, typename Run>
	Error run(Stage& stage, const Run& work) const
	{
		if (Error error = makePremultipliedImage(bound_.destination, bound_.window, stage.destination)) {
			return error;
		}
		stage.window = bound_.window;
		stage.rowsAscend = bound_.rowsAscend;
		stage.threading = bound_.threading;
		stage.abort = bound_.abort;
		if (Error error = work(stage)) {
			return error;
		}
		return writePremultiplied(stage.destination, bound_.destination, bound_.window, alpha_);
	}

private:
	KernelDispatch bound_;
	AlphaPass alpha_;
};

}  // namespace

PixelRect transformedRect(const PixelRect& rect, const Transform2D& matrix)
{
	if (rect.empty()) {
		return {};
	}
	const std::optional<RectD> bounds = matrix.bounds({static_cast<double>(rect.left), static_cast<double>(rect.top), static_cast<double>(rect.right), static_cast<double>(rect.bottom)});
	if (!bounds) {
		return kEverything;
	}
	// The slack keeps a rounding error from adding a row that shows nothing.
	constexpr double kSlack = 1e-6;
	const PixelRect out{whole(std::floor(bounds->x1 + kSlack)), whole(std::floor(bounds->y1 + kSlack)), whole(std::ceil(bounds->x2 - kSlack)), whole(std::ceil(bounds->y2 - kSlack))};
	return out.empty() ? PixelRect{} : out;
}

Error requestTransformed(PreRender& pre, LayerRequest name, const Transform2D& matrix, ResampleFilter filter)
{
	const std::optional<Transform2D> back = matrix.inverse();
	const PixelRect area = back ? transformedRect(pre.requested(), *back).grownBy(resampleReach(filter)) : PixelRect{};
	const LayerExtent layer = pre.request(name, area);
	// The filter spreads the layer's edge. A matrix without an inverse shows nothing.
	const PixelRect largest = back ? transformedRect(layer.largest.grownBy(spreadOf(filter, matrix)), matrix) : PixelRect{};
	pre.setResult(largest.intersect(pre.requested()), largest);
	return Error::none();
}

Error drawTransformed(const RenderFrame& frame, LayerRequest source, const Transform2D& matrix, ResampleFilter filter)
{
	const Pass pass(frame);
	ResampleStage stage;
	if (Error error = pass.read(frame, source, stage.image)) {
		return error;
	}
	// The stage counts y up from the bottom of the layer.
	const Transform2D flip = Transform2D::translation({0, static_cast<double>(frame.info().layerHeight)}) * Transform2D::scaling({1, -1});
	const std::optional<Transform2D> back = matrix.inverse();
	if (!back) {
		stage.image = {};
	}
	stage.sourceFromDestination = back ? flip * *back * flip : Transform2D{};
	stage.filter = filter;
	return pass.run(stage, runResampleStage);
}

Error drawDissolve(const RenderFrame& frame, LayerRequest from, LayerRequest to, double amount)
{
	const Pass pass(frame);
	PixelStage stage;
	stage.operation = PixelOperation::Blend;
	stage.mix = static_cast<float>(amount);
	stage.pixelScale = frame.info().downsample;
	if (Error error = pass.read(frame, from, stage.original)) {
		return error;
	}
	if (Error error = pass.read(frame, to, stage.image)) {
		return error;
	}
	return pass.run(stage, runPixelStage);
}

AEGRIP_NAMESPACE_END
