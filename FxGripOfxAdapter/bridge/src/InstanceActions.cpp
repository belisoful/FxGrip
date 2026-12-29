// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <InstanceActions.hpp>

#include "../../src/ofx/effect/EffectInstance.hpp"

#include <ofxgrip/ofx/effect/InstanceStateCodec.hpp>
#include <ofxgrip/ofx/effect/RenderWatermark.hpp>

#include <array>
#include <cmath>
#include <utility>

OFXGRIP_NAMESPACE_BEGIN

ParamAccess& InstanceActions::paramAccess(ImageEffect& effect)
{
	return *effect.instance().access;
}

void InstanceActions::addToSnapshot(ImageEffect& effect, RenderSnapshotBuilder& builder)
{
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->buildSnapshot(effect, builder);
	}
}

Error InstanceActions::create(ImageEffect& effect)
{
	ImageEffect::Instance& self = effect.instance();
	struct Rollback {
		ImageEffect& effect;
		std::size_t created{0};
		~Rollback()
		{
			while (created > 0) {
				effect.instance_->components[--created]->destroyed(effect);
			}
		}
	} rollback{effect};
	for (const std::unique_ptr<Component>& component : self.components) {
		if (Error e = component->created(effect); e && !e.isCancellation()) {
			return e;
		}
		++rollback.created;
	}
	if (Error e = effect.created(); e && !e.isCancellation()) {
		return e;
	}
	rollback.created = 0;
	if (Error e = flush(effect)) {
		self.host.log().warning("The instance state was not saved: " + e.describe());
	}
	return Error::none();
}

void InstanceActions::destroy(ImageEffect& effect) noexcept
{
	effect.destroyed();
	auto& components = effect.instance_->components;
	for (auto it = components.rbegin(); it != components.rend(); ++it) {
		(*it)->destroyed(effect);
	}
}

Error InstanceActions::flush(ImageEffect& effect)
{
	// The state is committed whatever fails.
	Error e;
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		const Error failed = component->flush(effect);
		e = e ? e : failed;
	}
	const Error saved = effect.host().state().commit();
	return e ? e : saved;
}

Error InstanceActions::changed(ImageEffect& effect, const InstanceChangedArgs& change)
{
	const HostInstance::PhaseScope scope(Phase::InstanceChanged);
	const auto& components = effect.instance().components;
	Error e;
	const auto step = [&](const auto& ofComponent, const auto& ofEffect) {
		for (const std::unique_ptr<Component>& component : components) {
			if (!e) {
				e = ofComponent(*component);
			}
		}
		if (!e) {
			e = ofEffect();
		}
	};
	step([&](Component& c) { return c.changesBegan(effect); }, [&] { return effect.changesBegan(); });
	step([&](Component& c) { return c.changed(effect, change); }, [&] { return effect.changed(change); });
	step([&](Component& c) { return c.changesEnded(effect); }, [&] { return effect.changesEnded(); });
	const Error saved = flush(effect);
	return e ? e : saved;
}

Error InstanceActions::sync(ImageEffect& effect)
{
	const HostInstance::PhaseScope scope(Phase::SyncPrivateData);
	Error e;
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		const Error failed = component->syncPrivateData(effect);
		e = e ? e : failed;
	}
	const Error failed = effect.syncPrivateData();
	e = e ? e : failed;
	effect.params().repeatOutsideWrites();
	const Error saved = effect.host().state().commit();
	return e ? e : saved;
}

std::string InstanceActions::stateText(ImageEffect& effect)
{
	if (const Error e = flush(effect)) {
		effect.host().log().warning("The instance state is not complete: " + e.describe());
	}
	PersistenceService& state = effect.host().state();
	std::map<std::string, Bytes> blobs;
	for (const std::string& key : state.keys()) {
		if (Bytes blob; state.load(key, blob).ok()) {
			blobs[key] = std::move(blob);
		}
	}
	return blobs.empty() ? std::string() : encodeInstanceState(blobs);
}

std::optional<RectD> InstanceActions::regionOfDefinition(ImageEffect& effect, const RegionArgs& args, const RenderSnapshot& snapshot)
{
	const HostInstance::PhaseScope scope(Phase::Geometry);
	std::optional<RectD> answer = effect.regionOfDefinition(args, snapshot);
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->regionOfDefinition(effect, args, snapshot, answer);
	}
	return answer;
}

std::optional<ClipRegions> InstanceActions::regionsOfInterest(ImageEffect& effect, const RegionArgs& args, const RenderSnapshot& snapshot)
{
	const HostInstance::PhaseScope scope(Phase::Geometry);
	std::optional<ClipRegions> answer = effect.regionsOfInterest(args, snapshot);
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->regionsOfInterest(effect, args, snapshot, answer);
	}
	return answer;
}

std::optional<ClipFrames> InstanceActions::framesNeeded(ImageEffect& effect, Time time, const RenderSnapshot& snapshot)
{
	const HostInstance::PhaseScope scope(Phase::Geometry);
	std::optional<ClipFrames> answer = effect.framesNeeded(time, snapshot);
	if (const std::optional<Time> source = snapshot.info().sourceTime; !answer && source) {
		// The host's default is the output time, which a retimer does not read.
		answer = ClipFrames{{kClipSource, {{std::floor(*source), std::ceil(*source)}}}};
	}
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->framesNeeded(effect, time, snapshot, answer);
	}
	return answer;
}

std::optional<Identical> InstanceActions::identity(ImageEffect& effect, const IsIdentityArgs& args, const RenderSnapshot& snapshot)
{
	const HostInstance::PhaseScope scope(Phase::Geometry);
	std::optional<Identical> answer = effect.identity(args, snapshot);
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->identity(effect, args, snapshot, answer);
	}
	if (answer && !answer->time) {
		// A retimer that passes its source through shows the frame the host names.
		answer->time = snapshot.info().sourceTime.value_or(args.time);
	}
	return answer;
}

std::optional<ClipPreferences> InstanceActions::clipPreferences(ImageEffect& effect)
{
	const HostInstance::PhaseScope scope(Phase::ClipPreferences);
	std::optional<ClipPreferences> answer = effect.clipPreferences();
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		component->clipPreferences(effect, answer);
	}
	if (effect.instance().frameVarying) {
		if (!answer) {
			answer.emplace();
		}
		answer->frameVarying = true;
	}
	return answer;
}

ClipFrames InstanceActions::framesRead(ImageEffect& effect, const RenderSnapshot& snapshot)
{
	const HostInstance::PhaseScope scope(Phase::Render);
	HostInstance& host = effect.host();
	const EffectLock::Hold lock = host.effectLock().holdForRender();
	std::array<float, 4> written{};
	std::array<float, 4> blank{};
	const auto image = [](const std::string& clip, std::array<float, 4>& pixel) {
		FrameImage one;
		one.clip = clip;
		one.view.data = reinterpret_cast<std::uint8_t*>(pixel.data());
		one.view.desc.bounds = one.view.desc.regionOfDefinition = {0, 0, 1, 1};
		one.view.desc.depth = BitDepth::Float;
		one.view.desc.components = Components::RGBA;
		one.view.rowBytes = sizeof(pixel);
		return one;
	};
	ClipFrames frames;
	FrameImages images;
	images.read = &frames;
	images.output = image(kClipOutput, written);
	for (const std::string& clip : effect.instance().clipNames) {
		images.inputs.push_back(image(clip, blank));
	}
	RenderArgs args;
	args.time = snapshot.info().time;
	args.renderScale = snapshot.info().renderScale;
	args.renderWindow = {0, 0, 1, 1};
	args.draft = snapshot.info().draft;
	RenderFrame frame(snapshot, args, host.threading(), host.feedback());
	images.fill(frame, effect.instance().clipNames, host.log());
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		if (component->rendering(effect, frame)) {
			break;
		}
	}
	if (const Error e = effect.render(frame)) {
		host.logOnce("The render that finds the frames failed, so it may miss some: " + e.describe());
	}
	return frames;
}

Error InstanceActions::render(ImageEffect& effect, const RenderSnapshot& snapshot, const RenderArgs& args, FrameImages& images)
{
	const HostInstance::PhaseScope scope(Phase::Render);
	HostInstance& host = effect.host();
	const EffectLock::Hold lock = host.effectLock().holdForRender();
	const auto& components = effect.instance().components;

	RenderFrame frame(snapshot, args, host.threading(), host.feedback());
	images.fill(frame, effect.instance().clipNames, host.log());
	if (host.firstRenderOn(args.gpu)) {
		host.log().info("First render on " + std::string(args.gpu == GpuApi::None ? "the CPU" : toString(args.gpu)));
	}
	for (const std::unique_ptr<Component>& component : components) {
		if (Error e = component->rendering(effect, frame)) {
			return e;
		}
	}
	if (Error e = effect.render(frame)) {
		return e;
	}
	for (const std::unique_ptr<Component>& component : components) {
		if (Error e = component->rendered(effect, frame)) {
			return e;
		}
	}
	for (const std::unique_ptr<Component>& component : components) {
		if (const std::optional<WatermarkConfiguration> mark = component->watermark(effect, snapshot)) {
			if (Error e = applyRenderWatermark(frame, *mark)) {
				return e;
			}
		}
	}
	return Error::none();
}

std::unique_ptr<OverlayControl> InstanceActions::createOverlay(ImageEffect& effect, OverlayParameters& parameters)
{
	std::unique_ptr<OverlayControl> control = effect.createOverlay(parameters);
	for (const std::unique_ptr<Component>& component : effect.instance().components) {
		if (!control) {
			control = component->createOverlay(effect, parameters);
		}
	}
	return control;
}

OFXGRIP_NAMESPACE_END
