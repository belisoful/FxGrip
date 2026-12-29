// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Visibility.hpp
	@brief Rules that show, hide, enable, and disable parameters.

	Introduced in AEGrip 0.1.0. A rule is a text over the keys of parameters, as in
	`mode == "custom" && amount > 0` (`core/Rules.hpp`). The rules run when the host is about to show the
	parameters. A parameter that a rule names notifies, so a change of it runs the rules again.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/core/Rules.hpp>

#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! When a parameter shows, and when it takes edits. An empty rule leaves that alone. */
struct VisibilityRule {
	ParameterId param{kParameterIdNone};
	std::string visibleWhen;
	std::string enabledWhen;
};

/*! The rules of an effect. */
class Visibility final : public EffectFeature {
public:
	static constexpr int kPriority = -17;

	explicit Visibility(const std::vector<VisibilityRule>& rules);

	int priority() const noexcept override { return kPriority; }
	void setup(EffectDescriptor& descriptor) override { descriptor.updatesParameterUI = true; }
	void paramsDeclared(ParamDeclarations& params) override;
	/*! Runs every rule. A rule that fails goes to the log, and the rest still run. A host that shows no
	    disabled state leaves the parameter enabled. */
	Error updateParamsUI(ParamAppearance& params, const Instance& instance) const override;

	/*! The rules that do not parse. They are ignored. */
	const std::vector<Error>& problems() const noexcept { return problems_; }

private:
	struct Entry {
		ParameterId param;
		Rule visible;
		Rule enabled;
	};
	std::vector<Entry> entries_;
	std::vector<Error> problems_;
};

AEGRIP_NAMESPACE_END
