// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InstanceState.hpp
	@brief Keyed data that belongs to an applied effect, is saved with the project, and follows undo.

	Introduced in AEGrip 0.1.0. After Effects does not undo a change of the sequence data (Q-AE-011). State
	that must follow undo therefore lives in a hidden arbitrary parameter, disk ID 9998. An effect asks for
	it with `EffectDescriptor::state`. A hook that can write a parameter can write it:

		InstanceState state = change.value(kInstanceState);
		state.entries["com.example.notes"] = bytes;
		change.set(kInstanceState, state);
*/
#pragma once

#include <aegrip/ae/effect/Parameters.hpp>
#include <aegrip/core/Codec.hpp>

#include <cstdint>
#include <map>
#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The keyed data. A key names its owner, as in `com.example.notes`. */
struct InstanceState {
	static constexpr std::uint16_t kVersion = 1;

	std::map<std::string, Bytes, std::less<>> entries;

	/*! An entry's bytes, or null. */
	const Bytes* find(std::string_view key) const noexcept
	{
		const auto found = entries.find(key);
		return found == entries.end() ? nullptr : &found->second;
	}
	bool operator==(const InstanceState&) const = default;
	void encode(ByteWriter& writer) const;
	static bool decode(ByteReader& reader, std::uint16_t version, InstanceState& out);
};

/*! The parameter that holds the state. It exists when the descriptor states `state`. */
inline constexpr ArbitraryParam<InstanceState> kInstanceState{kParameterIdInstanceState};

AEGRIP_NAMESPACE_END
