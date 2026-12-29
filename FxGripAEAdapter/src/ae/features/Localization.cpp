// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/Localization.hpp>

#include <string>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! The text cut to a number of bytes, between two characters. */
std::string cut(std::string text, std::size_t most)
{
	if (text.size() > most) {
		std::size_t size = most;
		while (size > 0 && (static_cast<unsigned char>(text[size]) & 0xC0) == 0x80) {
			--size;
		}
		text.resize(size);
	}
	return text;
}

/*! The translation of a text that was brought into Adobe's form before. The table's keys have the whole
    text. A form that two keys share stays as it is. */
template <typename Form>
std::string translated(const StringTable& table, const std::string& text, const Form& form)
{
	std::string found = table.localize(text);
	if (!table.has(text)) {
		const std::string* match = nullptr;
		for (const auto& [key, value] : table.entries()) {
			if (form(key) == text) {
				if (match != nullptr) {
					return text;
				}
				match = &value;
			}
		}
		found = match == nullptr ? text : *match;
	}
	// Adobe takes no empty name.
	return found.empty() ? text : form(std::move(found));
}

}  // namespace

void Localization::paramsDeclared(ParamDeclarations& params)
{
	const auto name = [](std::string text) { return cut(std::move(text), kMaxNameBytes); };
	for (ParamSpec& spec : params.specs()) {
		// A label can be longer than a name, unless it was cut as one.
		spec.label = table_.has(spec.label) ? table_.localize(spec.label) : translated(table_, spec.label, name);
		spec.name = translated(table_, spec.name, name);
		for (PopupEntry& entry : spec.entries) {
			if (!entry.isSeparator()) {
				entry.label = translated(table_, entry.label, popupLabel);
			}
		}
	}
}

AEGRIP_NAMESPACE_END
