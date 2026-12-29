// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  PropertySet.hpp
	@brief The host's handles, and the named values of a parameter.
	@discussion The FxPlug form of OfxGrip's header. The handle types keep their names, because the
	imported classes hold them. Each is a pointer to an interface of `bridge/Host.hpp`.
*/
#pragma once

#include <ofxgrip/bridge/Config.hpp>
#include <ofxgrip/bridge/Host.hpp>

#include <cmath>
#include <optional>
#include <string>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

using OfxImageEffectHandle = bridge::EffectHost*;
using OfxParamSetHandle = bridge::EffectHost*;
using OfxParamHandle = bridge::Parameter*;
using OfxImageClipHandle = bridge::Clip*;

class PropertySet {
public:
	PropertySet() = default;
	explicit PropertySet(bridge::Properties* properties) : properties_(properties) {}

	bool valid() const noexcept { return properties_ != nullptr; }

	std::optional<double> getDouble(const char* name, int index = 0) const { return at(getDoubles(name), index); }
	std::optional<int> getInt(const char* name, int index = 0) const
	{
		const std::optional<double> value = getDouble(name, index);
		return value ? std::optional<int>(static_cast<int>(std::lround(*value))) : std::nullopt;
	}
	std::optional<std::string> getString(const char* name, int index = 0) const { return at(getStrings(name), index); }
	int getInt(const char* name, int fallback, int index) const { return getInt(name, index).value_or(fallback); }
	double getDouble(const char* name, double fallback, int index) const { return getDouble(name, index).value_or(fallback); }
	std::string getString(const char* name, const std::string& fallback, int index) const { return getString(name, index).value_or(fallback); }
	std::vector<double> getDoubles(const char* name) const { return valid() ? properties_->numbers(name) : std::vector<double>{}; }
	std::vector<std::string> getStrings(const char* name) const { return valid() ? properties_->strings(name) : std::vector<std::string>{}; }
	bool has(const char* name) const { return !getDoubles(name).empty() || !getStrings(name).empty(); }

	Error setInt(const char* name, int value, int index = 0) const { return setDouble(name, value, index); }
	Error setDouble(const char* name, double value, int index = 0) const;
	Error setString(const char* name, const std::string& value) const { return setStrings(name, {value}); }
	Error setStrings(const char* name, const std::vector<std::string>& values) const { return valid() ? properties_->setStrings(name, values) : absent(name); }

private:
	template <typename T>
	static std::optional<T> at(const std::vector<T>& values, int index)
	{
		return index >= 0 && static_cast<std::size_t>(index) < values.size() ? std::optional<T>(values[static_cast<std::size_t>(index)]) : std::nullopt;
	}
	static Error absent(const char* name) { return Error::make(ErrorCode::Unsupported, "FxPlug has no such property").with("property", name); }

	bridge::Properties* properties_{nullptr};
};

inline Error PropertySet::setDouble(const char* name, double value, int index) const
{
	if (!valid()) {
		return absent(name);
	}
	std::vector<double> values = getDoubles(name);
	const auto place = static_cast<std::size_t>(index < 0 ? 0 : index);
	if (values.size() <= place) {
		values.resize(place + 1, value);
	}
	values[place] = value;
	return properties_->setNumbers(name, values);
}

OFXGRIP_NAMESPACE_END
