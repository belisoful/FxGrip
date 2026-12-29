// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Quirks.hpp
	@brief The After Effects and Premiere Pro entries of the host quirks registry.

	Introduced in AEGrip 0.1.0. One `Quirk` exists per registry entry. The registry is the source of
	the symptom and the handling, and this table holds the identity and the host. Every entry is
	`reported`: it comes from other projects or from Adobe's documentation, and no live host has
	confirmed it.
*/
#pragma once

#include <aegrip/core/Types.hpp>

#include <cstdint>
#include <span>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! An Adobe application. Code asks `HostProfile` for a quirk or a capability and never compares
    this value (D-005). */
enum class HostApp : std::uint8_t {
	Unknown = 0,
	AfterEffects,
	PremierePro,  /*!< Premiere Pro, and any host that reports its identifier. */
};

/*! The name of a host application. */
std::string_view toString(HostApp app) noexcept;

/*! The quirks, named as in the registry. */
enum class Quirk : std::uint16_t {
	// After Effects (Q-AE)
	MfrClonesSequenceData,
	MfrReadOnlySequenceData,
	MfrNeedsFlattenFlag,
	FlattenedSeqDataMustBeNulled,
	CannotRefuseLoad,
	OutFlagsMustMatchPiPL,
	InvisibleNotDynamicInAE,
	OutputResizeOnlyInFrameSetup,
	AegpMainThreadOnly,
	AegpCommandZero,
	SequenceDataNotUndoable,
	GpuWorldFormat,
	HeadlessRenderEngine,
	AnalysisAtPreviewResolution,
	NoGeneratorsOrTransitions,
	ScriptDialogsAEOnly,
	SpeedFromTimeRemap,

	// Premiere Pro (Q-PPRO)
	CannotWriteParams,
	GpuFilterParamsByIndex,
	IgnoresEnableAndLabel,
	InvisibleIsDynamic,
	CustomUISuiteV1Only,
	NoCustomUIOnStandardParams,
	NoOverlayThemeSuite,
	NoIterateFloatOrGeneric,
	MissingAEUtilitySuites,
	NoColorPickerDialog,
	No3DLightsCameras,
	NoAegpInPremiere,
	TextButtonParamsAsPlaceholders,
	PixelFormatNegotiation,
	FixedOutputSize,
	SubclipTimeDomain,
	SpeedFromNodeTime,
	SeparateGpuFilterPath,
	NoOptionsButtonRename,
	ConcurrentGpuFilterRender,
	NoGeneratorType,
	LayerParamsAsTrackSelection,

	// Every Adobe host (Q-ADOBE-ANY)
	ApplIdHostDetection,
	UnsignedPluginRejected,
	WindowsPiPLCodePage,
	StaticPiPLAndNameLimits,
	NoStringParam,
	NoIntSlider,
	PopupOneBased,
	ColorParamNoAlpha,
	GroupsAreTopicPairs,
	IndexIsIdentity,
	RelocatableHandles,
	NoKeyframeWriteBack,
	ParDiscoveryDiffers,
	YDownCoordinates,
	DrawbotOnlyCustomUI,

	Count,
};

/*! A registry entry. */
struct QuirkInfo {
	Quirk key{};
	std::string_view registryId;     /*!< `Q-AE-001` */
	std::string_view name;           /*!< `MfrClonesSequenceData` */
	HostApp app{HostApp::Unknown};   /*!< `Unknown` for an entry of every Adobe host. */
};

/*! Every entry, in the order of `Quirk`. */
std::span<const QuirkInfo> quirkRegistry() noexcept;
/*! The entry of a quirk. */
const QuirkInfo& quirkInfo(Quirk quirk) noexcept;
/*! Finds a quirk by its name. Returns false when none has it. */
bool parseQuirk(std::string_view name, Quirk& out) noexcept;

AEGRIP_NAMESPACE_END
