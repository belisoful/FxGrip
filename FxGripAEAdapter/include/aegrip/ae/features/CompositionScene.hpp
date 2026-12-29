// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  CompositionScene.hpp
	@brief The composition's camera and lights as a `SceneSnapshot` holds them.

	Introduced in AEGrip 0.1.0. The unit changes from a pixel to the height of the layer, y turns up, and z
	turns toward the viewer. The origin is the center of the composition. An effect works on its layer before
	After Effects places the layer, so the scene shows the layer as if it filled the composition.

	- A composition without a camera leaves the scene's own camera, and one without lights its own lights.
	- A light with a distance falloff is as bright everywhere. An environment light has no counterpart.
	- A spot's feather is the part of its cone that fades.
*/
#pragma once

#include <aegrip/ae/effect/Composition.hpp>
#include <aegrip/ae/effect/HostTime.hpp>
#include <aegrip/ae/effect/PreRender.hpp>
#include <aegrip/core/Scene.hpp>
#include <aegrip/core/Types.hpp>

#include <cstdint>

AEGRIP_NAMESPACE_BEGIN

/*! The place and the lens of a camera, over a layer of a size in full-size pixels. The near and the far
    plane come from `like`. */
SceneCamera sceneCamera(const CompositionCamera& camera, Point2D layerSize, const SceneCamera& like);
/*! A light. `center` is the center of the composition in its pixels. */
SceneLight sceneLight(const CompositionLight& light, Point2D center, double layerHeight);

/*! The time some frames after another one, or before it for a negative count. Exact over the smallest scale
    that holds both, and rounded to the time's own scale where that does not fit. A rate that is not positive
    gives the time itself. */
HostTime framesFrom(HostTime time, Rational rate, std::int64_t frames) noexcept;

/*! Puts the composition's camera and lights into a scene, with the camera one frame before and after. The
    descriptor states `readsCamera` and `readsLights`. A host that does not answer leaves the scene as it is,
    and the log gets the reason. */
void useComposition(PreRender& pre, SceneSnapshot& scene);

AEGRIP_NAMESPACE_END
