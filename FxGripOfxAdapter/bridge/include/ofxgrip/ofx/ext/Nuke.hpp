// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Nuke.hpp
	@brief What the archetypes declare for Nuke, on a host without planes and joined transforms.
	@discussion No FxPlug host joins the transforms of several effects, so nobody asks for a matrix. Each
	effect resamples the image itself, which it does on every host without the feature. A clip has its
	color and no other plane. The views, layouts and cameras of OfxGrip's header are absent.
*/
#pragma once

#include <ofxgrip/core/Transform2D.hpp>
#include <ofxgrip/ofx/api/NukeExtensions.hpp>
#include <ofxgrip/ofx/components/Component.hpp>
#include <ofxgrip/ofx/effect/EffectDescriptor.hpp>
#include <ofxgrip/ofx/effect/ImageEffect.hpp>

#include <cstdint>
#include <functional>
#include <map>
#include <optional>
#include <string>
#include <utility>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN
namespace nuke {

/*! Which planes a render does not name go through. */
enum class PassThrough : std::uint8_t { Block = 0, Copy, RenderEach };

inline bool hasPlanes(const HostProfile&) noexcept { return false; }
inline void declarePlanes(EffectDescriptor&, PassThrough = PassThrough::Copy) {}
inline std::vector<std::string> planes(const ClipInstance&) { return {kPlaneColour}; }

struct PlaneNeeds {
	std::map<std::string, std::vector<std::string>> clips;
	std::string passThroughClip;
	std::optional<Time> passThroughTime;
	std::optional<int> passThroughView;
};

class Planes final : public Component {
public:
	using Answer = std::function<PlaneNeeds(ImageEffect& effect, const RenderSnapshot& snapshot)>;
	explicit Planes(Answer) {}
};

inline void declareTransforms(EffectDescriptor&) {}

class Transforms final : public Component {
public:
	using Answer = std::function<std::optional<Transform2D>(ImageEffect& effect, const RenderSnapshot& snapshot)>;
	explicit Transforms(Answer, std::string = kClipSource) {}
};

}  // namespace nuke
OFXGRIP_NAMESPACE_END
