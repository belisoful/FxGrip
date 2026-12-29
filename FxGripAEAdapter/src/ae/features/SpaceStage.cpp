// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/SpaceStage.hpp>

#include <string>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

RectI extentOf(const ImageDesc& desc) noexcept
{
	return desc.regionOfDefinition.empty() ? desc.bounds : desc.regionOfDefinition;
}

/*! Where a layer stands against the target. Its plane is one high, and an effect before this one can have
    made it larger than the target. */
Float4x4 placeIn(const ImageDesc& target, const ImageDesc& source) noexcept
{
	const RectI to = extentOf(target);
	const RectI from = extentOf(source);
	Float4x4 out;
	if (to == from || to.empty() || from.empty()) {
		return out;
	}
	const auto height = static_cast<float>(to.height());
	const float scale = static_cast<float>(from.height()) / height;
	const float aspect = target.pixelAspect > 0 ? static_cast<float>(target.pixelAspect) : 1.0f;
	out.columns[0].x = out.columns[1].y = out.columns[2].z = scale;
	out.columns[3] = {static_cast<float>(from.x1 + from.x2 - to.x1 - to.x2) * aspect / 2 / height, static_cast<float>(from.y1 + from.y2 - to.y1 - to.y2) / 2 / height, 0, 1};
	return out;
}

}  // namespace

SpaceStage::SpaceStage(std::unique_ptr<SceneEngine> engine, std::shared_ptr<SimulationBake> bake) : bake_(std::move(bake)), engine_(std::move(engine))
{
	if (engine_ != nullptr && bake_ != nullptr) {
		engine_->installSimulationStore(bake_->store());
	}
}

ParticleEmitter& SpaceStage::emitter(std::size_t index)
{
	const std::lock_guard lock(emittersMutex_);
	std::unique_ptr<ParticleEmitter>& slot = emitters_[index];
	if (slot == nullptr) {
		slot = std::make_unique<ParticleEmitter>();
	}
	return *slot;
}

bool SpaceStage::runsOn(GpuApi api, LogService* log)
{
	const bool runs = sceneKernelImplementation(api) != nullptr;
	if (!runs && log != nullptr) {
		const std::string name(toString(api));
		log->info("The plug-in holds no scene kernel for " + name + ", so the effect declares no " + name + " render");
	}
	return runs;
}

Error SpaceStage::renderWithEngine(const SpaceFrame& frame, std::vector<ParticleSprite> particles) const
{
	if (frame.target.isGpu()) {
		return Error::make(ErrorCode::Unsupported, "A scene engine draws CPU frames only");
	}
	SceneRenderRequest request;
	request.scene = frame.scene;
	request.particles = std::move(particles);
	request.drawsLayer = frame.drawsLayer;
	if (frame.source.connected && !frame.source.isGpu()) {
		request.source = frame.source.cpu;
	}
	request.destination = frame.target.cpu;
	request.time = frame.seconds;
	request.simulation = frame.simulation;
	return engine_->render(request);
}

Error SpaceStage::render(SpaceFrame frame, const Particles& particles, LogService* log) const
{
	std::vector<ParticleSprite> sprites;
	if (Error error = particles ? particles(frame.scene, sprites) : Error::none()) {
		return error;
	}
	if (frame.source.connected) {
		frame.scene.layerTransform = frame.scene.layerTransform * placeIn(frame.target.desc(), frame.source.desc());
	}
	if (engine_ != nullptr) {
		return renderWithEngine(frame, std::move(sprites));
	}
	KernelSceneRequest request;
	request.scene = std::move(frame.scene);
	request.source = std::move(frame.source);
	request.drawsLayer = frame.drawsLayer;
	request.particles = std::move(sprites);
	request.destination = std::move(frame.target);
	request.window = frame.window;
	// Adobe's GPU frames start at the top row.
	request.rowsAscend = !request.destination.isGpu();
	request.threading = frame.threading;
	request.abort = std::move(frame.abort);
	const KernelBackend* backend = request.destination.isGpu() || frame.cpuAccelerator == GpuApi::None ? nullptr : KernelEngine::shared().backend(frame.cpuAccelerator);
	if (backend != nullptr && backend->available() && hasSceneKernelBuild(frame.cpuAccelerator)) {
		request.accelerator = frame.cpuAccelerator;
		const Error error = renderSceneKernel(request);
		if (error.ok() || error.code() == ErrorCode::Cancelled || error.code() == ErrorCode::Value) {
			return error;
		}
		if (log != nullptr) {
			log->warning("The scene falls back to the CPU backend: " + error.describe());
		}
		request.accelerator = GpuApi::None;
	}
	return renderSceneKernel(request);
}

AEGRIP_NAMESPACE_END
