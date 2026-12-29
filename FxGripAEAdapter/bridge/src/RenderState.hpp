// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  RenderState.hpp
	@brief What a render needs, read while the host still answers questions.

	An After Effects host answers an effect's questions during its pre-render, and a render works on what the
	pre-render found. FxPlug hands a render only the bytes the plug-in made of its state. So the adapter runs
	the pre-render twice. The first run, for the state, asks the host and writes each answer down, and also
	which frames the effect wants. The second run, on the render's side, gets the same answers from the bytes
	and the size of the images from the tiles.

	A pre-render that asks for different times or frames in the second run gets an error. The first run knows
	no tile. It tells the effect the last size the host rendered, or 1920 x 1080 before that, and it runs for connected and for empty image
	wells.
*/
#pragma once

#include "HostValue.hpp"
#include "Tiles.hpp"

#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/effect/PreRender.hpp>

#include <map>
#include <memory>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! A frame the render reads. The identifier 0 is the layer the effect is on. */
struct FrameRequest {
	std::uint32_t layer{0};
	HostTime time;
	bool operator==(const FrameRequest&) const = default;
};

struct RenderState {
	template <typename T>
	using ByTime = std::map<std::pair<std::uint32_t, HostTime>, T>;

	HostTime time;
	/*! The time of the render as the host states it. */
	CMTime hostTime{kCMTimeInvalid};
	/*! The host's time at which the layer starts. */
	CMTime origin{kCMTimeInvalid};
	Rational frameRate{24, 1};
	HostTime duration;
	bool draft{false};
	bool hasScene{false};
	Bytes instance;
	/*! What the frame depends on besides its parameters. FxPlug renders again when the state changes. */
	Bytes dependencies;
	ByTime<HostValue> values;
	/*! In pixels of the full-size image, y up. */
	ByTime<PathData> paths;
	/*! As `readCamera` and `readLights` give them. */
	std::map<HostTime, std::optional<CompositionCamera>> cameras;
	std::map<HostTime, std::vector<CompositionLight>> lights;
	/*! The order of the source images. The first is always the layer at the time of the render. */
	std::vector<FrameRequest> frames;

	/*! The host's time for a time of the layer. */
	CMTime toHost(HostTime layerTime) const noexcept;

	Bytes encode() const;
	static Result<RenderState> decode(NSData* _Nullable bytes);
};

/*! Reads the state of a render from the host. `state` holds the times, the quality and the instance. */
Error captureState(const EffectDeclaration& declaration, const Instance& instance, id<FxGripAPIAccessing> _Nonnull apis, Point2D fullSize, double pixelAspect, RenderState& state);

/*! The images of a render with the layers AEGrip sees in them. */
class RenderImages {
public:
	struct Source {
		FxImageTile* _Nullable tile{nil};
		Placement place;
		LayerGrid grid;
		/*! The layer's pixels. Empty where the host has no image. */
		PixelRect rect;
	};

	static Result<RenderImages> make(const RenderState& state, const ParamTable& params, NSArray<FxImageTile*>* _Nullable sources, FxImageTile* _Nonnull destination);

	const LayerGrid& grid() const noexcept { return grid_; }
	const Placement& destination() const noexcept { return destination_; }
	/*! The image behind a request. The effect's own layer stands in for an empty image well that has it as its
	    default. Null where the state holds no such request. */
	const Source* _Nullable source(std::uint32_t layer, HostTime time) const;
	const std::vector<Source>& sources() const noexcept { return sources_; }

	RenderInfo info(const RenderState& state, const PixelRect& requested) const;

private:
	std::vector<FrameRequest> frames_;
	std::vector<Source> sources_;
	std::map<std::uint32_t, LayerDefault> defaults_;
	LayerGrid grid_;
	Placement destination_;
	Field field_{Field::None};
};

/*! Runs the pre-render from the state. */
Result<std::shared_ptr<const RenderSnapshot>> replay(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, const RenderInfo& info);

}  // namespace fxplug

AEGRIP_NAMESPACE_END
