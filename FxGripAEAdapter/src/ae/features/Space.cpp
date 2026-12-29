// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/Space.hpp>

#include <aegrip/ae/features/CompositionScene.hpp>
#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/gpu/AlphaConversion.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

using Form = SceneParameter::Form;

/*! The request that asks for a layer's extent and no pixels counts from here. */
constexpr int kFirstProbe = 1'000'000;

/*! The disk IDs. A group takes one for its start and one for its end. */
std::map<std::string, ParameterId, std::less<>> numbered(const std::vector<SceneParameter>& list, ParameterId first)
{
	std::map<std::string, ParameterId, std::less<>> ids;
	for (const SceneParameter& each : list) {
		ids.emplace(each.key, first);
		first += each.form == Form::Group ? 2 : 1;
	}
	return ids;
}

std::vector<VisibilityRule> rulesOf(const std::vector<SceneParameter>& list, const std::map<std::string, ParameterId, std::less<>>& ids)
{
	std::vector<VisibilityRule> rules;
	for (const SceneParameter& each : list) {
		if (!each.visibleWhen.empty()) {
			rules.push_back({ids.at(each.key), each.visibleWhen, {}});
		}
	}
	return rules;
}

void declareOne(ParamDeclarations& params, ParameterId id, const SceneParameter& each)
{
	switch (each.form) {
	case Form::Toggle:
		params.checkbox(id, each.label).defaultValue(each.value != 0).key(each.key).needs(Capability::CompositionScene);
		return;
	case Form::Number:
		params.floatSlider(id, each.label).range(each.minimum, each.maximum).slider(each.shownMinimum, each.shownMaximum).precision(each.shownMinimum > 0 && each.shownMinimum < 0.01 ? 4 : 2).defaultValue(each.value).key(each.key);
		return;
	case Form::Angle:
		params.angle(id, each.label).defaultValue(each.value).key(each.key);
		return;
	case Form::Color:
		params.color(id, each.label).defaultValue(RGB{each.value, each.value, each.value}).key(each.key);
		return;
	case Form::Menu: {
		std::vector<PopupEntry> entries;
		for (const auto& [key, label] : kSceneLightKinds) {
			entries.push_back({std::string(key), std::string(label)});
		}
		params.popup(id, each.label, std::move(entries)).key(each.key);
		return;
	}
	case Form::Group:
		return;
	}
}

}  // namespace

Space::Space(SpaceOptions options) : options_(std::move(options)), list_(sceneParameters(options_.lightCount)), ids_(numbered(list_, options_.firstId)), visibility_(rulesOf(list_, ids_)) {}

ParameterId Space::parameterCount(unsigned lightCount)
{
	ParameterId count = 0;
	for (const SceneParameter& each : sceneParameters(lightCount)) {
		count += each.form == Form::Group ? 2 : 1;
	}
	return count;
}

void Space::declare(ParamDeclarations& params)
{
	for (std::size_t i = 0; i < list_.size(); ++i) {
		const ParameterId id = ids_.at(list_[i].key);
		if (list_[i].form != Form::Group) {
			declareOne(params, id, list_[i]);
			continue;
		}
		params.topic(id, id + 1, list_[i].label, [&] {
			for (; i + 1 < list_.size() && list_[i + 1].form != Form::Group; ++i) {
				declareOne(params, ids_.at(list_[i + 1].key), list_[i + 1]);
			}
		}, true);
	}
}

void Space::setup(EffectDescriptor& descriptor)
{
	visibility_.setup(descriptor);
	descriptor.readsOtherTimes = true;
	descriptor.readsCamera = true;
	descriptor.readsLights = true;
	descriptor.mixesDependencies = true;
#if defined(__APPLE__)
	constexpr GpuApi api = GpuApi::Metal;
#else
	constexpr GpuApi api = GpuApi::Cuda;
#endif
	descriptor.rendersOnGpu = descriptor.rendersOnGpu && !options_.engine && SpaceStage::runsOn(api, &systemLog());
}

SceneSource Space::sourceOf(PreRender& pre) const
{
	SceneSource source;
	source.has = [this](const std::string& name) { return ids_.count(name) != 0; };
	source.read = [this, &pre](const std::string& name, Time time, Value& out) {
		const ParameterId id = ids_.find(name)->second;
		const RenderInfo& info = pre.info();
		// The frame before and after, counted from the exact time of this one.
		const std::int64_t beside = std::llround(time - info.time.frames(info.frameRate));
		out = beside == 0 ? pre.valueOf(id).value : pre.valueAt(id, framesFrom(info.time, info.frameRate, beside)).value;
		if (name.ends_with("Kind")) {
			// Adobe counts the entries of a menu from 1.
			out = Value(out.toInt() - 1);
		} else if (name == sceneParameterKey("roll")) {
			// Adobe counts an angle clockwise.
			out = Value(-out.toDouble());
		}
		return Error::none();
	};
	return source;
}

std::shared_ptr<SpaceStage> Space::stage(const std::string& instanceId) const
{
	return stages_.of(instanceId, [&] { return std::make_shared<SpaceStage>(options_.engine ? options_.engine() : nullptr, options_.bakes == nullptr ? nullptr : options_.bakes->bake(instanceId)); });
}

Error Space::request(PreRender& pre, std::optional<LayerRequest> source) const
{
	const RenderInfo& info = pre.info();
	Prepared prepared;
	if (Error error = captureScene(sourceOf(pre), info.time.frames(info.frameRate), info.frameRate.value(), prepared.scene)) {
		return error;
	}
	if (pre.value(CheckboxParam{ids_.find(kSceneCompositionKey)->second})) {
		useComposition(pre, prepared.scene);
	}
	const Bytes bytes = prepared.scene.encode();
	pre.dependsOn([&bytes](ByteWriter& writer) { writer.bytes(bytes); });
	pre.setResult(pre.requested().intersect(info.layerRect()), info.layerRect());
	if (source) {
		// A camera can show any part of the layer in any part of the output.
		prepared.source = pre.request({kFirstProbe + source->number}, {}).largest;
		pre.request(*source, prepared.source);
	}
	pre.keep(std::move(prepared));
	return Error::none();
}

Error Space::render(const RenderFrame& frame, std::optional<LayerRequest> source, const SpaceStage::Particles& particles) const
{
	const RenderInfo& info = frame.info();
	const Prepared& prepared = frame.kept<Prepared>();
	const AlphaPass alpha{false, &frame.threading(), [&frame] { return frame.aborted(); }};
	const KernelImage output = frame.output().forKernel(info.layerHeight, info);
	SpaceFrame space;
	space.scene = prepared.scene;
	space.drawsLayer = options_.drawsLayer;
	space.window = frame.area().toRectI(info.layerHeight);
	space.seconds = info.time.seconds();
	space.simulation = options_.simulation ? options_.simulation(frame.snapshot()) : std::string();
	space.threading = alpha.threading;
	space.abort = alpha.abort;
	const auto covers = [&](KernelImage& image, const PixelRect& whole) { (image.isGpu() ? image.gpu.desc : image.cpu.desc).regionOfDefinition = whole.toRectI(info.layerHeight); };
	if (source) {
		if (Error error = premultipliedImage(frame.kernelImage(*source), alpha, space.source)) {
			return error;
		}
		covers(space.source, prepared.source);
	}
	if (Error error = makePremultipliedImage(output, space.window, space.target)) {
		return error;
	}
	covers(space.target, info.layerRect());
	const KernelImage target = space.target;
	const RectI window = space.window;
	if (Error error = stage(frame)->render(std::move(space), particles, &systemLog())) {
		return error;
	}
	return writePremultiplied(target, output, window, alpha);
}

AEGRIP_NAMESPACE_END
