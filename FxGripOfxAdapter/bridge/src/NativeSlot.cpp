// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/bridge/NativeSlot.hpp>

#include "../../src/ofx/effect/EffectInstance.hpp"

#include <InstanceActions.hpp>
#include <ofxgrip/ofx/features/Analysis.hpp>
#include <ofxgrip/ofx/effect/KernelBackends.hpp>

#include <algorithm>
#include <array>
#include <utility>

OFXGRIP_NAMESPACE_BEGIN

NativeSlot::Live::~Live()
{
	const HostInstance::PhaseScope scope(Phase::Destroy);
	InstanceActions::destroy(*effect_);
	// The components may use the members of the effect's class.
	effect_->instance_->components.clear();
}

NativeSlot::NativeSlot(EffectVersion version, std::string bundlePath, std::shared_ptr<std::recursive_mutex> renderLock)
: registration_(std::move(version.registration)), make_(std::move(version.make)), bundlePath_(std::move(bundlePath)), renderLock_(std::move(renderLock))
{
}

NativeSlot::~NativeSlot() = default;

LogService& NativeSlot::log()
{
	std::call_once(logged_, [this] { logger_ = std::make_unique<FileLogger>(registration_.identifier); });
	return *logger_;
}

const NativeSlot::Description& NativeSlot::description()
{
	std::call_once(describedOnce_, [this] {
		description_.error = bridge::guarded(log(), "Describing the effect", [this] {
			describe();
			return Error::none();
		});
	});
	return description_;
}

std::unique_ptr<ImageEffect> NativeSlot::made(const EffectMaker& maker) const
{
	std::unique_ptr<ImageEffect> effect = maker();
	if (!effect) {
		throw OfxGripException(Error::make(ErrorCode::Memory, "The effect object was not made").with("effect", registration_.identifier));
	}
	return effect;
}

namespace {

/*! FxPlug has one plug-in for an effect, so it runs in the first of these it supports. */
constexpr std::array kContextOrder{EffectKind::Filter, EffectKind::General, EffectKind::Transition, EffectKind::Retimer, EffectKind::Paint, EffectKind::Generator};

void require(const Error& e)
{
	if (e) {
		throw OfxGripException(e);
	}
}

}  // namespace

void NativeSlot::describe()
{
	registerKernelBackends();
	if (registration_.onLoad) {
		registration_.onLoad(profile_, log());
	}
	const EffectMaker& maker = registration_.describer ? registration_.describer : make_;
	EffectDescriptor& effect = description_.effect;
	effect.bundlePath = bundlePath_;
	effect.log = &log();
	bridge::analysisDeclared() = false;
	made(maker)->describe(effect);
	const auto invalid = [&](const char* message) { return OfxGripException(Error::make(ErrorCode::InvalidManifest, message).with("effect", registration_.identifier)); };
	if (effect.label.empty() || effect.contexts.empty() || effect.depths.empty()) {
		throw invalid("An effect needs a label, a context, and a pixel depth");
	}
	if (std::find(effect.depths.begin(), effect.depths.end(), BitDepth::Float) == effect.depths.end()) {
		throw invalid("FxPlug frames are float, and the effect does not take that depth");
	}
	description_.context = *std::find_first_of(kContextOrder.begin(), kContextOrder.end(), effect.contexts.begin(), effect.contexts.end());

	for (const EffectKind kind : effect.contexts) {
		ContextDescriptor check(kind, profile_, ids_, bundlePath_, DescribePurpose::Check);
		made(maker)->describeInContext(check);
		require(check.finish());
		withdrawUnserved(check.takeComponents());
	}
	ContextDescriptor context(description_.context, profile_, ids_, bundlePath_, DescribePurpose::Host);
	made(maker)->describeInContext(context);
	require(context.finish());
	description_.clips = context.clips();
	description_.params = std::make_shared<const std::deque<ParamDeclaration>>(context.params().declarations());
	description_.analyzes = bridge::analysisDeclared() || std::any_of(context.components().begin(), context.components().end(), [](const auto& component) { return dynamic_cast<const Analysis*>(component.get()) != nullptr; });
	context.prepareForHost();
	require(bridge::planParameters(context, effect, description_.plan));
	description_.generator = description_.context == EffectKind::Generator || description_.clips.empty();
	for (const std::string& omission : description_.plan.omissions) {
		log().warning("Left out: " + omission);
	}
}

/*! Takes back Metal when a component's part of a render does not run on it. The frames are then in the
    memory both processors share, and the effect renders on the CPU. */
void NativeSlot::withdrawUnserved(const std::vector<std::unique_ptr<Component>>& components)
{
	EffectDescriptor& effect = description_.effect;
	if (effect.metalRender && !std::all_of(components.begin(), components.end(), [](const auto& component) { return component->rendersOn(GpuApi::Metal); })) {
		effect.metalRender = false;
		log().info("A component does not run on Metal, so the effect renders on the CPU");
	}
}

Error NativeSlot::bind(ImageEffect& effect, const std::shared_ptr<bridge::EffectHost>& host)
{
	const Description& told = description();
	if (told.error) {
		return told.error;
	}
	effect.instance_ = std::make_unique<ImageEffect::Instance>(Suites{host}, profile_, registration_.identifier, log(), host.get());
	ImageEffect::Instance& self = *effect.instance_;
	self.host.effectLock().configure(told.effect.threadSafety, renderLock_);
	self.context = told.context;
	self.host.setEffectLabel(told.effect.label);
	self.bundlePath = bundlePath_;
	self.colourManagement = told.effect.colourManagement;
	self.depths = told.effect.depths;
	self.temporalAccess = told.effect.temporalAccess;
	self.frameVarying = told.effect.frameVarying;

	ContextDescriptor context(self.context, profile_, ids_, bundlePath_);
	context.setDescribed(told.params);
	effect.describeInContext(context);
	if (Error e = context.finish()) {
		return e;
	}
	if (told.clips != context.clips() || *told.params != context.params().declarations()) {
		return Error::make(ErrorCode::InvalidManifest, "The instance declares other clips or parameters than the description").with("context", std::string(toString(self.context)));
	}
	self.clips = context.clips();
	self.clipNames = context.clipNames();
	self.components = context.takeComponents();
	std::stable_sort(self.components.begin(), self.components.end(), [](const auto& a, const auto& b) { return a->priority() < b->priority(); });
	if (Error e = self.host.bindParameterSet()) {
		return e;
	}
	self.host.bindContextParameter(self.context);
	self.host.bindClips(self.clipNames);
	self.host.bindState();
	self.params = std::make_unique<ParamSet>(self.host, context.params().declarations());
	self.access = std::make_unique<ParamAccess>(*self.params);
	return Error::none();
}

Error NativeSlot::create(std::shared_ptr<bridge::EffectHost> host, std::unique_ptr<Live>& out)
{
	return bridge::guarded(log(), "Creating the instance", [&]() -> Error {
		const HostInstance::PhaseScope scope(Phase::CreateInstance);
		std::unique_ptr<ImageEffect> effect = made(make_);
		if (Error e = bind(*effect, host)) {
			return e;
		}
		if (Error e = InstanceActions::create(*effect)) {
			effect->instance_->components.clear();
			return e;
		}
		if (const Error status = effect->creationStatus(); status && !status.isCancellation()) {
			log().warning("The instance reports: " + status.describe());
		}
		out = std::make_unique<Live>(std::move(effect));
		return Error::none();
	});
}

OFXGRIP_NAMESPACE_END
