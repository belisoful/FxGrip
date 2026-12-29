// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  RowContent.hpp
	@brief The contents of simple rows: a line of text the user can edit, a caption, and a divider.

	Introduced in AEGrip 0.1.0. Adobe has no parameter for text. A text row shows the value and opens a
	dialog at a click.
*/
#pragma once

#include <aegrip/core/Divider.hpp>
#include <aegrip/core/ViewContent.hpp>

#include <cstdint>
#include <functional>
#include <string>

AEGRIP_NAMESPACE_BEGIN

/*! A text in a box. A click opens a dialog that edits it (`Dialogs`). */
class TextRow final : public ViewContent {
public:
	/*! The dialog's title. */
	std::string title;
	bool multiline{false};
	std::function<void(const std::string&)> onCommit;

	const std::string& text() const noexcept { return text_; }
	void setText(std::string text);

	void draw(DrawKit& kit) override;
	void mouseUp(const ViewMouse& mouse) override;

private:
	std::string text_;
};

/*! How a caption looks. */
enum class CaptionStyle : std::uint8_t {
	Plain = 0,  /*!< At the left, in the panel's text color. */
	Banner,     /*!< In the middle of a filled band. */
};

/*! A text the user cannot edit. */
class CaptionRow final : public ViewContent {
public:
	explicit CaptionRow(CaptionStyle style = CaptionStyle::Plain) : style_(style) {}
	const std::string& text() const noexcept { return text_; }
	void setText(std::string text);
	void draw(DrawKit& kit) override;

private:
	CaptionStyle style_;
	std::string text_;
};

/*! A line across the row. */
class DividerRow final : public ViewContent {
public:
	explicit DividerRow(DividerLayout layout) : layout_(layout) {}
	void draw(DrawKit& kit) override;

private:
	DividerLayout layout_;
};

/*! The text's first line, cut to a width, with an ellipsis where something is missing. */
std::string fittingText(DrawKit& kit, const std::string& utf8, double width);

AEGRIP_NAMESPACE_END
