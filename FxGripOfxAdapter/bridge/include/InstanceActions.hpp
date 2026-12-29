// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InstanceActions.hpp
	@brief The calls of FxPlug on an effect object, run through its effect and its components.
	@discussion The FxPlug form of OfxGrip's header. The order in which an effect and its components
	answer is OfxGrip's.
*/
#pragma once

#include "../../src/ofx/effect/ParamAccess.hpp"

#include <ofxgrip/core/Services.hpp>
#include <ofxgrip/ofx/api/Actions.hpp>
#include <ofxgrip/ofx/effect/FrameImages.hpp>
#include <ofxgrip/ofx/effect/ImageEffect.hpp>

#include <optional>

OFXGRIP_NAMESPACE_BEGIN

class InstanceActions {
public:
	/*! The parameters of a live instance, as its features reach them. */
	static ParamAccess& paramAccess(ImageEffect& effect);
	/*! Has the components add to a snapshot. */
	static void addToSnapshot(ImageEffect& effect, RenderSnapshotBuilder& builder);

	/*! Runs the components and then the effect, and saves the state. The components that were created
	    are destroyed when a later step fails. */
	static Error create(ImageEffect& effect);
	static void destroy(ImageEffect& effect) noexcept;
	/*! A change with its begin and end hooks. */
	static Error changed(ImageEffect& effect, const InstanceChangedArgs& change);
	static Error sync(ImageEffect& effect);
	/*! Has the components write what they keep, and saves the state. */
	static Error flush(ImageEffect& effect);
	/*! The instance state with what the components keep now. The parameter gets it at the next sync. */
	static std::string stateText(ImageEffect& effect);

	/*! The answers of the effect, then of its components. */
	static std::optional<RectD> regionOfDefinition(ImageEffect& effect, const RegionArgs& args, const RenderSnapshot& snapshot);
	static std::optional<ClipRegions> regionsOfInterest(ImageEffect& effect, const RegionArgs& args, const RenderSnapshot& snapshot);
	static std::optional<ClipFrames> framesNeeded(ImageEffect& effect, Time time, const RenderSnapshot& snapshot);
	static std::optional<Identical> identity(ImageEffect& effect, const IsIdentityArgs& args, const RenderSnapshot& snapshot);
	static std::optional<ClipPreferences> clipPreferences(ImageEffect& effect);

	/*! The frames a render reads without having named them. FxPlug delivers no frame during a render, so
	    this renders one blank pixel on the CPU and keeps what the effect asks for. An effect whose choice of
	    frames follows from the pictures gets the frames it picks for a blank one. */
	static ClipFrames framesRead(ImageEffect& effect, const RenderSnapshot& snapshot);

	/*! Renders into the images, and draws a watermark a component asks for. */
	static Error render(ImageEffect& effect, const RenderSnapshot& snapshot, const RenderArgs& args, FrameImages& images);

	/*! The overlay of the effect, or of the first component that has one. */
	static std::unique_ptr<OverlayControl> createOverlay(ImageEffect& effect, OverlayParameters& parameters);
};

OFXGRIP_NAMESPACE_END
