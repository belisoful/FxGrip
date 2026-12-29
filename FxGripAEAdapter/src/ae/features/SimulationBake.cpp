// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/SimulationBake.hpp>

#include <chrono>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

constexpr std::chrono::hours kKeptFiles{24 * 90};

}  // namespace

std::vector<long> SimulationBake::steps() const
{
	std::vector<long> out = store_.locked([](const FrameData& data) { return data.frames(); });
	std::erase(out, FrameDataSimulationStore::kSignatureRecord);
	return out;
}

bool SimulationBake::loadedFromDocument() const
{
	const std::lock_guard lock(loadMutex_);
	return loadedFromDocument_;
}

void SimulationBake::load(const StoredFrames& frames, const Bytes* saved)
{
	const std::lock_guard lock(loadMutex_);
	if (std::exchange(isLoaded_, true) || saved == nullptr) {
		return;
	}
	const std::shared_ptr<const FrameData> found = frames.read(*saved);
	if (found == nullptr) {
		return;
	}
	loadedFromDocument_ = true;
	store_.locked([&](FrameData& data) {
		if (data.size() == 0) {
			data = *found;
			data.clearDirty();
		}
	});
}

void SimulationBake::notSaved()
{
	store_.locked([](FrameData& data) {
		// Any write marks the data as unsaved.
		if (std::optional<Bytes> signature = data.at(FrameDataSimulationStore::kSignatureRecord)) {
			data.set(FrameDataSimulationStore::kSignatureRecord, std::move(*signature));
		}
	});
}

std::optional<Bytes> SimulationBake::unsaved(const StoredFrames& frames)
{
	return store_.locked([&](FrameData& data) -> std::optional<Bytes> {
		if (!data.dirty()) {
			return std::nullopt;
		}
		data.clearDirty();
		static std::once_flag once;
		std::call_once(once, [&] { frames.removeOlderThan(kKeptFiles); });
		FrameData saved = frames.copy(data);
		return StoredFrames::encode(saved);
	});
}

void PhysicsBake::setup(EffectDescriptor& descriptor)
{
	if (!descriptor.state) {
		descriptor.state.emplace();
	}
}

Error PhysicsBake::paramChanged(ParamChange& change) const
{
	InstanceState state = change.value(kInstanceState);
	const std::shared_ptr<SimulationBake> own = bake(change.instance().id());
	own->load(frames_, state.find(SimulationBake::kStateKey));
	std::optional<Bytes> bytes = own->unsaved(frames_);
	if (!bytes) {
		return Error::none();
	}
	state.entries.insert_or_assign(std::string(SimulationBake::kStateKey), std::move(*bytes));
	Error error = change.set(kInstanceState, state);
	if (error) {
		own->notSaved();
	}
	return error;
}

Error PhysicsBake::prepare(PreRender& pre) const
{
	bake(pre.snapshot().instanceId())->load(frames_, pre.value(kInstanceState).find(SimulationBake::kStateKey));
	return Error::none();
}

AEGRIP_NAMESPACE_END
