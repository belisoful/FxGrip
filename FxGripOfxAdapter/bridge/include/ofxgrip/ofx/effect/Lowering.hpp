// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Lowering.hpp
	@brief Which FxPlug parameters stand for an effect's clips and parameters.
	@discussion The FxPlug form of OfxGrip's header. `planParameters` decides, and
	`bridge/src/Parameters.mm` writes the plan as FxGrip parameter configurations.
*/
#pragma once

#include <ofxgrip/core/Error.hpp>
#include <ofxgrip/ofx/api/Properties.hpp>
#include <ofxgrip/ofx/api/Suites.hpp>
#include <ofxgrip/ofx/effect/EffectDescriptor.hpp>
#include <ofxgrip/ofx/host/HostProfile.hpp>

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

/*! The type a parameter keeps on the host, or nothing for a page, which FxPlug does not have. */
std::optional<ParamType> hostParamType(ParamType type, const HostProfile& host) noexcept;
/*! Whether a parameter animates on the host. */
bool paramAnimates(const ParamDeclaration& declaration, const HostProfile& host) noexcept;

namespace bridge {

/*! The profile of FxPlug: what the imported classes ask a host about. */
HostProfile fxPlugProfile();

/*! The FxPlug control of a parameter. */
enum class Control : std::uint8_t {
	Slider,   /*!< One float slider for each dimension. */
	Angle,    /*!< FxPlug reads radians and writes degrees. */
	Percent,
	Integer,  /*!< One integer slider for each dimension. */
	Menu,
	Toggle,
	RGB,
	RGBA,
	Point,    /*!< Fractions of the image, from its lower left. */
	Text,     /*!< The user's text. */
	Stored,   /*!< Hidden text: bytes, custom values, curves, and the instance's state. */
	Button,
	Group,
	Image,    /*!< An image well: a clip beside the effect's own. */
};

/*! The size for which a default in pixels is meant, because FxPlug states no size while an effect
    adds its parameters. */
inline constexpr Point2D kReferenceSize{1920, 1080};

struct HostParameter {
	/*! Empty for an image well. */
	ParamDeclaration declaration;
	Control control{Control::Slider};
	/*! One for each FxPlug parameter: a slider for each dimension, otherwise one. */
	std::vector<std::uint32_t> ids;
	/*! The clip of an image well. */
	std::string clip;
	std::string label;
	std::uint32_t parent{0};
};

struct HostPlan {
	std::vector<HostParameter> parameters;
	/*! The clip that is the effect's own input. Empty for a generator. */
	std::string mainClip;
	/*! What FxPlug or this adapter does not carry over. */
	std::vector<std::string> omissions;

	const HostParameter* parameter(std::string_view name) const noexcept;
	const HostParameter* well(std::string_view clip) const noexcept;
	const HostParameter* byId(std::uint32_t id) const noexcept;
};

/*! A name's FxPlug parameter ID, the same in every version of the plug-in. */
std::uint32_t stableParameterId(std::string_view name) noexcept;
/*! The ID a declared parameter gets: its own when FxGrip leaves it free, otherwise its name's. */
std::uint32_t hostParameterId(const ParamDeclaration& declaration) noexcept;

/*! Plans a context. Fails when two parameters get the same ID. */
Error planParameters(const ContextDescriptor& context, const EffectDescriptor& effect, HostPlan& plan);

/*! What of an effect's description has no FxPlug form, one line each. */
std::vector<std::string> effectOmissions(const EffectDescriptor& effect);

/*! A parameter's range of values and the range of its slider, for a dimension. */
struct SliderRange {
	double minimum;
	double maximum;
	double sliderMinimum;
	double sliderMaximum;
	double delta;
};
SliderRange sliderRange(const ParamDeclaration& declaration, std::size_t dimension) noexcept;
/*! The default of a dimension, in the parameter's own unit. */
double defaultNumber(const ParamDeclaration& declaration, std::size_t dimension) noexcept;
/*! The default text of a text or stored parameter, as the host keeps it. */
std::string defaultText(const ParamDeclaration& declaration);

}  // namespace bridge
OFXGRIP_NAMESPACE_END
