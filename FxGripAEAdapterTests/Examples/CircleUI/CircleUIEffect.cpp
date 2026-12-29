// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// Circle UI: what the After Effects SDK's CCU sample does. It fills an ellipse with green, and the user drags the
// ellipse in the Composition panel.
//
// Shows handles over the layer. A part of the overlay says what the pointer hits, follows the drag, and draws the
// outline. The framework turns the panel's coordinates into the layer's, at every zoom.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/ui/EffectControl.hpp>
#include <aegrip/core/Overlay.hpp>

#include <algorithm>
#include <cmath>
#include <memory>

using namespace aegrip;

namespace {

class CircleUI final : public Effect {
	static constexpr ParameterId kRadiusX = 1;
	static constexpr ParameterId kRadiusY = 2;
	static constexpr ParameterId kCenter = 3;

	/*! The outline with a handle at its right end and one at its top. */
	class Outline final : public OverlayPart {
	public:
		Outline(int partId, UiParameters& params, const CircleUI& owner) : OverlayPart(partId), params_(params), owner_(owner) {}
		bool hitTest(const Point2D& canvasPoint, const OverlayGeometry& geometry) override
		{
			const Point2D center = place();
			const double reach = 8 * geometry.unitsPerPixel();
			sideways_ = std::hypot(canvasPoint.x - center.x - params_.value(owner_.radiusX_), canvasPoint.y - center.y) <= reach;
			return sideways_ || std::hypot(canvasPoint.x - center.x, canvasPoint.y - center.y - params_.value(owner_.radiusY_)) <= reach;
		}
		bool drag(const Point2D& canvasPoint, const Point2D&, OverlayModifiers, const OverlayGeometry&) override
		{
			const Point2D center = place();
			return sideways_ ? params_.set(owner_.radiusX_, std::abs(canvasPoint.x - center.x)).ok() : params_.set(owner_.radiusY_, std::abs(canvasPoint.y - center.y)).ok();
		}
		void draw(DrawKit& kit, bool selected, const OverlayGeometry& geometry) override
		{
			const Point2D center = place();
			const double x = params_.value(owner_.radiusX_);
			const double y = params_.value(owner_.radiusY_);
			kit.setColor(kit.standardColor(OverlayColorRole::Deselected));
			kit.setLineWidth(1);
			kit.ellipse({center.x - x, center.y - y}, {center.x + x, center.y + y});
			drawHandle(kit, {center.x + x, center.y}, 4, selected && sideways_, geometry);
			drawHandle(kit, {center.x, center.y + y}, 4, selected && !sideways_, geometry);
		}

	private:
		/*! The center on the canvas, which counts up. */
		Point2D place()
		{
			Point2D at;
			static_cast<void>(params_.getPoint(kCenter, {}, at));
			return at;
		}
		UiParameters& params_;
		const CircleUI& owner_;
		bool sideways_{true};
	};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Circle UI (AEGrip)";
		descriptor.matchName = "BELI CircleUI";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.everyPixelIndependent = true;
		descriptor.drawsOverlay = true;
	}
	void declareParams(ParamDeclarations& params) override
	{
		radiusX_ = params.floatSlider(kRadiusX, "X Radius").range(0, 4000).slider(0, 250).defaultValue(50);
		radiusY_ = params.floatSlider(kRadiusY, "Y Radius").range(0, 4000).slider(0, 250).defaultValue(50);
		center_ = params.point(kCenter, "Center").defaultValue(Point2D{50, 50});
	}
	std::unique_ptr<EffectControl> createOverlay(UiParameters& params) const override
	{
		auto control = std::make_unique<EffectControl>(params);
		control->addPart(std::make_unique<Outline>(1, params, *this));
		return control;
	}
	Error render(const RenderFrame& frame) const override
	{
		const RenderInfo& info = frame.info();
		const Point2D center = frame.value(center_);
		// The radii count full-size pixels, and a circle looks round also where the pixels are not square.
		const Point2D radius{frame.value(radiusX_) * info.downsample.x / info.pixelAspect, frame.value(radiusY_) * info.downsample.y};
		if (radius.x == 0 || radius.y == 0) {
			return frame.copy(kInput);
		}
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const double dx = (x + 0.5 - center.x) / radius.x;
			const double dy = (y + 0.5 - center.y) / radius.y;
			return dx * dx + dy * dy < 1 ? PixelF{0, 1, 0, in.a} : in;
		});
	}

private:
	FloatSliderParam radiusX_;
	FloatSliderParam radiusY_;
	PointParam center_;
};

}  // namespace

AEGRIP_EFFECT(CircleUI)
