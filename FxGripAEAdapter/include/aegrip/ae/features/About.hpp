// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  About.hpp
	@brief The About menu of an effect: links, texts, and dialogs.

	Introduced in AEGrip 0.1.0. Adobe's own About box shows `EffectDescriptor::about`. This menu adds rows
	that open a page or show a text.
*/
#pragma once

#include <aegrip/ae/features/AboutMenu.hpp>
#include <aegrip/ae/features/MenuFeature.hpp>
#include <aegrip/core/Services.hpp>

#include <memory>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The disk ID of the About menu. */
inline constexpr ParameterId kParameterIdAboutMenu = 9993;

/*! The About menu. */
class About final : public MenuFeature {
public:
	static constexpr int kPriority = -12;

	/*! `paths` opens the links. */
	About(AboutMenu menu, std::shared_ptr<PathService> paths);

	int priority() const noexcept override { return kPriority; }
	const AboutMenu& menu() const noexcept { return about_; }

protected:
	std::vector<PopupEntry> rows() const override;
	Error picked(const std::string& key, ParamChange& change) const override;

private:
	AboutMenu about_;
	std::shared_ptr<PathService> paths_;
};

AEGRIP_NAMESPACE_END
