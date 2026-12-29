// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/effect/PreRender.hpp>

#include <aegrip/ae/effect/Effect.hpp>

#include <algorithm>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! A mistake in the effect's code. The bridge's catch boundary reports it. */
[[noreturn]] void misuse(std::string why)
{
	throw AEGripException(Error::make(ErrorCode::Render, "The effect failed.", std::move(why)));
}

}  // namespace

PreRender::PreRender(const EffectDeclaration& declaration, const Instance& instance, const RenderInfo& info, PreRenderHost& host)
: declaration_(declaration), host_(host), snapshot_(std::make_shared<RenderSnapshot>())
{
	snapshot_->info_ = info;
	snapshot_->params_ = &declaration.params();
	snapshot_->instanceId_ = instance.id();
	snapshot_->sequenceType_ = instance.type();
	snapshot_->sequence_ = instance.share();
}

Result<std::shared_ptr<const RenderSnapshot>> PreRender::run(const EffectDeclaration& declaration, const Instance& instance, const RenderInfo& info, PreRenderHost& host)
{
	PreRender pre(declaration, instance, info, host);
	if (declaration.descriptor().mixesDependencies && instance.type() != nullptr) {
		// The host then takes a new render for a change only when the key changes. The identifier stays out,
		// so a duplicate finds the same frames.
		if (Error error = host.mixDependency(instance.type()->flatten(instance.share().get()))) {
			return error;
		}
	}
	if (Error error = pre.readAll()) {
		return error;
	}
	if (Error error = declaration.preRender(pre)) {
		return error;
	}
	return std::shared_ptr<const RenderSnapshot>(std::move(pre.snapshot_));
}

Error PreRender::readAll()
{
	for (const ParamSpec& spec : declaration_.params().specs()) {
		if (spec.type == ParamType::Path) {
			Result<PathData> path = spec.isOfferedBy(profile()) ? host_.readPath(spec, declaration_.params().indexOf(spec.id), info().time) : PathData{};
			if (!path.ok()) {
				return Error(path.error()).with("parameter", spec.name);
			}
			snapshot_->paths_[spec.id] = std::move(path.value());
		}
		if (!spec.hasValue()) {
			continue;
		}
		try {
			snapshot_->values_[spec.id] = read(spec.id, info().time);
		} catch (const AEGripException& failure) {
			return failure.error();
		}
	}
	return Error::none();
}

ParamValue PreRender::read(ParameterId id, HostTime time)
{
	const ParamSpec* spec = declaration_.params().find(id);
	if (spec == nullptr) {
		misuse("the parameter " + std::to_string(id) + " is not declared");
	}
	requireOtherTimes(time);
	const Point2D layerSize{static_cast<double>(info().layerWidth), static_cast<double>(info().layerHeight)};
	if (!spec->isOfferedBy(profile())) {
		return spec->initialValue(layerSize);
	}
	ParamValue out;
	if (Error error = host_.read(*spec, declaration_.params().indexOf(id), time, out)) {
		throw AEGripException(error.with("parameter", spec->name));
	}
	if (spec->type == ParamType::Arbitrary) {
		return out.arbitrary != nullptr ? out : spec->initialValue(layerSize);
	}
	Result<Value> accepted = spec->acceptStored(out.value);
	if (!accepted.ok()) {
		throw AEGripException(accepted.error());
	}
	out.value = std::move(accepted.value());
	return out;
}

Error PreRender::replaceValue(ParameterId id, ParamValue value)
{
	const ParamSpec* spec = declaration_.params().find(id);
	if (spec == nullptr || !spec->hasValue()) {
		misuse("the parameter " + std::to_string(id) + " is not declared or has no value");
	}
	if (spec->type != ParamType::Arbitrary) {
		Result<Value> accepted = spec->accept(value.value);
		if (!accepted.ok()) {
			return accepted.error();
		}
		value.value = std::move(accepted.value());
	}
	snapshot_->values_[id] = std::move(value);
	return Error::none();
}

std::optional<CompositionCamera> PreRender::camera(HostTime time)
{
	if (!declaration_.descriptor().readsCamera) {
		misuse("the effect reads the composition's camera, and its descriptor does not state readsCamera");
	}
	return profile().supports(Capability::CompositionScene) ? host_.camera(time) : std::nullopt;
}

std::vector<CompositionLight> PreRender::lights(HostTime time)
{
	if (!declaration_.descriptor().readsLights) {
		misuse("the effect reads the composition's lights, and its descriptor does not state readsLights");
	}
	return profile().supports(Capability::CompositionScene) ? host_.lights(time) : std::vector<CompositionLight>{};
}

std::optional<RGB> PreRender::background()
{
	const std::optional<RGB> color = profile().supports(Capability::CompositionScene) ? host_.background() : std::nullopt;
	dependsOn([&color](ByteWriter& writer) {
		const RGB value = color.value_or(RGB{});
		writer.u8(color.has_value() ? 1 : 0);
		writer.f64(value.r);
		writer.f64(value.g);
		writer.f64(value.b);
	});
	return color;
}

std::optional<ClipInfo> PreRender::clip()
{
	if (!declaration_.descriptor().readsClip) {
		misuse("the effect reads its clip, and its descriptor does not state readsClip");
	}
	return host_.clip();
}

void PreRender::requireResult() const
{
	if (!hasResult_) {
		misuse("preRender stated no output. Call resultFrom or setResult");
	}
}

void PreRender::requireOtherTimes(HostTime time) const
{
	// The host caches a frame by what it knows the frame reads, so an undeclared read gives stale frames.
	if (time != info().time && !declaration_.descriptor().readsOtherTimes) {
		misuse("the effect reads another time, and its descriptor does not state readsOtherTimes");
	}
}

LayerExtent PreRender::checkOut(LayerRequest name, ParameterId layer, const PixelRect& area, HostTime time)
{
	if (name.number < 1) {
		misuse("a layer request has a number below 1");
	}
	if (snapshot_->layer(name) != nullptr) {
		misuse("the layer request " + std::to_string(name.number) + " is made twice");
	}
	requireOtherTimes(time);
	int index = 0;
	if (layer != kParameterIdRoot) {
		index = declaration_.params().indexOf(layer);
		if (index < 0) {
			misuse("the layer parameter " + std::to_string(layer) + " is not declared");
		}
	}
	LayerCheckout checkout{name, layer, time, area, {}};
	Result<LayerExtent> answer = host_.checkOut(checkout, index);
	if (!answer.ok()) {
		throw AEGripException(answer.error());
	}
	checkout.extent = answer.value();
	snapshot_->layers_.push_back(checkout);
	return checkout.extent;
}

void PreRender::resultFrom(LayerRequest name, double grownBy)
{
	const LayerCheckout* checkout = snapshot_->layer(name);
	if (checkout == nullptr) {
		misuse("resultFrom names a layer that is not requested");
	}
	setResult(checkout->extent.available.grownBy(grownBy), checkout->extent.largest.grownBy(grownBy));
}

void PreRender::setResult(const PixelRect& result, const PixelRect& largest)
{
	snapshot_->result_ = result.intersect(requested());
	if (!largest.contains(snapshot_->result_)) {
		misuse("the largest output does not contain the output of this request");
	}
	snapshot_->largest_ = largest;
	hasResult_ = true;
}

void PreRender::mix(const Bytes& bytes)
{
	if (!declaration_.descriptor().mixesDependencies) {
		misuse("the effect uses dependsOn, and its descriptor does not state mixesDependencies");
	}
	if (Error error = host_.mixDependency(bytes)) {
		throw AEGripException(std::move(error));
	}
}

AEGRIP_NAMESPACE_END
