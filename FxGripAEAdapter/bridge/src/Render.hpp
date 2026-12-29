// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Render.hpp
	@brief Renders a tile with an effect of AEGrip.
*/
#pragma once

#include "RenderState.hpp"

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

/*! The output's bounds in pixels of the destination image. */
Result<FxRect> outputRect(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images);

/*! The part of a source image that a destination tile needs, in pixels of the source image. */
Result<FxRect> sourceRect(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, std::size_t source, FxRect destinationTile);

/*! Fills the destination tile. An effect that renders on the graphics card falls back to the processor when the
    card fails, and the log gets the reason. */
Error renderTile(const EffectDeclaration& declaration, const RenderState& state, const RenderImages& images, FxImageTile* _Nonnull destination);

}  // namespace fxplug

AEGRIP_NAMESPACE_END
