// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/host/Quirks.hpp>

#include <array>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr auto kRegistry = std::to_array<QuirkInfo>({
	{Quirk::MfrClonesSequenceData, "Q-AE-001", "MfrClonesSequenceData", HostApp::AfterEffects},
	{Quirk::MfrReadOnlySequenceData, "Q-AE-002", "MfrReadOnlySequenceData", HostApp::AfterEffects},
	{Quirk::MfrNeedsFlattenFlag, "Q-AE-003", "MfrNeedsFlattenFlag", HostApp::AfterEffects},
	{Quirk::FlattenedSeqDataMustBeNulled, "Q-AE-004", "FlattenedSeqDataMustBeNulled", HostApp::AfterEffects},
	{Quirk::CannotRefuseLoad, "Q-AE-005", "CannotRefuseLoad", HostApp::AfterEffects},
	{Quirk::OutFlagsMustMatchPiPL, "Q-AE-006", "OutFlagsMustMatchPiPL", HostApp::AfterEffects},
	{Quirk::InvisibleNotDynamicInAE, "Q-AE-007", "InvisibleNotDynamicInAE", HostApp::AfterEffects},
	{Quirk::OutputResizeOnlyInFrameSetup, "Q-AE-008", "OutputResizeOnlyInFrameSetup", HostApp::AfterEffects},
	{Quirk::AegpMainThreadOnly, "Q-AE-009", "AegpMainThreadOnly", HostApp::AfterEffects},
	{Quirk::AegpCommandZero, "Q-AE-010", "AegpCommandZero", HostApp::AfterEffects},
	{Quirk::SequenceDataNotUndoable, "Q-AE-011", "SequenceDataNotUndoable", HostApp::AfterEffects},
	{Quirk::GpuWorldFormat, "Q-AE-012", "GpuWorldFormat", HostApp::AfterEffects},
	{Quirk::HeadlessRenderEngine, "Q-AE-013", "HeadlessRenderEngine", HostApp::AfterEffects},
	{Quirk::AnalysisAtPreviewResolution, "Q-AE-014", "AnalysisAtPreviewResolution", HostApp::AfterEffects},
	{Quirk::NoGeneratorsOrTransitions, "Q-AE-015", "NoGeneratorsOrTransitions", HostApp::AfterEffects},
	{Quirk::ScriptDialogsAEOnly, "Q-AE-016", "ScriptDialogsAEOnly", HostApp::AfterEffects},
	{Quirk::SpeedFromTimeRemap, "Q-AE-017", "SpeedFromTimeRemap", HostApp::AfterEffects},
	{Quirk::CannotWriteParams, "Q-PPRO-001", "CannotWriteParams", HostApp::PremierePro},
	{Quirk::GpuFilterParamsByIndex, "Q-PPRO-002", "GpuFilterParamsByIndex", HostApp::PremierePro},
	{Quirk::IgnoresEnableAndLabel, "Q-PPRO-003", "IgnoresEnableAndLabel", HostApp::PremierePro},
	{Quirk::InvisibleIsDynamic, "Q-PPRO-004", "InvisibleIsDynamic", HostApp::PremierePro},
	{Quirk::CustomUISuiteV1Only, "Q-PPRO-005", "CustomUISuiteV1Only", HostApp::PremierePro},
	{Quirk::NoCustomUIOnStandardParams, "Q-PPRO-006", "NoCustomUIOnStandardParams", HostApp::PremierePro},
	{Quirk::NoOverlayThemeSuite, "Q-PPRO-007", "NoOverlayThemeSuite", HostApp::PremierePro},
	{Quirk::NoIterateFloatOrGeneric, "Q-PPRO-008", "NoIterateFloatOrGeneric", HostApp::PremierePro},
	{Quirk::MissingAEUtilitySuites, "Q-PPRO-009", "MissingAEUtilitySuites", HostApp::PremierePro},
	{Quirk::NoColorPickerDialog, "Q-PPRO-010", "NoColorPickerDialog", HostApp::PremierePro},
	{Quirk::No3DLightsCameras, "Q-PPRO-011", "No3DLightsCameras", HostApp::PremierePro},
	{Quirk::NoAegpInPremiere, "Q-PPRO-012", "NoAegpInPremiere", HostApp::PremierePro},
	{Quirk::TextButtonParamsAsPlaceholders, "Q-PPRO-013", "TextButtonParamsAsPlaceholders", HostApp::PremierePro},
	{Quirk::PixelFormatNegotiation, "Q-PPRO-014", "PixelFormatNegotiation", HostApp::PremierePro},
	{Quirk::FixedOutputSize, "Q-PPRO-015", "FixedOutputSize", HostApp::PremierePro},
	{Quirk::SubclipTimeDomain, "Q-PPRO-016", "SubclipTimeDomain", HostApp::PremierePro},
	{Quirk::SpeedFromNodeTime, "Q-PPRO-017", "SpeedFromNodeTime", HostApp::PremierePro},
	{Quirk::SeparateGpuFilterPath, "Q-PPRO-018", "SeparateGpuFilterPath", HostApp::PremierePro},
	{Quirk::NoOptionsButtonRename, "Q-PPRO-019", "NoOptionsButtonRename", HostApp::PremierePro},
	{Quirk::ConcurrentGpuFilterRender, "Q-PPRO-020", "ConcurrentGpuFilterRender", HostApp::PremierePro},
	{Quirk::NoGeneratorType, "Q-PPRO-021", "NoGeneratorType", HostApp::PremierePro},
	{Quirk::LayerParamsAsTrackSelection, "Q-PPRO-022", "LayerParamsAsTrackSelection", HostApp::PremierePro},
	{Quirk::ApplIdHostDetection, "Q-ADOBE-ANY-001", "ApplIdHostDetection", HostApp::Unknown},
	{Quirk::UnsignedPluginRejected, "Q-ADOBE-ANY-002", "UnsignedPluginRejected", HostApp::Unknown},
	{Quirk::WindowsPiPLCodePage, "Q-ADOBE-ANY-003", "WindowsPiPLCodePage", HostApp::Unknown},
	{Quirk::StaticPiPLAndNameLimits, "Q-ADOBE-ANY-004", "StaticPiPLAndNameLimits", HostApp::Unknown},
	{Quirk::NoStringParam, "Q-ADOBE-ANY-005", "NoStringParam", HostApp::Unknown},
	{Quirk::NoIntSlider, "Q-ADOBE-ANY-006", "NoIntSlider", HostApp::Unknown},
	{Quirk::PopupOneBased, "Q-ADOBE-ANY-007", "PopupOneBased", HostApp::Unknown},
	{Quirk::ColorParamNoAlpha, "Q-ADOBE-ANY-008", "ColorParamNoAlpha", HostApp::Unknown},
	{Quirk::GroupsAreTopicPairs, "Q-ADOBE-ANY-009", "GroupsAreTopicPairs", HostApp::Unknown},
	{Quirk::IndexIsIdentity, "Q-ADOBE-ANY-010", "IndexIsIdentity", HostApp::Unknown},
	{Quirk::RelocatableHandles, "Q-ADOBE-ANY-011", "RelocatableHandles", HostApp::Unknown},
	{Quirk::NoKeyframeWriteBack, "Q-ADOBE-ANY-012", "NoKeyframeWriteBack", HostApp::Unknown},
	{Quirk::ParDiscoveryDiffers, "Q-ADOBE-ANY-013", "ParDiscoveryDiffers", HostApp::Unknown},
	{Quirk::YDownCoordinates, "Q-ADOBE-ANY-014", "YDownCoordinates", HostApp::Unknown},
	{Quirk::DrawbotOnlyCustomUI, "Q-ADOBE-ANY-015", "DrawbotOnlyCustomUI", HostApp::Unknown},
});
static_assert(kRegistry.size() == static_cast<std::size_t>(Quirk::Count));

}  // namespace

std::string_view toString(HostApp app) noexcept
{
	switch (app) {
	case HostApp::AfterEffects:
		return "After Effects";
	case HostApp::PremierePro:
		return "Premiere Pro";
	case HostApp::Unknown:
		break;
	}
	return "Unknown";
}

std::span<const QuirkInfo> quirkRegistry() noexcept
{
	return kRegistry;
}

const QuirkInfo& quirkInfo(Quirk quirk) noexcept
{
	return kRegistry[static_cast<std::size_t>(quirk)];
}

bool parseQuirk(std::string_view name, Quirk& out) noexcept
{
	for (const QuirkInfo& info : kRegistry) {
		if (info.name == name) {
			out = info.key;
			return true;
		}
	}
	return false;
}

AEGRIP_NAMESPACE_END
