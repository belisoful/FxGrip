// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Scene.hpp
	@brief The camera and the lights of a Motion project as AEGrip counts them: pixels of the project from its
	top left corner, y down, and z away from the viewer.
*/
#pragma once

#include "HostFramework.hpp"

#include <aegrip/ae/effect/Composition.hpp>

#include <optional>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! Whether the host answers questions about its 3D space. */
bool hasScene(id<FxGripAPIAccessing> _Nonnull apis) noexcept;
/*! The camera and the lights about the center of the image, with y down. The size of the image is not known before
    a render, so the camera is the one of an image with a height of 1. */
std::optional<CompositionCamera> readCamera(id<FxGripAPIAccessing> _Nonnull apis, CMTime time);
std::vector<CompositionLight> readLights(id<FxGripAPIAccessing> _Nonnull apis, CMTime time);
/*! The same in the pixels of an image, from its upper left corner. */
CompositionCamera inImage(CompositionCamera camera, Point2D fullSize) noexcept;
std::vector<CompositionLight> inImage(std::vector<CompositionLight> lights, Point2D fullSize) noexcept;

}  // namespace fxplug

AEGRIP_NAMESPACE_END
