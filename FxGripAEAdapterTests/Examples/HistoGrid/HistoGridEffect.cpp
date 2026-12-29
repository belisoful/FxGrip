// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// HistoGrid: what the After Effects SDK's HistoGrid sample does. The frame becomes ten by ten cells, each in the
// average color of its part.
//
// Shows a render that needs all of the layer for each pixel, a frame that is read at a click, and a control that
// draws a value. The sample's panel asks After Effects for the frame while it draws, so it follows the time
// marker. AEGrip offers no such request. Here a click on the button measures the frame at the time marker.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/ui/ContentControl.hpp>
#include <aegrip/core/Codec.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <locale>
#include <memory>
#include <sstream>
#include <string>
#include <string_view>

using namespace aegrip;

namespace {

constexpr int kAcross = 10;
constexpr int kDown = 10;

/*! The colors of the cells, row by row from the top left. */
struct Grid {
	static constexpr std::uint16_t kVersion = 1;
	std::array<RGB, kAcross * kDown> cells{};

	bool operator==(const Grid&) const = default;
	void encode(ByteWriter& writer) const
	{
		for (const RGB& cell : cells) {
			writer.f64(cell.r);
			writer.f64(cell.g);
			writer.f64(cell.b);
		}
	}
	static bool decode(ByteReader& reader, std::uint16_t, Grid& out)
	{
		return std::all_of(out.cells.begin(), out.cells.end(), [&](RGB& cell) { return reader.f64(cell.r) && reader.f64(cell.g) && reader.f64(cell.b); });
	}
	static Grid interpolate(const Grid& a, const Grid& b, double t)
	{
		Grid out;
		for (std::size_t i = 0; i < out.cells.size(); ++i) {
			out.cells[i] = {std::lerp(a.cells[i].r, b.cells[i].r, t), std::lerp(a.cells[i].g, b.cells[i].g, t), std::lerp(a.cells[i].b, b.cells[i].b, t)};
		}
		return out;
	}
	std::string toText() const
	{
		std::ostringstream text;
		text.imbue(std::locale::classic());
		for (const RGB& cell : cells) {
			text << cell.r << ' ' << cell.g << ' ' << cell.b << ' ';
		}
		return text.str();
	}
	static bool fromText(std::string_view text, Grid& out)
	{
		std::istringstream stream{std::string(text)};
		stream.imbue(std::locale::classic());
		return std::all_of(out.cells.begin(), out.cells.end(), [&](RGB& cell) { return static_cast<bool>(stream >> cell.r >> cell.g >> cell.b); });
	}
};

/*! Shows the cells in a square. */
class GridView : public ViewContent {
public:
	Grid grid;
	void draw(DrawKit& kit) override
	{
		const Point2D cell{size().width / kAcross, size().height / kDown};
		for (int row = 0; row < kDown; ++row) {
			for (int column = 0; column < kAcross; ++column) {
				const RGB& color = grid.cells[static_cast<std::size_t>(row * kAcross + column)];
				const Point2D low{column * cell.x, size().height - (row + 1) * cell.y};
				kit.setColor({static_cast<float>(color.r), static_cast<float>(color.g), static_cast<float>(color.b), 1});
				kit.rectangle(low, {low.x + cell.x, low.y + cell.y});
			}
		}
	}
};

/*! The average color of each cell. `pixel(x, y)` counts from the top left. */
template <typename Pixel>
Grid measure(int width, int height, const Pixel& pixel)
{
	Grid grid;
	for (int row = 0; row < kDown; ++row) {
		for (int column = 0; column < kAcross; ++column) {
			RGB sum{0, 0, 0};
			int count = 0;
			for (int y = row * height / kDown; y < (row + 1) * height / kDown; ++y) {
				for (int x = column * width / kAcross; x < (column + 1) * width / kAcross; ++x, ++count) {
					const PixelF color = pixel(x, y);
					sum = {sum.r + color.r, sum.g + color.g, sum.b + color.b};
				}
			}
			const double n = std::max(count, 1);
			grid.cells[static_cast<std::size_t>(row * kAcross + column)] = {sum.r / n, sum.g / n, sum.b / n};
		}
	}
	return grid;
}

class HistoGrid final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "HistoGrid (AEGrip)";
		descriptor.matchName = "BELI HistoGrid";
		descriptor.category = "AEGrip Examples/Adobe";
	}
	void declareParams(ParamDeclarations& params) override
	{
		grid_ = params.arbitrary<Grid>(1, "Preview").notAnimated().control(203, 203);
		measure_ = params.button(2, "").label("Measure This Frame");
	}
	Error paramChanged(ParamChange& change) const override
	{
		if (!change.is(measure_)) {
			return Error::none();
		}
		Grid grid;
		if (Error error = change.readInput(change.currentTime(), [&](const ImageView& image) {
				const RectI& bounds = image.desc.bounds;
				grid = measure(bounds.width(), bounds.height(), [&](int x, int y) {
					const auto component = [&](std::size_t c) { return readComponent(image.pixel(bounds.x1 + x, bounds.y2 - 1 - y), image.desc.depth, channelIndex(image.desc.channelOrder, c)); };
					return PixelF{component(0), component(1), component(2), component(3)};
				});
				return Error::none();
			})) {
			return error;
		}
		return change.set(grid_, grid);
	}
	Error preRender(PreRender& pre) const override
	{
		pre.request(kInput, pre.info().layerRect());
		pre.setResult(pre.info().layerRect(), pre.info().layerRect());
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const RenderInfo& info = frame.info();
		const FrameImage& input = frame.layer(kInput);
		const Grid grid = measure(info.layerWidth, info.layerHeight, [&input](int x, int y) { return input.at(x, y); });
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const int column = std::clamp(((x + 1) * kAcross - 1) / std::max(info.layerWidth, 1), 0, kAcross - 1);
			const int row = std::clamp(((y + 1) * kDown - 1) / std::max(info.layerHeight, 1), 0, kDown - 1);
			const RGB& cell = grid.cells[static_cast<std::size_t>(row * kAcross + column)];
			return PixelF{static_cast<float>(cell.r), static_cast<float>(cell.g), static_cast<float>(cell.b), in.a};
		});
	}
	std::unique_ptr<EffectControl> createControl(ParameterId id, UiParameters& params) const override
	{
		if (id != grid_.id) {
			return nullptr;
		}
		auto view = std::make_shared<GridView>();
		GridView* shown = view.get();
		return std::make_unique<ContentControl>(params, view, [this, shown, &params] { shown->grid = params.value(grid_); });
	}

private:
	ArbitraryParam<Grid> grid_;
	ButtonParam measure_;
};

}  // namespace

AEGRIP_EFFECT(HistoGrid)
