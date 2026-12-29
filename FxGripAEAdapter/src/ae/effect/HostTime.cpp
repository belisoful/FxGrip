// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/HostTime.hpp>

#include <algorithm>
#include <limits>
#include <numeric>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr std::int64_t kMax = std::numeric_limits<std::int64_t>::max();
constexpr std::int64_t kMin = std::numeric_limits<std::int64_t>::min();

/*! `a * b`, or nothing when the product does not fit. `b` is positive. */
std::optional<std::int64_t> multiply(std::int64_t a, std::int64_t b) noexcept
{
	if (a > kMax / b || a < kMin / b) {
		return std::nullopt;
	}
	return a * b;
}

struct Divided {
	std::int64_t quotient;
	std::int64_t remainder;  /*!< From 0 to below the divisor. */
};

/*! Division that rounds down, for a positive divisor. */
Divided divide(std::int64_t a, std::int64_t b) noexcept
{
	Divided out{a / b, a % b};
	if (out.remainder < 0) {
		out.remainder += b;
		--out.quotient;
	}
	return out;
}

/*! Compares `an / ad` with `bn / bd` by their continued fractions, which needs no wider integer. */
std::strong_ordering compare(std::int64_t an, std::int64_t ad, std::int64_t bn, std::int64_t bd) noexcept
{
	bool swapped = false;
	for (;;) {
		const Divided a = divide(an, ad);
		const Divided b = divide(bn, bd);
		std::strong_ordering order = a.quotient <=> b.quotient;
		if (order == std::strong_ordering::equal) {
			if (a.remainder != 0 && b.remainder != 0) {
				// Both fractions lie in (0, 1). Their reciprocals compare the other way round.
				an = ad;
				ad = a.remainder;
				bn = bd;
				bd = b.remainder;
				swapped = !swapped;
				continue;
			}
			order = (a.remainder != 0) <=> (b.remainder != 0);
		}
		return swapped ? 0 <=> order : order;
	}
}

}  // namespace

std::strong_ordering operator<=>(const HostTime& a, const HostTime& b) noexcept
{
	return compare(a.value_, a.scale_, b.value_, b.scale_);
}

std::optional<HostTime> HostTime::ofFrame(std::int64_t frame, Rational rate) noexcept
{
	if (rate.num <= 0 || rate.den <= 0) {
		return std::nullopt;
	}
	const std::optional<std::int64_t> value = multiply(frame, rate.den);
	if (!value) {
		return std::nullopt;
	}
	return HostTime(*value, rate.num);
}

std::int64_t HostTime::frameIndex(Rational rate) const noexcept
{
	if (rate.num <= 0 || rate.den <= 0) {
		return 0;
	}
	// The estimate is off by one frame at most below 2^50 frames. The exact comparison settles it. The
	// loops are bounded for a time beyond that.
	auto frame = static_cast<std::int64_t>(std::clamp(frames(rate), -9.0e18, 9.0e18));
	for (int i = 0; i < 4; ++i) {
		const std::optional<HostTime> start = ofFrame(frame, rate);
		if (!start || *start <= *this) {
			break;
		}
		--frame;
	}
	for (int i = 0; i < 4; ++i) {
		const std::optional<HostTime> next = ofFrame(frame + 1, rate);
		if (!next || *next > *this) {
			break;
		}
		++frame;
	}
	return frame;
}

Time HostTime::frames(Rational rate) const noexcept
{
	return rate.num <= 0 || rate.den <= 0 ? 0.0 : seconds() * rate.value();
}

std::optional<HostTime> HostTime::atScale(std::int64_t scale) const noexcept
{
	if (scale <= 0) {
		return std::nullopt;
	}
	// The magnitude is unsigned, because that of the smallest value has no signed form.
	const std::uint64_t magnitude = value_ < 0 ? 0 - static_cast<std::uint64_t>(value_) : static_cast<std::uint64_t>(value_);
	const auto common = static_cast<std::int64_t>(std::gcd(magnitude, static_cast<std::uint64_t>(scale_)));
	const std::int64_t value = value_ / common;
	const std::int64_t reduced = scale_ / common;
	if (scale % reduced != 0) {
		return std::nullopt;
	}
	const std::optional<std::int64_t> scaled = multiply(value, scale / reduced);
	if (!scaled) {
		return std::nullopt;
	}
	return HostTime(*scaled, scale);
}

AEGRIP_NAMESPACE_END
