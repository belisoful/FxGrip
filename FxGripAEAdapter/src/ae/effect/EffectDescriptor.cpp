// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/EffectDescriptor.hpp>

#include <algorithm>

AEGRIP_NAMESPACE_BEGIN

namespace {

Error problem(std::string why)
{
	return Error::make(ErrorCode::InvalidManifest, "The effect's declaration is invalid.", std::move(why));
}

bool isControl(char c) noexcept
{
	const auto u = static_cast<unsigned char>(c);
	return u < 0x20 || u == 0x7F;
}

}  // namespace

Error checkName(std::string_view what, std::string_view name)
{
	if (name.empty()) {
		return problem(std::string(what) + " is empty");
	}
	if (name.size() > kMaxNameBytes) {
		return problem(std::string(what) + " is longer than " + std::to_string(kMaxNameBytes) + " bytes")
			.with("name", std::string(name))
			.with("bytes", std::to_string(name.size()));
	}
	if (std::any_of(name.begin(), name.end(), isControl)) {
		return problem(std::string(what) + " holds a control character");
	}
	return Error::none();
}

std::vector<Error> checkDescriptor(const EffectDescriptor& descriptor)
{
	std::vector<Error> problems;
	const auto check = [&problems](Error error) {
		if (error) {
			problems.push_back(std::move(error));
		}
	};
	check(checkName("the name", descriptor.name));
	check(checkName("the match name", descriptor.matchName));
	check(checkName("the category", descriptor.category));
	if (!descriptor.optionsName.empty()) {
		check(checkName("the name of the options button", descriptor.optionsName));
		check(descriptor.optionsDialog ? Error::none() : problem("optionsName needs optionsDialog"));
	}
	if (std::any_of(descriptor.matchName.begin(), descriptor.matchName.end(), [](char c) { return static_cast<unsigned char>(c) > 0x7E; })) {
		problems.push_back(problem("the match name holds a character outside ASCII"));
	}
	if (descriptor.supportUrl.size() > 255) {
		problems.push_back(problem("the support URL is longer than 255 bytes"));
	}
	const EffectVersion& version = descriptor.version;
	if (version.major > 127 || version.minor > 15 || version.bugfix > 15 || version.build > 511) {
		problems.push_back(problem("a version field is above Adobe's limit of 127.15.15 build 511"));
	}
	if (descriptor.rendersOnGpu && descriptor.depth != DeepestDepth::Float) {
		problems.push_back(problem("the effect renders on the GPU and does not render 32-bit float"));
	}
	return problems;
}

EffectFlags deriveFlags(const EffectDescriptor& descriptor, const EffectFacts& facts) noexcept
{
	EffectFlags flags;
	flags.set(EffectFlag::SmartRender);
	flags.set(EffectFlag::SixteenBit, descriptor.depth >= DeepestDepth::Sixteen);
	flags.set(EffectFlag::FloatColor, descriptor.depth >= DeepestDepth::Float);

	// Threaded rendering without the flattened copy is set up incorrectly (Q-AE-003). The framework
	// always keeps an instance ID in the sequence data, so the data always needs flattening.
	flags.set(EffectFlag::ThreadedRendering, descriptor.multiFrameRendering);
	flags.set(EffectFlag::FlattenedSequenceData);
	flags.set(EffectFlag::SequenceDataNeedsFlattening);

	flags.set(EffectFlag::OtherTimes, descriptor.readsOtherTimes);
	flags.set(EffectFlag::VariesWithoutParameters, descriptor.variesOverTime || descriptor.readsClip);
	flags.set(EffectFlag::ExpandsOutput, descriptor.expandsOutput);
	flags.set(EffectFlag::EveryPixelIndependent, descriptor.everyPixelIndependent);
	flags.set(EffectFlag::ReadsTransparentPixels, descriptor.readsTransparentPixels);
	flags.set(EffectFlag::MixesDependencies, descriptor.mixesDependencies);
	flags.set(EffectFlag::UpdatesParameterUI, descriptor.updatesParameterUI);
	flags.set(EffectFlag::OptionsDialog, descriptor.optionsDialog);
	flags.set(EffectFlag::CustomUI, descriptor.drawsOverlay || facts.hasCustomControl);
	flags.set(EffectFlag::CollapsedTopics, facts.hasCollapsedTopic);
	flags.set(EffectFlag::ExternalDependencies, descriptor.externalDependencies);
	flags.set(EffectFlag::DynamicFlags, descriptor.dynamicFlags);
	flags.set(EffectFlag::CompositionCamera, descriptor.readsCamera);
	flags.set(EffectFlag::CompositionLights, descriptor.readsLights);
	// Names, labels, and the text of an arbitrary value are UTF-8 throughout AEGrip.
	flags.set(EffectFlag::Utf8Text);
	// After Effects gives a GPU frame in 32-bit float only.
	flags.set(EffectFlag::GpuFloat, descriptor.rendersOnGpu && descriptor.depth == DeepestDepth::Float);
	return flags;
}

AEGRIP_NAMESPACE_END
