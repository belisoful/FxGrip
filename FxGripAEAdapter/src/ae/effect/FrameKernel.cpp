// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/FrameKernel.hpp>

#include <aegrip/core/KernelValues.hpp>
#include <aegrip/core/Transform2D.hpp>
#include <aegrip/gpu/AlphaConversion.hpp>

#include <string>

AEGRIP_NAMESPACE_BEGIN

namespace {

[[noreturn]] void misuse(std::string why)
{
	throw AEGripException(Error::make(ErrorCode::Render, "The effect failed.", std::move(why)));
}

template <typename Bindings>
void requireValues(const Bindings& bindings, const KernelValueMap& values)
{
	for (const auto& binding : bindings) {
		if (values.count(binding.id) == 0) {
			misuse("the kernel gets no value for " + binding.key);
		}
	}
}

/*! A copy of a picture in the form a kernel's texture takes. */
KernelImage pictureImage(const ImageBuffer& picture)
{
	ImageDesc desc = picture.desc();
	const std::size_t components = componentCount(desc.components);
	const bool alphaOnly = desc.components == Components::Alpha;
	desc.components = Components::RGBA;
	desc.depth = BitDepth::Float;
	desc.channelOrder = ChannelOrder::RGBA;
	auto pixels = std::make_shared<ImageBuffer>(desc);
	const ImageView from = picture.view();
	for (int y = desc.bounds.y1; y < desc.bounds.y2; ++y) {
		for (int x = desc.bounds.x1; x < desc.bounds.x2; ++x) {
			const auto channel = [&](std::size_t c) { return readComponent(from.pixel(x, y), from.desc.depth, channelIndex(from.desc.channelOrder, c)); };
			for (std::size_t c = 0; c < 4; ++c) {
				const float value = alphaOnly ? (c == 3 ? readComponent(from.pixel(x, y), from.desc.depth, 0) : 0.0f) : c < components ? channel(c) : 1.0f;
				writeComponent(pixels->view().pixel(x, y), BitDepth::Float, c, value);
			}
		}
	}
	KernelImage image;
	image.connected = true;
	image.cpu = pixels->view();
	image.owner = std::move(pixels);
	image.colorManaged = false;
	return image;
}

/*! From a pixel of the frame to the pixel of a placed image that shows there. */
Transform2D placed(const KernelRun::Placement& placement, const ImageDesc& image, const RenderInfo& info)
{
	const RectI& bounds = image.bounds;
	const Point2D scale{placement.scale * info.downsample.x / image.renderScale.x, placement.scale * info.downsample.y / image.renderScale.y};
	if (!(scale.x > 0) || !(scale.y > 0)) {
		// Every pixel reads one point outside the image.
		return Transform2D{{0, 0, static_cast<double>(bounds.x1 - bounds.width()), 0, 0, static_cast<double>(bounds.y1 - bounds.height()), 0, 0, 1}};
	}
	const Point2D middle{(bounds.x1 + bounds.x2) / 2.0, (bounds.y1 + bounds.y2) / 2.0};
	const Point2D center{placement.center.x, info.layerHeight - placement.center.y};
	return Transform2D::translation(middle) * Transform2D::scaling({1 / scale.x, 1 / scale.y}) * Transform2D::translation({-center.x, -center.y});
}

}  // namespace

FrameKernel::FrameKernel(const EmbeddedKernel& kernel, KernelAlpha alpha) : builds_(kernel), alpha_(alpha)
{
	if (Error error = KernelMetadata::scan(builds_.record().slangSource, metadata_)) {
		throw AEGripException(error.with("kernel", builds_.record().name));
	}
}

Error FrameKernel::run(const RenderFrame& frame, std::initializer_list<Input> inputs, std::initializer_list<LayerRequest> sources) const
{
	return run(frame, KernelRun{.inputs = inputs, .sources = sources});
}

Error FrameKernel::run(const RenderFrame& frame, const KernelRun& given) const
{
	const KernelBuild* build = builds_.find(frame.output().host().api);
	if (build == nullptr) {
		return Error::make(ErrorCode::MissingHostFeature, "The effect cannot render on this device.", "the kernel has no build for the frame's API").with("kernel", builds_.record().name);
	}
	const RenderInfo& info = frame.info();
	const auto bindingOf = [this](std::string_view key) -> const KernelBinding& {
		const KernelBinding* binding = metadata_.bindingForKey(key);
		if (binding == nullptr) {
			misuse("the kernel has no key " + std::string(key));
		}
		return *binding;
	};
	KernelValueMap values;
	for (const Input& input : given.inputs) {
		const KernelBinding& binding = bindingOf(input.first);
		Value value = input.second;
		// Adobe counts y down, and a kernel counts it up.
		if (const Point2D* point = value.tryAs<Point2D>(); point != nullptr && binding.pixelUnits) {
			value = Value(Point2D{point->x, info.layerHeight - point->y});
		}
		values[binding.id] = std::move(value);
	}
	requireValues(build->plan.members, values);
	requireValues(build->plan.constants, values);

	const double scale = info.downsample.x;
	KernelDispatch dispatch;
	dispatch.layout = &build->layout;
	dispatch.implementation = build->implementation;
	dispatch.plan = &build->plan;
	dispatch.cacheKey = "aegrip." + builds_.record().name;
	dispatch.uniforms = packKernelUniforms(build->layout, build->plan, values, scale, {1, 1});  // The host scales points itself.
	dispatch.constants = packKernelConstants(build->plan, values, scale);
	frame.bind(dispatch, {});
	for (const LayerRequest source : given.sources) {
		dispatch.sources.push_back(frame.kernelImage(source));
	}
	dispatch.frames.resize(metadata_.frames.size());
	for (const auto& [key, layer] : given.layers) {
		if (const int place = metadata_.frameIndexForKey(key); place >= 0) {
			dispatch.frames[static_cast<std::size_t>(place)] = frame.kernelImage(layer);
		} else {
			dispatch.keyedImages[bindingOf(key).id] = frame.kernelImage(layer);
		}
	}
	const AlphaPass pass{.rowsAscend = dispatch.rowsAscend, .threading = dispatch.threading, .abort = dispatch.abort};
	const KernelImage output = dispatch.destination;
	if (alpha_ == KernelAlpha::Premultiplied) {
		std::vector<KernelImage*> images;
		for (KernelImage& image : dispatch.sources) {
			images.push_back(&image);
		}
		for (KernelImage& image : dispatch.frames) {
			images.push_back(&image);
		}
		for (auto& [id, image] : dispatch.keyedImages) {
			images.push_back(&image);
		}
		for (KernelImage* image : images) {
			const KernelImage straight = *image;
			if (Error error = premultipliedImage(straight, pass, *image)) {
				return error;
			}
		}
		if (Error error = makePremultipliedImage(output, dispatch.window, dispatch.destination)) {
			return error;
		}
	}
	// A picture keeps its numbers, so it comes after the conversion.
	for (const auto& [key, picture] : given.pictures) {
		if (picture != nullptr) {
			const KernelBinding& binding = bindingOf(key);
			KernelImage& image = dispatch.keyedImages[binding.id] = pictureImage(*picture);
			if (binding.type == ParameterType::Curves && !dispatch.rowsAscend) {
				// A curve's row is its number, and row 0 of Adobe's textures is the top one.
				image.cpu = mirroredRows(image.cpu);
			}
		}
	}
	for (const KernelRun::Placement& placement : given.placements) {
		const ParameterId id = bindingOf(placement.key).id;
		if (const auto found = dispatch.keyedImages.find(id); found != dispatch.keyedImages.end() && found->second.connected) {
			dispatch.placements[id] = placed(placement, found->second.desc(), info);
		}
	}
	if (Error error = KernelEngine::shared().run(dispatch)) {
		return error;
	}
	return alpha_ == KernelAlpha::Premultiplied ? writePremultiplied(dispatch.destination, output, dispatch.window, pass) : Error::none();
}

AEGRIP_NAMESPACE_END
