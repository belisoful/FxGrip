// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Properties.hpp
	@brief The named values a parameter has in FxPlug, and their typed keys.
	@discussion The FxPlug form of OfxGrip's header, with the keys `ParamSet` uses.
*/
#pragma once

#include <ofxgrip/ofx/api/PropertySet.hpp>

#include <string>
#include <type_traits>
#include <vector>

OFXGRIP_NAMESPACE_BEGIN

inline constexpr const char* kOfxPropLabel = "label";
inline constexpr const char* kOfxParamPropSecret = "secret";
inline constexpr const char* kOfxParamPropEnabled = "enabled";
inline constexpr const char* kOfxParamPropMin = "minimum";
inline constexpr const char* kOfxParamPropMax = "maximum";
inline constexpr const char* kOfxParamPropDisplayMin = "displayMinimum";
inline constexpr const char* kOfxParamPropDisplayMax = "displayMaximum";
inline constexpr const char* kOfxParamPropChoiceOption = "options";
inline constexpr const char* kParamPropChoiceEnum = "optionValues";

struct ParamOwner {};
struct ClipOwner {};

template <typename Owner, typename T>
struct PropertyKey {
	const char* name;
};

template <typename Owner>
class Properties {
public:
	Properties() = default;
	explicit Properties(PropertySet set) : set_(set) {}
	const PropertySet& raw() const noexcept { return set_; }
	bool valid() const noexcept { return set_.valid(); }

	template <typename T>
	Error set(PropertyKey<Owner, T> key, const std::type_identity_t<T>& value) const
	{
		if constexpr (std::is_same_v<T, bool>) {
			return set_.setInt(key.name, value ? 1 : 0);
		} else if constexpr (std::is_same_v<T, std::string>) {
			return set_.setString(key.name, value);
		} else {
			return set_.setStrings(key.name, value);
		}
	}

private:
	PropertySet set_;
};

namespace prop::param {
inline constexpr PropertyKey<ParamOwner, std::string> kLabel{kOfxPropLabel};
inline constexpr PropertyKey<ParamOwner, bool> kSecret{kOfxParamPropSecret};
inline constexpr PropertyKey<ParamOwner, bool> kEnabled{kOfxParamPropEnabled};
inline constexpr PropertyKey<ParamOwner, std::vector<std::string>> kChoiceOptions{kOfxParamPropChoiceOption};
inline constexpr PropertyKey<ParamOwner, std::vector<std::string>> kChoiceEnum{kParamPropChoiceEnum};
}  // namespace prop::param

OFXGRIP_NAMESPACE_END
