// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/MenuFeature.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

void MenuFeature::declareParams(ParamDeclarations& params)
{
	params.popup(menu_.id, name_, rows()).notifies().notAnimated();
}

Error MenuFeature::paramChanged(ParamChange& change) const
{
	if (!change.is(menu_)) {
		return Error::none();
	}
	const std::string key = change.entry(menu_);
	const std::string title = change.table().find(menu_.id)->entry(1)->key;
	if (key == title) {
		return Error::none();
	}
	// The row returns first, so an action that fails leaves no chosen row. A host that keeps no written
	// value leaves the row, and the next click on another row still works.
	(void)change.setEntry(menu_, title);
	return picked(key, change);
}

AEGRIP_NAMESPACE_END
