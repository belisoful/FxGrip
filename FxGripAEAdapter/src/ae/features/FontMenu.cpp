// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/FontMenu.hpp>

#include <aegrip/core/FontCatalog.hpp>

#include <algorithm>

AEGRIP_NAMESPACE_BEGIN

void FontMenu::declare(ParamDeclarations& params)
{
	std::vector<std::string> families = spec_.families.empty() ? systemFontFamilies() : spec_.families;
	if (std::find(families.begin(), families.end(), spec_.family) == families.end()) {
		families.insert(families.begin(), spec_.family);
	}
	std::vector<PopupEntry> entries;
	entries.reserve(families.size());
	for (const std::string& family : families) {
		entries.push_back({family, family});
	}
	menu_ = params.popup(spec_.id, spec_.name, std::move(entries)).defaultEntry(spec_.family).notAnimated().notifies();
	name_ = params.arbitrary<FontFamily>(spec_.familyId, "Font Family").defaultValue(FontFamily{spec_.family}).notAnimated().hidden();
}

Error FontMenu::paramChanged(ParamChange& change) const
{
	if (!change.is(menu_) || !keepsName(change.profile())) {
		return Error::none();
	}
	return change.set(name_, FontFamily{change.entry(menu_)});
}

std::string FontMenu::family(const PreRender& pre) const
{
	return keepsName(pre.profile()) ? pre.value(name_).name : pre.entry(menu_);
}

std::string FontMenu::family(const ParamReader& params) const
{
	return keepsName(params.profile()) ? params.value(name_).name : params.entry(menu_);
}

AEGRIP_NAMESPACE_END
