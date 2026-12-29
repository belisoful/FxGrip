// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// PathMaster: what the After Effects SDK's PathMaster sample does. It fills a mask with a color and lays the
// layer over it.
//
// Shows a path parameter and data that each applied effect keeps in the project. The host draws no mask for
// AEGrip, so the effect works out the soft edge itself. The sample also changes the colors of the layer's
// masks as soon as it is applied. AEGrip offers no change of a mask.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/core/Codec.hpp>
#include <aegrip/core/Path.hpp>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

using namespace aegrip;

namespace {

class PathMaster final : public Effect {
	/*! What each applied effect keeps: how often the user changed it. */
	struct Changes {
		static constexpr std::uint16_t kVersion = 1;
		std::uint32_t count{0};
		bool operator==(const Changes&) const = default;
		void encode(ByteWriter& writer) const { writer.u32(count); }
		static bool decode(ByteReader& reader, std::uint16_t, Changes& out) { return reader.u32(out.count); }
	};

public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "PathMaster (AEGrip)";
		descriptor.matchName = "BELI PathMaster";
		descriptor.category = "AEGrip Examples/Adobe";
		descriptor.sequenceData<Changes>();
	}
	void declareParams(ParamDeclarations& params) override
	{
		path_ = params.path(1, "Path");
		color_ = params.color(2, "Color").defaultValue(RGB{1, 0, 0}).notifies();
		featherX_ = params.floatSlider(3, "X Feather").range(0, 100).defaultValue(100);
		featherY_ = params.floatSlider(4, "Y Feather").range(0, 100).defaultValue(100);
		inverts_ = params.checkbox(5, "Invert");
		opacity_ = params.floatSlider(6, "Opacity").range(0, 100).defaultValue(100).display(SliderDisplay::Percent);
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (change.is(color_)) {
			++change.instance().edit<Changes>().count;
		}
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const RGB color = frame.value(color_);
		const auto fill = [&](const PixelF& under, float cover) {
			// Half the color over the picture, and the color alone where the layer is transparent.
			const PixelF matte{static_cast<float>(color.r), static_cast<float>(color.g), static_cast<float>(color.b), cover};
			const float a = under.a + matte.a * (1 - under.a);
			const auto over = [&](float top, float bottom) { return a > 0 ? (top * under.a + bottom * matte.a * (1 - under.a)) / a : 0; };
			return PixelF{(over(under.r, matte.r) + matte.r) / 2, (over(under.g, matte.g) + matte.g) / 2, (over(under.b, matte.b) + matte.b) / 2, a};
		};
		const PathData& path = frame.path(path_);
		if (path.empty() || !path.closed()) {
			return frame.forEachPixel(kInput, [&](const PixelF& in, int, int) { return fill(in, 0); });
		}
		const std::vector<Point2D> outline = path.flattened();
		const Point2D feather{frame.value(featherX_) * frame.info().downsample.x, frame.value(featherY_) * frame.info().downsample.y};
		const bool inverts = frame.value(inverts_);
		const auto opacity = static_cast<float>(frame.value(opacity_) / 100);
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const float inside = cover(outline, {x + 0.5, y + 0.5}, feather);
			return fill(in, (inverts ? 1 - inside : inside) * opacity);
		});
	}

private:
	/*! How much the outline covers a point: half on the outline, and more or less over the feather. */
	static float cover(const std::vector<Point2D>& outline, Point2D at, Point2D feather)
	{
		const Point2D reach{std::max(feather.x, 1.0) / 2, std::max(feather.y, 1.0) / 2};
		bool inside = false;
		double nearest = 1;
		for (std::size_t i = 1; i < outline.size(); ++i) {
			const Point2D a{(outline[i - 1].x - at.x) / reach.x, (outline[i - 1].y - at.y) / reach.y};
			const Point2D b{(outline[i].x - at.x) / reach.x, (outline[i].y - at.y) / reach.y};
			if ((a.y > 0) != (b.y > 0) && a.x - a.y / (b.y - a.y) * (b.x - a.x) > 0) {
				inside = !inside;
			}
			const Point2D along{b.x - a.x, b.y - a.y};
			const double length = along.x * along.x + along.y * along.y;
			const double t = length > 0 ? std::clamp(-(a.x * along.x + a.y * along.y) / length, 0.0, 1.0) : 0;
			nearest = std::min(nearest, std::hypot(a.x + t * along.x, a.y + t * along.y));
		}
		return static_cast<float>((1 + (inside ? nearest : -nearest)) / 2);
	}

	PathParam path_;
	ColorParam color_;
	FloatSliderParam featherX_;
	FloatSliderParam featherY_;
	CheckboxParam inverts_;
	FloatSliderParam opacity_;
};

}  // namespace

AEGRIP_EFFECT(PathMaster)
