// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FontMenu.hpp
	@brief A popup of the fonts on this machine, whose choice keeps its name in a project.

	Introduced in AEGrip 0.1.0.

		void setup(EffectDescriptor& d) override { font_ = &d.add<FontMenu>(FontMenuSpec{.id = 1, .familyId = 2}); }
		void declareParams(ParamDeclarations& params) override { font_->declare(params); }
		Error preRender(PreRender& pre) const override
		{
			const std::optional<ImageBuffer> text = textImage("Hello", {.family = font_->family(pre)});
			...
		}

	Adobe stores the place of a popup's entry. The same place names another font on a machine with other fonts.
	A hidden parameter therefore keeps the name of the family. A font that a machine lacks keeps its name there,
	and the text is drawn in the system's default font there.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>

#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The name of a font family, as a project keeps it. */
struct FontFamily {
	static constexpr std::uint16_t kVersion = 1;
	std::string name;
	bool operator==(const FontFamily&) const = default;
	void encode(ByteWriter& writer) const { writer.str(name); }
	static bool decode(ByteReader& reader, std::uint16_t, FontFamily& out) { return reader.str(out.name); }
	std::string toText() const { return name; }
	static bool fromText(std::string_view text, FontFamily& out)
	{
		out.name = std::string(text);
		return true;
	}
};

/*! What a font menu shows. */
struct FontMenuSpec {
	ParameterId id{0};        /*!< The disk ID of the popup. */
	ParameterId familyId{0};  /*!< The disk ID of the hidden parameter with the name. */
	std::string name{"Font"};
	/*! The family of a new effect. */
	std::string family{"Helvetica"};
	/*! The families to list. Empty lists the system's. */
	std::vector<std::string> families;
};

/*! The feature. */
class FontMenu final : public EffectFeature {
public:
	explicit FontMenu(FontMenuSpec spec) : spec_(std::move(spec)) {}

	/*! Declares the popup and its hidden name. Call it in `declareParams`, where the popup belongs. */
	void declare(ParamDeclarations& params);
	/*! Keeps the name of the family the user picked. */
	Error paramChanged(ParamChange& change) const override;

	/*! The family of a frame. */
	std::string family(const PreRender& pre) const;
	/*! The family at a command's time. */
	std::string family(const ParamReader& params) const;

private:
	/*! Premiere Pro keeps no written value (Q-PPRO-001), so the popup's entry counts there. */
	static bool keepsName(const HostProfile& profile) { return profile.supports(Capability::ParameterWrites); }

	FontMenuSpec spec_;
	PopupParam menu_;
	ArbitraryParam<FontFamily> name_;
};

AEGRIP_NAMESPACE_END
