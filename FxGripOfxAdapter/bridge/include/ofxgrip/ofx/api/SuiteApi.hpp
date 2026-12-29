// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SuiteApi.hpp
	@brief The calls `ParamSet` makes on a parameter, answered by `bridge::Parameter`.
	@discussion The FxPlug form of OfxGrip's header, with the calls of the parameter and the
	parametric suite.
*/
#pragma once

#include <ofxgrip/ofx/api/Suites.hpp>

#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <type_traits>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

struct OfxBytes {
	const std::uint8_t* data;
	std::size_t length;
};

class ParameterApiV1 {
public:
	explicit ParameterApiV1(const Suites&) {}

	template <typename... Out>
	Error get(OfxParamHandle parameter, Out*... out) const { return read(parameter, std::nullopt, out...); }
	template <typename... Out>
	Error getAt(OfxParamHandle parameter, Time time, Out*... out) const { return read(parameter, time, out...); }
	template <typename... In>
	Error set(OfxParamHandle parameter, In... values) const { return write(parameter, std::nullopt, values...); }
	template <typename... In>
	Error setAt(OfxParamHandle parameter, Time time, In... values) const { return write(parameter, time, values...); }

	Error keyCount(OfxParamHandle parameter, unsigned& out) const;
	Error keyTime(OfxParamHandle parameter, unsigned index, Time& out) const;
	Error deleteKey(OfxParamHandle parameter, Time time) const { return parameter->deleteKey(time); }
	Error deleteAllKeys(OfxParamHandle parameter) const { return parameter->deleteAllKeys(); }

	/*! FxPlug states neither, so both come from the values: a central difference over a frame, and the
	    trapezoid sum over the frames. */
	template <typename... Out>
	Error derivative(OfxParamHandle parameter, Time time, Out*... out) const
	{
		constexpr int kCount = sizeof...(Out);
		std::array<double, kCount> before{};
		std::array<double, kCount> after{};
		if (Error e = parameter->readNumbers(time - 0.5, before.data(), kCount)) {
			return e;
		}
		if (Error e = parameter->readNumbers(time + 0.5, after.data(), kCount)) {
			return e;
		}
		int i = 0;
		((*out = after[static_cast<std::size_t>(i)] - before[static_cast<std::size_t>(i)], ++i), ...);
		return Error::none();
	}
	template <typename... Out>
	Error integral(OfxParamHandle parameter, Time from, Time to, Out*... out) const
	{
		constexpr int kCount = sizeof...(Out);
		std::array<double, kCount> sum{};
		if (Error e = integrate(parameter, from, to, sum.data(), kCount)) {
			return e;
		}
		int i = 0;
		((*out = sum[static_cast<std::size_t>(i)], ++i), ...);
		return Error::none();
	}

private:
	static Error integrate(OfxParamHandle parameter, Time from, Time to, double* sum, int count);

	/*! Text a caller sees as `char*` lives until the thread's next read. */
	static Error readText(OfxParamHandle parameter, std::optional<Time> time, char** out);
	static Error readBytes(OfxParamHandle parameter, std::optional<Time> time, OfxBytes* out);

	template <typename First, typename... Out>
	Error read(OfxParamHandle parameter, std::optional<Time> time, First* first, Out*... out) const
	{
		if constexpr (std::is_same_v<First, char*>) {
			static_assert(sizeof...(Out) == 0);
			return readText(parameter, time, first);
		} else if constexpr (std::is_same_v<First, OfxBytes>) {
			static_assert(sizeof...(Out) == 0);
			return readBytes(parameter, time, first);
		} else {
			constexpr int kCount = 1 + sizeof...(Out);
			std::array<double, kCount> numbers{};
			if (Error e = parameter->readNumbers(time, numbers.data(), kCount)) {
				return e;
			}
			int i = 0;
			const auto take = [&](auto* to) {
				const double value = numbers[static_cast<std::size_t>(i++)];
				if constexpr (std::is_same_v<std::remove_pointer_t<decltype(to)>, int>) {
					*to = static_cast<int>(std::lround(value));
				} else {
					*to = value;
				}
			};
			take(first);
			(take(out), ...);
			return Error::none();
		}
	}
	template <typename First, typename... In>
	Error write(OfxParamHandle parameter, std::optional<Time> time, First first, In... values) const
	{
		if constexpr (std::is_same_v<First, const char*>) {
			return parameter->writeText(time, first);
		} else if constexpr (std::is_same_v<First, const OfxBytes*>) {
			return writeBytes(parameter, time, *first);
		} else {
			const std::array<double, 1 + sizeof...(In)> numbers{static_cast<double>(first), static_cast<double>(values)...};
			return parameter->writeNumbers(time, numbers.data(), static_cast<int>(numbers.size()));
		}
	}
	static Error writeBytes(OfxParamHandle parameter, std::optional<Time> time, const OfxBytes& bytes);
};

/*! The curves of a parametric parameter, kept as text in a hidden parameter. A curve runs straight
    from point to point and has no keyframes, so the time and the key flag have no effect. */
class ParametricApiV1 {
public:
	explicit ParametricApiV1(const Suites&) {}
	Error value(OfxParamHandle parameter, int curve, Time time, double position, double& out) const;
	Error pointCount(OfxParamHandle parameter, int curve, Time time, int& out) const;
	Error point(OfxParamHandle parameter, int curve, Time time, int index, Point2D& out) const;
	Error setPoint(OfxParamHandle parameter, int curve, Time time, int index, Point2D point, bool addKey) const;
	Error addPoint(OfxParamHandle parameter, int curve, Time time, Point2D point, bool addKey) const;
	Error deletePoint(OfxParamHandle parameter, int curve, int index) const;
	Error deleteAllPoints(OfxParamHandle parameter, int curve) const;
};

using ParametricCurves = std::vector<std::vector<Point2D>>;
std::string encodeParametricCurves(const ParametricCurves& curves);
bool decodeParametricCurves(const std::string& text, ParametricCurves& out);

OFXGRIP_NAMESPACE_END
