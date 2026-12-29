// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  SpaceStage.hpp
	@brief What an applied effect needs to draw a 3D scene: its particle emitters, and the kernel or the
	       engine that draws.

	Introduced in AEGrip 0.1.0. `Space` and the Space effects of both adapters stand on it. The scene kernel
	draws on the CPU and on the frame's GPU. An engine of the effect's own, such as the one
	`makeSceneKitEngine` makes, draws CPU frames. Renders of one applied effect share a stage, on several
	threads.
*/
#pragma once

#include <aegrip/ae/features/SimulationBake.hpp>
#include <aegrip/core/ParticleEmitter.hpp>
#include <aegrip/core/Scene.hpp>
#include <aegrip/core/SceneEngine.hpp>
#include <aegrip/core/Services.hpp>
#include <aegrip/gpu/KernelScene.hpp>

#include <cstddef>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! Makes the scene engine of one applied effect. An empty function, and one that gives null, leave the scene
    kernel. */
using SceneEngineMaker = std::function<std::unique_ptr<SceneEngine>()>;

/*! One frame. The images hold premultiplied 32-bit float RGBA, y up. */
struct SpaceFrame {
	SceneSnapshot scene;
	/*! The layer. Its region of definition is the whole layer. An image that is not connected draws none. */
	KernelImage source;
	/*! The camera's picture fills the target's region of definition, and the source stands in it where it
	    is without a camera. */
	KernelImage target;
	RectI window;
	/*! Whether the source is drawn as a plane. */
	bool drawsLayer{true};
	double seconds{0};
	/*! The signature of the engine's simulation (`SceneRenderRequest::simulation`). */
	std::string simulation;
	/*! The backend for a CPU frame. `None` is the CPU backend. */
	GpuApi cpuAccelerator{GpuApi::None};
	ThreadingService* threading{nullptr};
	std::function<bool()> abort;
};

/*! The stage. */
class SpaceStage {
public:
	/*! Appends the particles of a frame, in world space. */
	using Particles = std::function<Error(const SceneSnapshot& scene, std::vector<ParticleSprite>& out)>;

	SpaceStage() = default;
	/*! An engine with a simulation keeps its steps in the bake, when there is one. */
	explicit SpaceStage(std::unique_ptr<SceneEngine> engine, std::shared_ptr<SimulationBake> bake = nullptr);

	/*! Draws the layer and the particles. */
	Error render(SpaceFrame frame, const Particles& particles = {}, LogService* log = nullptr) const;

	/*! The emitter at an index, made on first use. An emitter's particles follow from its setup and the
	    time alone, so frames render in any order. */
	ParticleEmitter& emitter(std::size_t index = 0);
	/*! The engine that draws in place of the scene kernel, or null. */
	SceneEngine* engine() const noexcept { return engine_.get(); }

	/*! Whether the plug-in holds the scene kernel for a GPU. The log gets the reason for a no. The answer
	    does not depend on the machine: it decides a flag that the resource of the built plug-in repeats. */
	static bool runsOn(GpuApi api, LogService* log);

private:
	Error renderWithEngine(const SpaceFrame& frame, std::vector<ParticleSprite> particles) const;
	// The engine uses the bake until it ends.
	std::shared_ptr<SimulationBake> bake_;
	std::unique_ptr<SceneEngine> engine_;
	std::mutex emittersMutex_;
	std::map<std::size_t, std::unique_ptr<ParticleEmitter>> emitters_;
};

AEGRIP_NAMESPACE_END
