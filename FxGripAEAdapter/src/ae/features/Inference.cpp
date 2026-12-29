// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/Inference.hpp>

#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/gpu/AlphaConversion.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! The request that asks for a layer's extent and no pixels counts from here. */
constexpr int kFirstProbe = 1'000'000;

/*! What `preRender` keeps for `GeneratedClips::file`. */
struct ShownClip {
	std::filesystem::path file;
};

/*! The keyed data in a user's change. */
class ChangedState final : public PersistenceService {
public:
	explicit ChangedState(ParamChange& change) : change_(change), state_(change.value(kInstanceState)) {}
	Error store(std::string_view key, const Bytes& data) override
	{
		state_.entries.insert_or_assign(std::string(key), data);
		return commit();
	}
	Error load(std::string_view key, Bytes& out) override
	{
		const Bytes* found = state_.find(key);
		if (found == nullptr) {
			return Error::make(ErrorCode::NotFound, "The effect stores nothing under this key").with("key", std::string(key));
		}
		out = *found;
		return Error::none();
	}
	Error remove(std::string_view key) override
	{
		const auto found = state_.entries.find(key);
		if (found == state_.entries.end()) {
			return Error::none();
		}
		state_.entries.erase(found);
		return commit();
	}
	std::vector<std::string> keys() override
	{
		std::vector<std::string> names;
		for (const auto& [key, bytes] : state_.entries) {
			names.push_back(key);
		}
		return names;
	}
	Error commit() override { return change_.set(kInstanceState, state_); }

private:
	ParamChange& change_;
	InstanceState state_;
};

std::filesystem::path storedIn(const InstanceState& state)
{
	const Bytes* found = state.find(InferenceClip::kStateKey);
	return found == nullptr ? std::filesystem::path() : InferenceClip::decoded(*found);
}

}  // namespace

Inference::Inference(std::shared_ptr<PathService> paths, InferenceSettings settings) : paths_(std::move(paths)), settings_(settings) {}

void Inference::dependsOn(PreRender& pre, const InferenceBackend& backend)
{
	pre.dependsOn([ready = backend.isReady()](ByteWriter& writer) { writer.u8(ready ? 1 : 0); });
}

LayerExtent Inference::request(PreRender& pre, LayerRequest name, const InferenceBackend& backend)
{
	dependsOn(pre, backend);
	const LayerExtent extent = pre.request({kFirstProbe + name.number}, {});
	const LayerExtent whole = pre.request(name, extent.largest);
	pre.resultFrom(name);
	return whole;
}

std::shared_ptr<InferencePass> Inference::pass(const std::string& instanceId) const
{
	return passes_.of(instanceId, [this] {
		auto pass = std::make_shared<InferencePass>();
		pass->setCacheEnabled(settings_.cachesFrames);
		pass->setDiskCacheLimit(settings_.diskCacheLimit);
		return pass;
	});
}

Error Inference::render(const RenderFrame& frame, InferenceFrame asked) const
{
	if (frame.isGpu()) {
		return Error::make(ErrorCode::Unsupported, "The effect failed.", "a model renders CPU frames");
	}
	if (asked.backend == nullptr) {
		return Error::make(ErrorCode::InvalidParameter, "The effect failed.", "the frame names no model");
	}
	const bool ready = asked.backend->isReady();
	if (asked.source && (!ready || frame.layer(*asked.source).empty())) {
		return frame.copy(*asked.source);
	}
	const RenderInfo& info = frame.info();
	const RectI window = frame.area().toRectI(info.layerHeight);
	const AlphaPass alpha{false, &frame.threading(), [&frame] { return frame.aborted(); }};
	const KernelImage output = frame.output().forKernel(info.layerHeight, info);
	KernelImage target;
	KernelImage source;
	if (Error error = makePremultipliedImage(output, window, target)) {
		return error;
	}
	if (ready) {
		if (asked.source) {
			if (Error error = premultipliedImage(frame.kernelImage(*asked.source), alpha, source)) {
				return error;
			}
		}
		InferencePass::Run run;
		run.backend = asked.backend;
		run.signature = InferencePass::signature(*asked.backend, info.downsample, asked.parameters) + InferencePass::inputsSignature(asked.inputs);
		run.source = source.cpu;
		run.parameters = std::move(asked.parameters);
		run.outputName = std::move(asked.outputName);
		run.build = [&](InferenceRequest& request) {
			request.inputs = std::move(asked.inputs);
			return asked.source ? InferencePass::copying(source.cpu, asked.inputName)(request) : Error::none();
		};
		const InferencePass::Target place{info.time.frames(info.frameRate), target.cpu, frame.snapshot().largestResult().toRectI(info.layerHeight), window, alpha.abort};
		if (Error error = pass(frame.snapshot().instanceId())->render(place, std::move(run), systemLog(), *paths_)) {
			return error;
		}
	}
	return writePremultiplied(target, output, window, alpha);
}

// ---- a whole clip --------------------------------------------------------------------------------------------

void GeneratedClips::setup(EffectDescriptor& descriptor)
{
	descriptor.mixesDependencies = true;
	if (!descriptor.state) {
		descriptor.state.emplace();
	}
}

std::shared_ptr<InferenceClip> GeneratedClips::clip(const std::string& instanceId) const
{
	return clips_.of(instanceId, [&] {
		return std::make_shared<InferenceClip>([observer = observer_, instanceId](InferenceClipState state) {
			if (observer) {
				observer(instanceId, state);
			}
		});
	});
}

Error GeneratedClips::save(ParamChange& change) const
{
	const std::shared_ptr<InferenceClip> own = clip(change.instance().id());
	ChangedState state(change);
	own->follow(InferenceClip::storedIn(state));
	return own->save(state);
}

Error GeneratedClips::begin(ParamChange& change, const std::shared_ptr<InferenceBackend>& backend, const std::function<InferenceRequest()>& request, std::string outputName) const
{
	clip(change.instance().id())->begin(backend, request, std::move(outputName));
	return save(change);
}

Error GeneratedClips::cancel(ParamChange& change) const
{
	clip(change.instance().id())->cancel();
	return save(change);
}

Error GeneratedClips::reset(ParamChange& change) const
{
	clip(change.instance().id())->reset();
	return save(change);
}

Error GeneratedClips::preRender(PreRender& pre) const
{
	const RenderSnapshot& snapshot = pre.snapshot();
	ShownClip shown{clip(snapshot.instanceId())->pathOver(storedIn(pre.value(kInstanceState)))};
	pre.dependsOn([&shown](ByteWriter& writer) { writer.bytes(InferenceClip::encoded(shown.file)); });
	pre.keep(std::move(shown));
	return Error::none();
}

const std::filesystem::path& GeneratedClips::file(const RenderSnapshot& snapshot)
{
	return snapshot.kept<ShownClip>().file;
}

AEGRIP_NAMESPACE_END
