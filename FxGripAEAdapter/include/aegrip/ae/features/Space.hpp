// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Space.hpp
	@brief The feature for an effect in 3D: a camera and lights, the layer as a plane, and particles.

	Introduced in AEGrip 0.1.0. The effect places the scene's parameters among its own, and hands its two
	render hooks over:

		void setup(EffectDescriptor& d) override { space_ = &d.add<Space>(SpaceOptions{.firstId = 100, .lightCount = 2}); }
		void declareParams(ParamDeclarations& params) override { space_->declare(params); }
		Error preRender(PreRender& pre) const override { return space_->request(pre, kInput); }
		Error render(const RenderFrame& frame) const override
		{
			return space_->render(frame, kInput, [&](const SceneSnapshot&, std::vector<ParticleSprite>& out) {
				space_->stage(frame)->emitter().appendSpritesAt(fountain(), frame.info().time.seconds(), Float4x4::identity(), out);
				return Error::none();
			});
		}

	With `d.rendersOnGpu` the scene draws on the GPU too, unless the options name an engine.
	`SceneReading` lists the parameters. In After Effects the composition's camera and lights take their place
	until the user turns that off (`CompositionScene`). The output is the layer's own rectangle.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/ae/effect/RenderFrame.hpp>
#include <aegrip/ae/features/PerInstance.hpp>
#include <aegrip/ae/features/SceneReading.hpp>
#include <aegrip/ae/features/SimulationBake.hpp>
#include <aegrip/ae/features/SpaceStage.hpp>
#include <aegrip/ae/features/Visibility.hpp>

#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! What a `Space` is made with. */
struct SpaceOptions {
	/*! The parameters take `Space::parameterCount` disk IDs from here. */
	ParameterId firstId{kParameterIdNone};
	/*! At most `kMaximumSceneLightParameters`. Another number moves no parameter's ID. */
	unsigned lightCount{1};
	/*! Whether the source is drawn as a plane. */
	bool drawsLayer{true};
	/*! Makes an engine that draws in place of the scene kernel. The effect then renders on the CPU. */
	SceneEngineMaker engine;
	/*! Keeps the steps of the engine's simulation. The effect adds it itself. */
	const PhysicsBake* bakes{nullptr};
	/*! Names the simulation of a frame: what its steps follow from beyond the time, such as a gravity slider.
	    Another name drops the kept steps. Without the function every frame belongs to one simulation. */
	std::function<std::string(const RenderSnapshot& snapshot)> simulation;
};

/*! The feature. */
class Space final : public EffectFeature {
public:
	explicit Space(SpaceOptions options);

	/*! The number of disk IDs the parameters take. */
	static ParameterId parameterCount(unsigned lightCount);
	/*! Declares the parameters. The effect calls it once, in `declareParams`. */
	void declare(ParamDeclarations& params);

	int priority() const noexcept override { return Visibility::kPriority; }
	void setup(EffectDescriptor& descriptor) override;
	void paramsDeclared(ParamDeclarations& params) override { visibility_.paramsDeclared(params); }
	void teardown() override { stages_.clear(); }
	Error updateParamsUI(ParamAppearance& params, const Instance& instance) const override { return visibility_.updateParamsUI(params, instance); }
	Error sequenceCreated(Instance& instance) const override { return started(instance); }
	Error sequenceRestored(Instance& instance) const override { return started(instance); }
	void sequenceDestroyed(const Instance& instance) const override { stages_.ended(instance.id()); }
	void sequenceRenamed(const std::string& from, const Instance& instance) const override { stages_.renamed(from, instance.id()); }

	/*! Requests all of a layer, states the output, and reads the scene for the render. Without a layer the
	    scene has its particles alone. */
	Error request(PreRender& pre, std::optional<LayerRequest> source) const;
	/*! Draws the scene that `request` read. */
	Error render(const RenderFrame& frame, std::optional<LayerRequest> source, const SpaceStage::Particles& particles = {}) const;
	/*! The scene that `request` read. */
	static const SceneSnapshot& scene(const RenderSnapshot& snapshot) { return snapshot.kept<Prepared>().scene; }
	/*! What belongs to the applied effect of a render. */
	std::shared_ptr<SpaceStage> stage(const RenderFrame& frame) const { return stage(frame.snapshot().instanceId()); }
	std::shared_ptr<SpaceStage> stage(const std::string& instanceId) const;

private:
	struct Prepared {
		SceneSnapshot scene;
		PixelRect source;
	};
	Error started(const Instance& instance) const
	{
		stages_.started(instance.id());
		return Error::none();
	}
	SceneSource sourceOf(PreRender& pre) const;

	SpaceOptions options_;
	std::vector<SceneParameter> list_;
	std::map<std::string, ParameterId, std::less<>> ids_;
	Visibility visibility_;
	mutable PerInstance<SpaceStage> stages_;
};

AEGRIP_NAMESPACE_END
