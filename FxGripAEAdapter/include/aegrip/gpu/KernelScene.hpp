// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  KernelScene.hpp
	@brief The kernel renderer of the Space scene: the layer plane and billboard particles on
	       every kernel backend.

	Introduced in AEGrip 0.1.0. `kernels/GripScene.slang` draws what `CpuSceneEngine` draws. The
	kernels library embeds its Metal, C++, SPIR-V, and CUDA builds. `prepareSceneRaster` places
	and sorts the sprites on the CPU, and the dispatch carries them in a 32-bit float texture, so
	the kernel contract stays constants and textures. Each pixel tests every sprite, so the cost
	grows with the product of the pixel and sprite counts.
*/
#pragma once

#include <aegrip/core/SceneEngine.hpp>
#include <aegrip/gpu/KernelEngine.hpp>

#include <functional>

AEGRIP_NAMESPACE_BEGIN

/*! The name of the scene kernel in a catalog and in a backend's program cache. */
inline constexpr const char* kSceneKernelName = "GripScene";

/*! The sprites a texture row column holds before the next column starts. */
inline constexpr int kSceneSpriteRows = 4096;

/*! One frame for the kernel renderer, with images in any form the kernel engine binds.
    Introduced in AEGrip 0.1.0. */
struct KernelSceneRequest {
	/*! Whether the GPU frames start at the bottom row. Clear for frames that start at the top row.
	    Introduced in AEGrip 0.1.0. */
	bool rowsAscend{true};
	SceneSnapshot scene;
	/*! The source layer. A disconnected image draws no layer. */
	KernelImage source;
	bool drawsLayer{true};
	std::vector<ParticleSprite> particles;
	KernelImage destination;
	/*! The destination pixels to write. Empty writes the destination's bounds. */
	RectI window;
	/*! The backend for a CPU destination. `None` is the CPU backend. */
	GpuApi accelerator{GpuApi::None};
	ThreadingService* threading{nullptr};
	std::function<bool()> abort;
};

/*! Whether the kernels library embeds a build of the scene kernel for an API. `None` is the
    CPU build. Introduced in AEGrip 0.1.0. */
bool hasSceneKernelBuild(GpuApi api) noexcept;
/*! The scene kernel's build for an API, or null. Introduced in AEGrip 0.1.0. */
const KernelImplementation* sceneKernelImplementation(GpuApi api) noexcept;

/*! Renders a frame with the scene kernel on the destination's backend. Fails with
    `ErrorCode::Value` when the camera has no projection for the destination, and
    `MissingHostFeature` when the kernel has no build for the backend. Introduced in AEGrip
    0.1.0. */
Error renderSceneKernel(const KernelSceneRequest& request);

/*! The kernel renderer as a scene engine over CPU images. Introduced in AEGrip 0.1.0. */
class KernelSceneEngine final : public SceneEngine {
public:
	explicit KernelSceneEngine(ThreadingService* threading = nullptr, GpuApi accelerator = GpuApi::None)
	    : threading_(threading), accelerator_(accelerator) {}
	std::string name() const override { return "Kernel"; }
	Error render(const SceneRenderRequest& request) override;

private:
	ThreadingService* threading_;
	GpuApi accelerator_;
};

AEGRIP_NAMESPACE_END
