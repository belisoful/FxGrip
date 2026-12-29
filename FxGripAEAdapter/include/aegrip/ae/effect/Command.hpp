// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Command.hpp
	@brief The commands an Adobe host sends to an effect.

	Introduced in AEGrip 0.1.0. An Adobe host calls one entry point with a selector. The bridge turns the
	selector into a `Command` and calls the hook for it. `Effect::command` sees each one first.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <cstdint>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! A selector of the entry point. */
enum class Command : std::uint8_t {
	Unknown = 0,               /*!< A selector AEGrip does not answer, such as an audio one. */
	About,
	GlobalSetup,
	GlobalSetdown,
	ParamsSetup,
	SequenceSetup,
	SequenceResetup,
	SequenceFlatten,
	GetFlattenedSequenceData,
	SequenceSetdown,
	Options,
	Render,
	SmartPreRender,
	SmartRender,
	SmartRenderGpu,
	GpuDeviceSetup,
	GpuDeviceSetdown,
	UserChangedParam,
	UpdateParamsUI,
	Event,
	ArbitraryCallback,
	GetExternalDependencies,
	QueryDynamicFlags,
	CompletelyGeneral,
	Count,
};

/*! The name of a command. */
std::string_view toString(Command command) noexcept;

/*! One call of the entry point. */
struct CommandCall {
	Command command{Command::Unknown};
	int selector{0};                 /*!< Adobe's number. */
	const void* arguments{nullptr};  /*!< A `raw::EntryArguments`. It is valid during the call. */
};

AEGRIP_NAMESPACE_END
