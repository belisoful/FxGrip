// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Debug.hpp
	@brief A menu for development: it reveals hidden parameters and forces a license status.

	Introduced in AEGrip 0.1.0. A release leaves the feature out.
*/
#pragma once

#include <aegrip/ae/features/MenuFeature.hpp>
#include <aegrip/core/LicensingSeam.hpp>

#include <mutex>
#include <set>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

class Licensing;

/*! The disk ID of the debug menu. */
inline constexpr ParameterId kParameterIdDebugMenu = 9994;

/*! The debug menu. */
class Debug final : public MenuFeature {
public:
	/*! After `Visibility`, so a reveal wins over a rule. */
	static constexpr int kPriority = kPriorityLast;

	/*! `keepHidden` names the parameters a reveal leaves hidden, beside the framework's own. `licensing`
	    adds the rows that force a status, and outlives this feature. */
	explicit Debug(std::set<ParameterId> keepHidden = {}, Licensing* licensing = nullptr);

	int priority() const noexcept override { return kPriority; }
	void setup(EffectDescriptor& descriptor) override { descriptor.updatesParameterUI = true; }
	Error updateParamsUI(ParamAppearance& params, const Instance& instance) const override;
	void sequenceDestroyed(const Instance& instance) const override;

protected:
	std::vector<PopupEntry> rows() const override;
	Error picked(const std::string& key, ParamChange& change) const override;

private:
	std::set<ParameterId> keepHidden_;
	Licensing* licensing_;
	mutable std::mutex mutex_;
	mutable std::set<std::string, std::less<>> revealed_;  /*!< The effects that show everything, by instance ID. */
	mutable std::set<std::string, std::less<>> hiding_;    /*!< The effects to hide again at the next refresh. */
};

AEGRIP_NAMESPACE_END
