// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  NukeExtensions.hpp
	@brief The planes a frame names.
	@discussion The FxPlug form of OfxGrip's header. FxPlug delivers the color of a clip and no other
	plane, so the color has a name and the suites of Nuke are absent.
*/
#pragma once

#include <ofxgrip/core/Types.hpp>

OFXGRIP_NAMESPACE_BEGIN
namespace nuke {

inline constexpr const char* kPlaneColour = "uk.co.thefoundry.OfxImagePlaneColour";
inline constexpr const char* kPlaneForwardMotion = "uk.co.thefoundry.OfxImagePlaneForwardMotionVector";
inline constexpr const char* kPlaneBackwardMotion = "uk.co.thefoundry.OfxImagePlaneBackMotionVector";
inline constexpr const char* kPlaneDisparityLeft = "uk.co.thefoundry.OfxImagePlaneStereoDisparityLeft";
inline constexpr const char* kPlaneDisparityRight = "uk.co.thefoundry.OfxImagePlaneStereoDisparityRight";
/*! The mark of an effect that reads or makes planes. The adapter lists it as an omission. */
inline constexpr const char* kPropMultiPlanar = "uk.co.thefoundry.OfxImageEffectPropMultiPlanar";

}  // namespace nuke
OFXGRIP_NAMESPACE_END
