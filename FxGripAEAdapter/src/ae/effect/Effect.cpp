// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/Effect.hpp>

#include <aegrip/ae/effect/EffectFeature.hpp>

#include <algorithm>
#include <optional>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

Error Effect::preRender(PreRender& pre) const
{
	pre.request(kInput, pre.requested());
	pre.resultFrom(kInput);
	return Error::none();
}

Error Effect::render(const RenderFrame& frame) const
{
	return frame.copy(kInput);
}

std::shared_ptr<const EffectDeclaration> EffectDeclaration::make(std::unique_ptr<Effect> effect, std::vector<Error>& problems)
{
	std::shared_ptr<EffectDeclaration> declaration(new EffectDeclaration);
	declaration->effect_ = std::move(effect);
	EffectDescriptor& descriptor = declaration->descriptor_;
	declaration->effect_->setup(descriptor);
	std::vector<std::shared_ptr<EffectFeature>>& features = descriptor.features;
	std::stable_sort(features.begin(), features.end(), [](const auto& a, const auto& b) { return a->priority() < b->priority(); });
	// A feature adds no other one, so the list stands still.
	const std::vector<std::shared_ptr<EffectFeature>> fixed = features;
	for (const std::shared_ptr<EffectFeature>& feature : fixed) {
		feature->setup(descriptor);
	}
	features = fixed;

	ParamDeclarations params;
	declaration->effect_->declareParams(params);
	params.framework_ = true;
	for (const std::shared_ptr<EffectFeature>& feature : features) {
		feature->declareParams(params);
	}
	if (descriptor.state) {
		params.arbitrary<InstanceState>(kInstanceState.id, "State").defaultValue(*descriptor.state).valueInOldProjects(InstanceState{}).notAnimated().hidden();
	}
	for (const std::shared_ptr<EffectFeature>& feature : features) {
		feature->paramsDeclared(params);
	}

	problems = checkDescriptor(descriptor);
	declaration->params_ = ParamTable::build(std::move(params), problems);
	return problems.empty() ? declaration : nullptr;
}

template <typename Hook>
Error EffectDeclaration::eachFeature(const Hook& hook) const
{
	for (const std::shared_ptr<EffectFeature>& feature : descriptor_.features) {
		if (Error error = hook(std::as_const(*feature))) {
			return error;
		}
	}
	return Error::none();
}

Error EffectDeclaration::sequenceCreated(Instance& instance) const
{
	const Error failed = eachFeature([&](const EffectFeature& feature) { return feature.sequenceCreated(instance); });
	return failed ? failed : effect_->sequenceCreated(instance);
}

Error EffectDeclaration::sequenceRestored(Instance& instance) const
{
	const Error failed = eachFeature([&](const EffectFeature& feature) { return feature.sequenceRestored(instance); });
	return failed ? failed : effect_->sequenceRestored(instance);
}

void EffectDeclaration::sequenceDestroyed(const Instance& instance) const
{
	effect_->sequenceDestroyed(instance);
	for (auto feature = descriptor_.features.rbegin(); feature != descriptor_.features.rend(); ++feature) {
		std::as_const(**feature).sequenceDestroyed(instance);
	}
}

void EffectDeclaration::sequenceRenamed(const std::string& from, const Instance& instance) const
{
	for (const std::shared_ptr<EffectFeature>& feature : descriptor_.features) {
		std::as_const(*feature).sequenceRenamed(from, instance);
	}
	effect_->sequenceRenamed(from, instance);
}

Error EffectDeclaration::paramChanged(ParamChange& change) const
{
	const Error failed = eachFeature([&](const EffectFeature& feature) { return feature.paramChanged(change); });
	return failed ? failed : effect_->paramChanged(change);
}

Error EffectDeclaration::controlWrites(ParameterId id, ParamWriter& params) const
{
	return eachFeature([&](const EffectFeature& feature) { return feature.controlWrites(id, params); });
}

Error EffectDeclaration::updateParamsUI(ParamAppearance& params, const Instance& instance) const
{
	const Error failed = effect_->updateParamsUI(params, instance);
	return failed ? failed : eachFeature([&](const EffectFeature& feature) { return feature.updateParamsUI(params, instance); });
}

Error EffectDeclaration::preRender(PreRender& pre) const
{
	Error failed = eachFeature([&](const EffectFeature& feature) { return feature.prepare(pre); });
	failed = failed ? failed : effect_->preRender(pre);
	if (failed) {
		return failed;
	}
	pre.requireResult();
	return eachFeature([&](const EffectFeature& feature) { return feature.preRender(pre); });
}

Error EffectDeclaration::render(const RenderFrame& frame) const
{
	const Error failed = effect_->render(frame);
	return failed ? failed : eachFeature([&](const EffectFeature& feature) {
		const std::optional<WatermarkConfiguration> mark = feature.watermark(frame.snapshot());
		return mark ? frame.draw(Watermark(*mark)) : Error::none();
	});
}

void EffectDeclaration::tearDown() const
{
	for (auto feature = descriptor_.features.rbegin(); feature != descriptor_.features.rend(); ++feature) {
		(*feature)->teardown();
	}
	effect_->teardown();
}

EffectFlags EffectDeclaration::flags() const noexcept
{
	EffectFacts facts;
	facts.hasCollapsedTopic = std::any_of(params_.specs().begin(), params_.specs().end(), [](const ParamSpec& spec) { return spec.collapsed; });
	facts.hasCustomControl = std::any_of(params_.specs().begin(), params_.specs().end(), [](const ParamSpec& spec) { return spec.hasControl(); });
	return deriveFlags(descriptor_, facts);
}

AEGRIP_NAMESPACE_END
