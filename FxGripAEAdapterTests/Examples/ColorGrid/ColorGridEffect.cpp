// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
// ColorGrid: what the After Effects SDK's ColorGrid sample does. Nine colors tint nine parts of the frame.
//
// Shows a parameter of the effect's own type and a control that edits it: a click on a cell opens the host's
// color picker. The host saves, copies, and animates the value through the type's functions. Premiere Pro has no
// color picker for an effect, so a click changes nothing there.
#include <aegrip/ae/bridge/EntryPoint.hpp>
#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/ui/ContentControl.hpp>
#include <aegrip/core/Codec.hpp>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <functional>
#include <locale>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>

using namespace aegrip;

namespace {

constexpr int kAcross = 3;
constexpr int kDown = 3;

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

/*! The colors of a new effect. */
Grid startingGrid()
{
	Grid grid;
	for (std::size_t i = 0; i < grid.cells.size(); ++i) {
		const double part = static_cast<double>(i) / static_cast<double>(grid.cells.size() - 1);
		grid.cells[i] = {part, 1 - part, i % 2 == 0 ? 1.0 : 0.0};
	}
	return grid;
}

/*! The grid that reports a click on a cell. */
class GridEditor final : public GridView {
public:
	std::function<void(std::size_t cell)> onClick;
	void mouseDown(const ViewMouse& mouse) override
	{
		const int column = std::clamp(static_cast<int>(mouse.position.x / size().width * kAcross), 0, kAcross - 1);
		const int row = std::clamp(static_cast<int>((1 - mouse.position.y / size().height) * kDown), 0, kDown - 1);
		onClick(static_cast<std::size_t>(row * kAcross + column));
	}
};

class ColorGrid final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "ColorGrid (AEGrip)";
		descriptor.matchName = "BELI ColorGrid";
		descriptor.category = "AEGrip Examples/Adobe";
	}
	void declareParams(ParamDeclarations& params) override { grid_ = params.arbitrary<Grid>(1, "Color Grid").defaultValue(startingGrid()).control(203, 203); }
	Error render(const RenderFrame& frame) const override
	{
		const Grid& grid = frame.value(grid_);
		const RenderInfo& info = frame.info();
		return frame.forEachPixel(kInput, [&](const PixelF& in, int x, int y) {
			const int column = std::clamp(x * kAcross / std::max(info.layerWidth, 1), 0, kAcross - 1);
			const int row = std::clamp(y * kDown / std::max(info.layerHeight, 1), 0, kDown - 1);
			const RGB& cell = grid.cells[static_cast<std::size_t>(row * kAcross + column)];
			return PixelF{(in.r + static_cast<float>(cell.r)) / 2, (in.g + static_cast<float>(cell.g)) / 2, (in.b + static_cast<float>(cell.b)) / 2, in.a};
		});
	}
	std::unique_ptr<EffectControl> createControl(ParameterId id, UiParameters& params) const override
	{
		if (id != grid_.id) {
			return nullptr;
		}
		auto view = std::make_shared<GridEditor>();
		GridEditor* shown = view.get();
		view->onClick = [this, shown, &params](std::size_t cell) {
			const Result<std::optional<RGB>> picked = params.pickColor("Color Grid", shown->grid.cells[cell]);
			if (picked && picked.value()) {
				Grid grid = shown->grid;
				grid.cells[cell] = *picked.value();
				static_cast<void>(params.set(grid_, grid));
			}
		};
		return std::make_unique<ContentControl>(params, view, [this, shown, &params] { shown->grid = params.value(grid_); });
	}

private:
	ArbitraryParam<Grid> grid_;
};

}  // namespace

AEGRIP_EFFECT(ColorGrid)
