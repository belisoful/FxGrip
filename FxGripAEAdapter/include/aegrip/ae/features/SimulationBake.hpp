// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SimulationBake.hpp
	@brief The simulated steps of an applied effect, and the feature that saves them with the project.

	Introduced in AEGrip 0.1.0. A physics engine keeps the steps it simulates in a `SimulationStore` and plays
	them back. The feature gives each applied effect a store:

		void setup(EffectDescriptor& d) override { bakes_ = &d.add<PhysicsBake>(paths); }
		...
		SimulationStore& steps = bakes_->bake(frame.snapshot().instanceId())->store();
		steps.invalidateIfSignatureChanged(simulation);

	- The first render of an opened project reads the saved steps.
	- A render writes nothing into a project. The user's next change of a parameter that notifies saves the
	  steps that renders added.
	- The steps do not follow undo. They follow from the simulation's inputs, and a changed signature clears
	  them (`SimulationStore::invalidateIfSignatureChanged`). A scene engine does so itself.
	- The files of cleared steps stay in the cache folder, because the saved project, a duplicate, or undo can name
	  them. The first save of a session removes the files older than 90 days. The simulation makes such a step again.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/ae/features/PerInstance.hpp>
#include <aegrip/ae/features/StoredFrames.hpp>
#include <aegrip/core/FrameData.hpp>
#include <aegrip/core/SimulationStore.hpp>

#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The steps of one applied effect. Safe on several threads at once. */
class SimulationBake {
public:
	/*! The key of the steps in the effect's keyed data. */
	static constexpr std::string_view kStateKey = "aegrip.physicsBake";

	SimulationBake() : store_(data_) {}
	SimulationBake(const SimulationBake&) = delete;
	SimulationBake& operator=(const SimulationBake&) = delete;

	/*! The store a physics engine keeps its steps in. */
	SimulationStore& store() noexcept { return store_; }
	/*! The steps there are, without the signature. */
	std::vector<long> steps() const;
	/*! Whether the project had steps. */
	bool loadedFromDocument() const;

	/*! Reads the saved steps. Only the first call does, and a step that a render already added stays. Null
	    stands for none. */
	void load(const StoredFrames& frames, const Bytes* saved);
	/*! The bytes to save, or nothing when no step was added since the last ones. */
	std::optional<Bytes> unsaved(const StoredFrames& frames);
	/*! The host did not take the bytes, so the next `unsaved` gives the steps again. */
	void notSaved();

private:
	FrameData data_;
	FrameDataSimulationStore store_;
	mutable std::mutex loadMutex_;
	bool isLoaded_{false};
	bool loadedFromDocument_{false};
};

/*! The feature. */
class PhysicsBake final : public EffectFeature {
public:
	explicit PhysicsBake(std::shared_ptr<PathService> paths) : frames_(std::string(SimulationBake::kStateKey), std::move(paths), "physics") {}

	void setup(EffectDescriptor& descriptor) override;
	void teardown() override { bakes_.clear(); }
	Error sequenceCreated(Instance& instance) const override { return started(instance); }
	Error sequenceRestored(Instance& instance) const override { return started(instance); }
	void sequenceDestroyed(const Instance& instance) const override { bakes_.ended(instance.id()); }
	void sequenceRenamed(const std::string& from, const Instance& instance) const override { bakes_.renamed(from, instance.id()); }
	Error paramChanged(ParamChange& change) const override;
	Error prepare(PreRender& pre) const override;

	/*! The steps of an applied effect. */
	std::shared_ptr<SimulationBake> bake(const std::string& instanceId) const { return bakes_.of(instanceId); }

private:
	Error started(const Instance& instance) const
	{
		bakes_.started(instance.id());
		return Error::none();
	}
	StoredFrames frames_;
	mutable PerInstance<SimulationBake> bakes_;
};

AEGRIP_NAMESPACE_END
