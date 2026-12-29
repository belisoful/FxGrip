// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/gpu/AlphaConversion.hpp>

#include <aegrip/gpu/KernelBuilds.hpp>

#include <string>

AEGRIP_DECLARE_KERNEL(GripAlphaConvert);

AEGRIP_NAMESPACE_BEGIN

namespace {

// The identifiers of the kernel's metadata block.
constexpr ParameterId kMode = 1;
constexpr ParameterId kSwapRedBlue = 2;

const KernelBuilds& builds()
{
	static const auto* built = new KernelBuilds(AEGRIP_KERNEL(GripAlphaConvert));
	return *built;
}

GpuApi apiOf(const KernelImage& image) noexcept
{
	return image.isGpu() ? image.gpu.api : GpuApi::None;
}

/*! What the kernel does to a color. */
enum class Mode : int {
	Copy = 0,
	Multiply,
	Divide,
};

KernelBackend* backendOf(const KernelImage& image) noexcept
{
	KernelBackend* backend = KernelEngine::shared().backend(apiOf(image));
	return backend != nullptr && backend->available() && builds().find(apiOf(image)) != nullptr ? backend : nullptr;
}

Error noBackend(const KernelImage& image)
{
	return Error::make(ErrorCode::MissingHostFeature, "No alpha conversion runs on this device").with("api", std::string(toString(apiOf(image))));
}

bool isPremultipliedFloat(const ImageDesc& desc) noexcept
{
	return desc.premultiplication == Premultiplication::Premultiplied && desc.depth == BitDepth::Float && desc.components == Components::RGBA && desc.channelOrder == ChannelOrder::RGBA;
}

/*! A texture takes a GPU frame's channels in turn, and the kernel swaps them. The CPU backend knows the
    orders. */
KernelImage inTurn(KernelImage image) noexcept
{
	image.gpu.desc.channelOrder = image.isGpu() ? ChannelOrder::RGBA : image.gpu.desc.channelOrder;
	return image;
}

bool isBgraOnGpu(const KernelImage& image) noexcept
{
	return image.isGpu() && image.gpu.desc.channelOrder == ChannelOrder::BGRA;
}

Error convert(const KernelImage& source, const KernelImage& destination, const RectI& window, Mode mode, const AlphaPass& pass)
{
	for (const KernelImage* image : {&source, &destination}) {
		if (image->isGpu() && image->gpu.desc.channelOrder == ChannelOrder::ARGB) {
			return Error::make(ErrorCode::Format, "The alpha conversion reads GPU frames in RGBA and BGRA order");
		}
	}
	KernelBackend* backend = backendOf(destination);
	if (backend == nullptr) {
		return noBackend(destination);
	}
	const KernelBuild& build = *builds().find(apiOf(destination));
	const KernelValueMap values{{kMode, Value(static_cast<int>(mode))}, {kSwapRedBlue, Value(isBgraOnGpu(source) != isBgraOnGpu(destination) ? 1 : 0)}};
	KernelDispatch dispatch;
	dispatch.layout = &build.layout;
	dispatch.implementation = build.implementation;
	dispatch.plan = &build.plan;
	dispatch.cacheKey = "GripAlphaConvert";
	dispatch.uniforms = packKernelUniforms(build.layout, build.plan, values, 1.0);
	dispatch.constants = packKernelConstants(build.plan, values, 1.0);
	dispatch.window = window;
	dispatch.rowsAscend = pass.rowsAscend;
	dispatch.destination = inTurn(destination);
	dispatch.sources.push_back(inTurn(source));
	dispatch.threading = pass.threading;
	dispatch.abort = pass.abort;
	return backend->dispatch(dispatch);
}

}  // namespace

Error makePremultipliedImage(const KernelImage& like, const RectI& bounds, KernelImage& out)
{
	KernelBackend* backend = backendOf(like);
	if (backend == nullptr) {
		return noBackend(like);
	}
	if (Error error = backend->makeScratch(like, bounds, out)) {
		return error;
	}
	ImageDesc& desc = out.isGpu() ? out.gpu.desc : out.cpu.desc;
	desc.regionOfDefinition = like.desc().regionOfDefinition;
	desc.premultiplication = Premultiplication::Premultiplied;
	desc.channelOrder = ChannelOrder::RGBA;
	desc.pixelAspect = like.desc().pixelAspect;
	desc.field = like.desc().field;
	desc.renderScale = like.desc().renderScale;
	return Error::none();
}

Error premultipliedImage(const KernelImage& image, const AlphaPass& pass, KernelImage& out)
{
	if (!image.connected || isPremultipliedFloat(image.desc())) {
		out = image;
		return Error::none();
	}
	KernelImage made;
	if (Error error = makePremultipliedImage(image, image.bounds(), made)) {
		return error;
	}
	if (Error error = convert(image, made, made.bounds(), image.desc().premultiplication == Premultiplication::Unpremultiplied ? Mode::Multiply : Mode::Copy, pass)) {
		return error;
	}
	out = std::move(made);
	return Error::none();
}

Error writePremultiplied(const KernelImage& image, const KernelImage& frame, const RectI& window, const AlphaPass& pass)
{
	const RectI part = window.intersect(image.bounds()).intersect(frame.bounds());
	return part.empty() ? Error::none() : convert(image, frame, part, frame.desc().premultiplication == Premultiplication::Unpremultiplied ? Mode::Divide : Mode::Copy, pass);
}

Error copyFrame(const KernelImage& source, const KernelImage& frame, const RectI& window, const AlphaPass& pass)
{
	const RectI part = window.intersect(source.bounds()).intersect(frame.bounds());
	return part.empty() ? Error::none() : convert(source, frame, part, Mode::Copy, pass);
}

AEGRIP_NAMESPACE_END
