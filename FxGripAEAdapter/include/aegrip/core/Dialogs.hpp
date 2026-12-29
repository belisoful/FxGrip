// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Dialogs.hpp
	@brief A menu at the pointer and a dialog for text, for a host that offers a plug-in neither.

	Introduced in AEGrip 0.1.0. Both wait for the user. They run on the thread windows belong to, inside a
	click the host reports, so what they return can go into a parameter.

	macOS and Windows have both. On Linux `dialogs()` is null. On Windows a menu needs the host's main
	window.
*/
#pragma once

#include <aegrip/core/ViewContent.hpp>

#include <cstddef>
#include <memory>
#include <optional>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! What a text dialog shows. Introduced in AEGrip 0.1.0. */
struct TextPrompt {
	std::string title;
	/*! The text to edit. */
	std::string text;
	/*! Takes lines. Return then starts one, and the button alone accepts. */
	bool multiline{false};
};

/*! The dialogs of a platform. Introduced in AEGrip 0.1.0. */
class Dialogs {
public:
	virtual ~Dialogs() = default;
	/*! The edited text, or nothing when the user cancels. */
	virtual std::optional<std::string> text(const TextPrompt& prompt) = 0;
	/*! The index of the chosen row, or nothing when the user chooses none. */
	virtual std::optional<std::size_t> menu(const std::vector<ViewMenuItem>& items) = 0;
};

/*! The dialogs, or null where there are none and off the windows' thread. */
std::shared_ptr<Dialogs> dialogs();
/*! Replaces the platform's dialogs, for tests. Null puts them back. */
void setDialogs(std::shared_ptr<Dialogs> replacement);

AEGRIP_NAMESPACE_END
