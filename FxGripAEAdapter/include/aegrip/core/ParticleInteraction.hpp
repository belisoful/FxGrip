// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  ParticleInteraction.hpp
	@brief The settings of a particle system's inter-particle force.

	Introduced in AEGrip 0.1.0. This is FxGrip's `FxGripParticleInteraction`. The forces combine as
	flags. Gravity and electric share one field evaluation and differ in their coupling. Magnetic
	adds the Biot-Savart term, so electric and magnetic together are the Lorentz force. The fast
	multipole method evaluates the field at the order and acceptance ratio the accuracy tier sets.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Types.hpp>
#include <aegrip/core/Value.hpp>

#include <cstdint>
#include <span>

AEGRIP_NAMESPACE_BEGIN

/*! The forces, as flags. Introduced in AEGrip 0.1.0. */
enum class InteractionKind : std::uint8_t {
	None = 0,
	/*! Mutual gravity, attractive. */
	Gravity = 1u << 0,
	/*! The Coulomb force, repulsive between like charges. */
	Electric = 1u << 1,
	/*! The magnetic force of moving charges. */
	Magnetic = 1u << 2,
};

constexpr InteractionKind operator|(InteractionKind a, InteractionKind b) noexcept
{
	return static_cast<InteractionKind>(static_cast<std::uint8_t>(a) | static_cast<std::uint8_t>(b));
}
constexpr bool has(InteractionKind set, InteractionKind flag) noexcept
{
	return (static_cast<std::uint8_t>(set) & static_cast<std::uint8_t>(flag)) != 0;
}

/*! The accuracy tier. Introduced in AEGrip 0.1.0. */
enum class InteractionAccuracy : std::uint8_t {
	/*! Order 2, acceptance ratio 0.7. */
	Draft = 0,
	/*! Order 4, acceptance ratio 0.5. */
	Standard = 1,
	/*! Order 6, acceptance ratio 0.4. */
	Fine = 2,
};

/*! The settings. Introduced in AEGrip 0.1.0. */
struct ParticleInteraction {
	bool enabled{false};
	InteractionKind kind{InteractionKind::None};
	/*! The gravitational constant G. */
	double gravityStrength{1.0};
	/*! The electric constant k. */
	double electricStrength{1.0};
	double magneticStrength{1.0};
	/*! The softening length ε, in world units, that bounds the near force. */
	double softening{0.01};
	InteractionAccuracy accuracy{InteractionAccuracy::Standard};

	/*! Enabled gravity of a strength. */
	static ParticleInteraction gravity(double strength) noexcept;
	/*! The multipole order for the tier: 2, 4, or 6. */
	std::uint32_t expansionOrder() const noexcept;
	/*! The multipole acceptance ratio for the tier. */
	float theta() const noexcept;

	/*! The binary form, magic `OGPI`. */
	Bytes encode() const;
	/*! Reads a value `encode` wrote. Other bytes leave `out` at its defaults and return an error. */
	static Error decode(std::span<const std::uint8_t> bytes, ParticleInteraction& out);

	bool operator==(const ParticleInteraction&) const = default;
};

AEGRIP_NAMESPACE_END
