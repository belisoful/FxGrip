// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/Command.hpp>

#include <array>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr std::array<std::string_view, static_cast<std::size_t>(Command::Count)> kNames{
	"Unknown",          "About",           "GlobalSetup",     "GlobalSetdown",    "ParamsSetup",       "SequenceSetup",
	"SequenceResetup",  "SequenceFlatten", "GetFlattenedSequenceData", "SequenceSetdown", "Options",    "Render",
	"SmartPreRender",   "SmartRender",     "SmartRenderGpu",  "GpuDeviceSetup",   "GpuDeviceSetdown",  "UserChangedParam",
	"UpdateParamsUI",   "Event",           "ArbitraryCallback", "GetExternalDependencies", "QueryDynamicFlags", "CompletelyGeneral",
};

}  // namespace

std::string_view toString(Command command) noexcept
{
	const auto index = static_cast<std::size_t>(command);
	return index < kNames.size() ? kNames[index] : kNames[0];
}

AEGRIP_NAMESPACE_END
