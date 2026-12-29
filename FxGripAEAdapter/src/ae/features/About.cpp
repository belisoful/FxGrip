// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/About.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

std::string titleOf(const AboutMenu& menu)
{
	return menu.name.empty() ? std::string("About") : menu.name;
}

/*! The key of an entry by its place from 0. */
std::string keyOf(std::size_t place)
{
	return "row" + std::to_string(place + 1);
}

}  // namespace

About::About(AboutMenu menu, std::shared_ptr<PathService> paths) : MenuFeature(kParameterIdAboutMenu, titleOf(menu)), about_(std::move(menu)), paths_(std::move(paths)) {}

std::vector<PopupEntry> About::rows() const
{
	std::vector<PopupEntry> rows{{"about", about_.mainText.empty() ? titleOf(about_) : about_.mainText}};
	for (std::size_t i = 0; i < about_.entries.size(); ++i) {
		const AboutEntry& entry = about_.entries[i];
		if (entry.kind == AboutEntry::Kind::Separator) {
			rows.push_back(PopupEntry::separator());
		} else {
			rows.push_back({keyOf(i), entry.kind == AboutEntry::Kind::Dialog ? entry.label + "..." : entry.label});
		}
	}
	return rows;
}

Error About::picked(const std::string& key, ParamChange& change) const
{
	for (std::size_t i = 0; i < about_.entries.size(); ++i) {
		const AboutEntry& entry = about_.entries[i];
		if (key != keyOf(i)) {
			continue;
		}
		if (entry.kind == AboutEntry::Kind::Dialog) {
			change.showMessage(entry.dialogText.empty() ? entry.label : entry.dialogText);
			return Error::none();
		}
		if (entry.kind != AboutEntry::Kind::Link) {
			return Error::none();
		}
		std::vector<std::string> links{entry.url};
		links.insert(links.end(), entry.fallbacks.begin(), entry.fallbacks.end());
		for (const std::string& link : links) {
			if (!link.empty() && paths_ != nullptr && paths_->openUrl(link)) {
				return Error::none();
			}
		}
		change.showMessage(entry.label + ": " + entry.url);
		return Error::none();
	}
	return Error::none();
}

AEGRIP_NAMESPACE_END
