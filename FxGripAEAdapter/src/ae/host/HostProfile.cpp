// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/host/HostProfile.hpp>

#include <array>
#include <initializer_list>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr std::array<std::string_view, static_cast<std::size_t>(Capability::Count)> kCapabilityNames{
	"SmartRender", "MultiFrameRendering", "Aegp",
	"SixteenBitWorlds", "PixelFormatSuite", "GpuFilter",
	"ParameterWrites", "OutputLargerThanLayer", "Point3DParameter",
	"ButtonParameter", "CustomUI", "CustomUIOnStandardParameters",
	"ParameterEnabledState", "UserInterface", "CompositionScene",
	"SharedEffectData", "ClipInfo",
};

/*! The identifier's four characters, with a dot for one that does not print. */
std::string fourCharacters(std::uint32_t id)
{
	std::string out;
	for (int shift = 24; shift >= 0; shift -= 8) {
		const char c = static_cast<char>((id >> shift) & 0xFF);
		out.push_back(c >= ' ' && c <= '~' ? c : '.');
	}
	return out;
}

}  // namespace

std::string_view toString(Capability capability) noexcept
{
	const auto index = static_cast<std::size_t>(capability);
	return index < kCapabilityNames.size() ? kCapabilityNames[index] : "Unknown";
}

HostProfile HostProfile::forHost(std::uint32_t applicationId, ApiVersion api)
{
	HostProfile profile;
	profile.applicationId_ = applicationId;
	profile.api_ = api;
	const auto offer = [&profile](std::initializer_list<Capability> capabilities) {
		for (const Capability capability : capabilities) {
			profile.setCapability(capability, true);
		}
	};
	if (applicationId == kAfterEffectsId) {
		profile.app_ = HostApp::AfterEffects;
		offer({Capability::SmartRender, Capability::Aegp, Capability::SixteenBitWorlds, Capability::ParameterWrites, Capability::OutputLargerThanLayer,
		       Capability::Point3DParameter, Capability::ButtonParameter, Capability::CustomUI, Capability::CustomUIOnStandardParameters, Capability::ParameterEnabledState,
		       Capability::UserInterface, Capability::CompositionScene});
		profile.setCapability(Capability::MultiFrameRendering, api >= kOldestAfterEffectsApi);
	} else if (applicationId == kPremiereProId) {
		// What Premiere Pro lacks here follows its reported quirks, so a refusal is the safe answer
		// until a live run says otherwise.
		profile.app_ = HostApp::PremierePro;
		offer({Capability::PixelFormatSuite, Capability::GpuFilter, Capability::UserInterface, Capability::SharedEffectData, Capability::ClipInfo});
	}
	return profile;
}

bool HostProfile::has(Quirk quirk) const noexcept
{
	if (const auto forced = overrides_.find(quirk); forced != overrides_.end()) {
		return forced->second;
	}
	const HostApp app = quirkInfo(quirk).app;
	if (app == HostApp::Unknown) {
		return app_ != HostApp::Unknown;
	}
	if (app != app_) {
		return false;
	}
	switch (quirk) {
	case Quirk::MfrClonesSequenceData:
	case Quirk::MfrReadOnlySequenceData:
	case Quirk::MfrNeedsFlattenFlag:
		return supports(Capability::MultiFrameRendering);
	case Quirk::HeadlessRenderEngine:
		return !supports(Capability::UserInterface);
	case Quirk::CannotWriteParams:
		return !supports(Capability::ParameterWrites);
	default:
		return true;
	}
}

Error HostProfile::checkSupported() const
{
	if (app_ == HostApp::Unknown) {
		return Error::make(ErrorCode::Unsupported, "This application is not supported.", "the host is neither After Effects nor Premiere Pro")
			.with("application", fourCharacters(applicationId_));
	}
	// Premiere Pro states an API version of its own, so its age is not judged by this number.
	if (app_ == HostApp::AfterEffects && api_ < kOldestAfterEffectsApi) {
		return Error::make(ErrorCode::Unsupported, "This effect needs After Effects 22.0 or later.", "the effect API is too old")
			.with("api", std::to_string(api_.major) + "." + std::to_string(api_.minor));
	}
	return Error::none();
}

std::vector<Quirk> HostProfile::activeQuirks() const
{
	std::vector<Quirk> out;
	for (const QuirkInfo& info : quirkRegistry()) {
		if (has(info.key)) {
			out.push_back(info.key);
		}
	}
	return out;
}

std::string HostProfile::describe() const
{
	std::string out(toString(app_));
	out += " (" + fourCharacters(applicationId_) + "), effect API " + std::to_string(api_.major) + "." + std::to_string(api_.minor);
	out += "\noffers:";
	for (std::size_t i = 0; i < kCapabilityNames.size(); ++i) {
		if (capabilities_.test(i)) {
			out += " ";
			out += kCapabilityNames[i];
		}
	}
	for (const Quirk quirk : activeQuirks()) {
		const QuirkInfo& info = quirkInfo(quirk);
		out += "\n";
		out += info.registryId;
		out += " ";
		out += info.name;
	}
	return out;
}

AEGRIP_NAMESPACE_END
