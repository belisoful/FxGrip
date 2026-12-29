// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ValueControls.hpp
	@brief The editors of the framework's value types as rows in the Effect Controls panel.

	Introduced in AEGrip 0.1.0. An effect declares the row's size and makes the control:

		ramp_ = params.arbitrary<GradientValue>(5, "Ramp").control(kGradientRow.width, kGradientRow.height);
		...
		std::unique_ptr<EffectControl> createControl(ParameterId id, UiParameters& params) const override
		{
			return id == ramp_.id ? makeGradientControl(params, access(params, ramp_)) : nullptr;
		}

	A drag writes the value at every step, so the picture follows. The adapters make the controls of their
	parameters themselves.
*/
#pragma once

#include <aegrip/ae/effect/EncodedValue.hpp>
#include <aegrip/ae/ui/ContentControl.hpp>
#include <aegrip/core/CurveSetEditor.hpp>
#include <aegrip/core/GradientEditor.hpp>
#include <aegrip/core/HistogramEditor.hpp>
#include <aegrip/core/NativeWindow.hpp>
#include <aegrip/core/TrackerOptionsEditor.hpp>

#include <functional>
#include <memory>
#include <span>
#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! How a row reaches its value. */
template <typename T>
struct ValueAccess {
	std::function<T()> read;
	/*! Stores a value. `isEnd` is false for the steps of a drag before its last one. */
	std::function<Error(const T& value, bool isEnd)> write;
};

/*! The access to an arbitrary parameter. */
template <typename T>
ValueAccess<T> access(UiParameters& params, ArbitraryParam<EncodedValue<T>> handle)
{
	return {[&params, handle] { return params.value(handle).data; }, [&params, handle](const T& value, bool) { return params.set(handle, value); }};
}

/*! The access to a text parameter. */
inline ValueAccess<std::string> access(UiParameters& params, TextParam handle)
{
	return {[&params, handle] { return params.value(handle).text; }, [&params, handle](const std::string& value, bool) { return params.set(handle, value); }};
}

/*! The rows' sizes in the panel's pixels. */
inline constexpr WindowSize kGradientRow{240, 132};
inline constexpr WindowSize kHistogramRow{240, 170};
inline constexpr WindowSize kTrackerRow = TrackerOptionsEditor::kPreferredSize;
inline constexpr WindowSize kTextRow{200, 20};
WindowSize curvesRow(std::size_t channels) noexcept;

std::unique_ptr<EffectControl> makeGradientControl(UiParameters& params, ValueAccess<GradientData> value);
/*! `channels` names the curves and their labels, from the top. */
std::unique_ptr<EffectControl> makeCurvesControl(UiParameters& params, std::span<const CurveChannel> channels, ValueAccess<CurveSet> value);
std::unique_ptr<EffectControl> makeHistogramControl(UiParameters& params, ValueAccess<HistogramLevels> value);
/*! Edits the options of a tracker and leaves its samples. */
std::unique_ptr<EffectControl> makeTrackerControl(UiParameters& params, ValueAccess<ObjectTrackerData> value);
/*! Edits a text in a dialog with the title. */
std::unique_ptr<EffectControl> makeTextControl(UiParameters& params, std::string title, bool multiline, ValueAccess<std::string> value);

AEGRIP_NAMESPACE_END
