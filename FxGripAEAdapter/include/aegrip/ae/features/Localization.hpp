// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Localization.hpp
	@brief Shows the names and texts of the parameters in the user's language.

	Introduced in AEGrip 0.1.0. A declared name, label, or entry is the key of a `.strings` table in the bundle
	(`core/StringTable.hpp`). A text without a translation stays as it is. The effect's own name stays too,
	because the resource states it and projects show it.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/core/StringTable.hpp>

AEGRIP_NAMESPACE_BEGIN

/*! The feature. */
class Localization final : public EffectFeature {
public:
	static constexpr int kPriority = kPriorityLast;

	explicit Localization(StringTable table) : table_(std::move(table)) {}

	int priority() const noexcept override { return kPriority; }
	/*! Translates the declarations. A name Adobe cannot store in 31 bytes is cut there, and a cut name finds
	    the translation of the whole one. A mark that Adobe reads as part of a menu is replaced. */
	void paramsDeclared(ParamDeclarations& params) override;

	const StringTable& table() const noexcept { return table_; }

private:
	StringTable table_;
};

AEGRIP_NAMESPACE_END
