// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  EffectDescriptor.hpp
	@brief What an effect is and what it needs from the host, stated once.

	Introduced in AEGrip 0.1.0. The author states intent. `deriveFlags` turns it into the flags that
	After Effects reads from the PiPL resource and again at global setup. Both come from this one place,
	so they agree (Q-AE-006).
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/ae/effect/InstanceState.hpp>
#include <aegrip/core/FlatType.hpp>
#include <aegrip/core/Types.hpp>

#include <bitset>
#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The longest name Adobe stores, in bytes: an effect's name, match name, and category, and a
    parameter's name. */
inline constexpr std::size_t kMaxNameBytes = 31;

/*! How finished a release is. */
enum class ReleaseStage : std::uint8_t {
	Develop = 0,
	Alpha,
	Beta,
	Release,
};

/*! An effect's version. Adobe packs it into 32 bits, which limits each field. */
struct EffectVersion {
	unsigned major{1};      /*!< Up to 127. */
	unsigned minor{0};      /*!< Up to 15. */
	unsigned bugfix{0};     /*!< Up to 15. */
	ReleaseStage stage{ReleaseStage::Release};
	unsigned build{1};      /*!< Up to 511. */
	bool operator==(const EffectVersion&) const = default;
};

/*! The highest bit depth an effect renders at in After Effects. Each depth includes the ones below. */
enum class DeepestDepth : std::uint8_t {
	Eight = 0,
	Sixteen,
	Float,
};

/*! What Adobe's flags say. The bridge maps each one to Adobe's bit. */
enum class EffectFlag : std::uint8_t {
	SixteenBit = 0,             /*!< `DEEP_COLOR_AWARE` */
	FloatColor,                 /*!< `FLOAT_COLOR_AWARE` */
	SmartRender,                /*!< `SUPPORTS_SMART_RENDER` */
	ThreadedRendering,          /*!< `SUPPORTS_THREADED_RENDERING` */
	FlattenedSequenceData,      /*!< `SUPPORTS_GET_FLATTENED_SEQUENCE_DATA` */
	SequenceDataNeedsFlattening,/*!< `SEQUENCE_DATA_NEEDS_FLATTENING` */
	OtherTimes,                 /*!< `WIDE_TIME_INPUT` with `AUTOMATIC_WIDE_TIME_INPUT` */
	VariesWithoutParameters,    /*!< `NON_PARAM_VARY` */
	ExpandsOutput,              /*!< `I_EXPAND_BUFFER` */
	EveryPixelIndependent,      /*!< `PIX_INDEPENDENT` */
	ReadsTransparentPixels,     /*!< `REVEALS_ZERO_ALPHA` */
	MixesDependencies,          /*!< `I_MIX_GUID_DEPENDENCIES` */
	UpdatesParameterUI,         /*!< `SEND_UPDATE_PARAMS_UI` */
	CustomUI,                   /*!< `CUSTOM_UI` */
	OptionsDialog,              /*!< `I_DO_DIALOG` */
	GpuFloat,                   /*!< `SUPPORTS_GPU_RENDER_F32` */
	CollapsedTopics,            /*!< `PARAM_GROUP_START_COLLAPSED_FLAG` */
	ExternalDependencies,       /*!< `I_HAVE_EXTERNAL_DEPENDENCIES` */
	DynamicFlags,               /*!< `SUPPORTS_QUERY_DYNAMIC_FLAGS` */
	Utf8Text,                   /*!< `STRINGS_ARE_UTF8` */
	CompositionCamera,          /*!< `I_USE_3D_CAMERA` */
	CompositionLights,          /*!< `I_USE_3D_LIGHTS` */
	Count,
};

/*! A set of flags. */
class EffectFlags {
public:
	EffectFlags& set(EffectFlag flag, bool on = true)
	{
		bits_.set(static_cast<std::size_t>(flag), on);
		return *this;
	}
	bool has(EffectFlag flag) const noexcept { return bits_.test(static_cast<std::size_t>(flag)); }
	bool operator==(const EffectFlags&) const = default;

private:
	std::bitset<static_cast<std::size_t>(EffectFlag::Count)> bits_;
};

class EffectFeature;

/*! The declaration an author fills in `Effect::setup`. */
struct EffectDescriptor {
	std::string name;           /*!< Shown in the Effects menu. Up to 31 bytes. */
	/*! The identity a project stores. Printable ASCII, up to 31 bytes. It never changes after a
	    release. */
	std::string matchName;
	std::string category;       /*!< The submenu. Up to 31 bytes. */
	EffectVersion version;
	std::string about;          /*!< The text of the About box. Empty shows the name and version. */
	std::string supportUrl;    /*!< Up to 255 bytes. */

	DeepestDepth depth{DeepestDepth::Float};
	/*! Frames render on several threads. An effect turns it off only for a library that cannot. */
	bool multiFrameRendering{true};
	/*! The effect reads a layer or a parameter at a time other than the one it renders. */
	bool readsOtherTimes{false};
	/*! The picture changes from frame to frame with the same parameters, as noise does. */
	bool variesOverTime{false};
	/*! The output can be larger than the layer. */
	bool expandsOutput{false};
	/*! Each output pixel depends only on the same input pixel. */
	bool everyPixelIndependent{false};
	/*! The effect shows color that lies under zero alpha. */
	bool readsTransparentPixels{false};
	/*! `PreRender::dependsOn` is used. */
	bool mixesDependencies{false};
	/*! `Effect::updateParamsUI` is used. */
	bool updatesParameterUI{false};
	/*! `Effect::options` shows a dialog. */
	bool optionsDialog{false};
	/*! The text of the button that opens it. Empty shows the host's own word. Up to 31 bytes. */
	std::string optionsName;
	/*! `Effect::render` handles a frame on the GPU, which a kernel does. It needs `DeepestDepth::Float`.
	    A build without a GPU backend, as on Windows today, declares a CPU render to the host. */
	bool rendersOnGpu{false};
	/*! `Effect::createOverlay` makes a control over the layer. */
	bool drawsOverlay{false};
	/*! `PreRender::camera` is used. After Effects renders the frame again when the camera moves. */
	bool readsCamera{false};
	/*! `PreRender::lights` is used. */
	bool readsLights{false};
	/*! `PreRender::clip` is used. The picture then counts as one that varies from frame to frame, and Premiere
	    Pro renders the effect in software. */
	bool readsClip{false};
	/*! `Effect::externalDependencies` names files or fonts the project needs. */
	bool externalDependencies{false};
	/*! `Effect::dynamicFlags` narrows the flags by the current parameters. */
	bool dynamicFlags{false};

	/*! Declares the type of the data each applied effect keeps in its sequence data. */
	template <FlatValue T>
	void sequenceData()
	{
		sequenceType = std::make_shared<FlatTypeOf<T>>();
	}
	std::shared_ptr<const FlatType> sequenceType;  /*!< Null when the effect keeps none. */

	/*! The keyed data a new effect starts with, for an effect that keeps `kInstanceState`. Nothing keeps
	    none. */
	std::optional<InstanceState> state;

	/*! Adds a part that works beside the effect, and gives it back. */
	template <typename F, typename... Arguments>
	F& add(Arguments&&... arguments)
	{
		auto feature = std::make_shared<F>(std::forward<Arguments>(arguments)...);
		features.push_back(feature);
		return *feature;
	}
	std::vector<std::shared_ptr<EffectFeature>> features;
};

/*! What the framework knows about an effect beyond its descriptor. */
struct EffectFacts {
	bool hasCustomControl{false};
	bool hasCollapsedTopic{false};
};

/*! Every problem of a descriptor. Empty when it is valid. */
std::vector<Error> checkDescriptor(const EffectDescriptor& descriptor);
/*! The flags of a valid descriptor. */
EffectFlags deriveFlags(const EffectDescriptor& descriptor, const EffectFacts& facts) noexcept;
/*! The problem of a name Adobe stores, or none. */
Error checkName(std::string_view what, std::string_view name);

AEGRIP_NAMESPACE_END
