// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  MenuFeature.hpp
	@brief A popup that runs an action for each row and returns to its first row.

	Introduced in AEGrip 0.1.0. The About, licensing, and debug menus derive from it. Adobe has no menu
	control of its own in the Effect Controls panel, so a popup takes its place.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>

#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! A menu of actions. */
class MenuFeature : public EffectFeature {
public:
	/*! Shows the rows and none of the actions. The first row is the menu's title. */
	void declareParams(ParamDeclarations& params) override;
	/*! Runs the chosen row and shows the first one again. */
	Error paramChanged(ParamChange& change) const override;

	ParameterId id() const noexcept { return menu_.id; }

protected:
	MenuFeature(ParameterId id, std::string name) : menu_{id}, name_(std::move(name)) {}
	/*! The rows, asked once at declaration. */
	virtual std::vector<PopupEntry> rows() const = 0;
	/*! Runs a row by its key. Main thread. */
	virtual Error picked(const std::string& key, ParamChange& change) const = 0;

private:
	PopupParam menu_;
	std::string name_;
};

AEGRIP_NAMESPACE_END
