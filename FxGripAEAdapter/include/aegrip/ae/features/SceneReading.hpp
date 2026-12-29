// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SceneReading.hpp
	@brief The camera and the lights an effect has as parameters: their list, and the reading of them.

	Introduced in AEGrip 0.1.0. `Space` declares the parameters for a native effect, and each adapter in its
	own model. Every parameter animates.

	- The unit is the height of the layer. The layer is a plane of height 1 at the origin, x to the right,
	  y up, and z toward the viewer. The first camera frames it exactly.
	- A place is three sliders, X, Y, and Z. After Effects' own 3D point is a place on the layer in pixels.
	- A camera has a place, a target, a roll, a focal length on a sensor 24 mm high, and its near and far
	  planes.
	- A light has a kind, which is Off at first, a color, an intensity, a place, a target it points at, and a
	  spot's cone and falloff angles.
	- One checkbox has the composition's camera and lights take their place (`CompositionScene`).
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Scene.hpp>
#include <aegrip/core/Types.hpp>
#include <aegrip/core/Value.hpp>

#include <array>
#include <functional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The most lights an effect has as parameters. */
inline constexpr unsigned kMaximumSceneLightParameters = 8;
/*! The key of the checkbox for the composition's camera and lights. */
inline constexpr std::string_view kSceneCompositionKey = "sceneComposition";
/*! The key of the encoded scene in an adapter's render snapshot. */
inline constexpr std::string_view kSceneSnapshotKey = "aegrip.scene";
inline constexpr double kSceneFocalLength = 50.0;
inline constexpr double kSceneSensorHeight = 24.0;
/*! The camera's place at which the layer fills the frame. */
inline constexpr Point3D kSceneCameraPosition{0, 0, kSceneFocalLength / kSceneSensorHeight};
/*! The kinds of a light, as keys and labels, in the menu's order. */
inline constexpr std::array<std::pair<std::string_view, std::string_view>, 5> kSceneLightKinds{
	{{"off", "Off"}, {"ambient", "Ambient"}, {"directional", "Directional"}, {"point", "Point"}, {"spot", "Spot"}}};

/*! The key of a parameter: `camera` and the capitalized field for the camera (`cameraFocalLength`), and
    `light<n>` and the field for light `n`, counted from 1 (`light2Kind`). */
std::string sceneParameterKey(std::string_view field, unsigned light = 0);

/*! One parameter of the scene. */
struct SceneParameter {
	enum class Form : std::uint8_t {
		Group = 0,  /*!< Holds the parameters after it, up to the next group. */
		Toggle,
		Number,
		Angle,      /*!< Degrees on a dial. */
		Color,
		Menu,       /*!< One of `kSceneLightKinds`. */
	};
	Form form{Form::Number};
	std::string key;
	std::string label;
	double value{0};
	double minimum{0};
	double maximum{0};
	double shownMinimum{0};
	double shownMaximum{0};
	std::string hint;
	/*! A rule over the keys (`core/Rules.hpp`). */
	std::string visibleWhen;
};

/*! The parameters in the panel's order: the checkbox, the camera, and up to
    `kMaximumSceneLightParameters` lights. */
std::vector<SceneParameter> sceneParameters(unsigned lightCount);

/*! Where the values come from. A name is a parameter's key, or the key of a place without its axis, as in
    `cameraPosition`. */
struct SceneSource {
	std::function<bool(const std::string& name)> has;
	/*! The value at a time in frames. A menu gives the place of its entry, from 0. An angle counts
	    counterclockwise. */
	std::function<Error(const std::string& name, Time time, Value& out)> read;
};

/*! Reads the scene at a time, with the camera one frame before and after. A parameter the source lacks
    keeps the value `SceneSnapshot` starts with. */
Error captureScene(const SceneSource& source, Time time, double frameRate, SceneSnapshot& out);

AEGRIP_NAMESPACE_END
