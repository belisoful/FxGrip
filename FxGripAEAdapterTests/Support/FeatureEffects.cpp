// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "FeatureEffects.hpp"

#include <aegrip/ae/bridge/EntryPoint.hpp>

#include <cmath>
#include <mutex>

using namespace aegrip;

namespace fixtures {

std::filesystem::path folder;
std::function<Error(ParamChange&, const EffectWindow&)> onWindow;
std::function<void(InstanceWindow&, const std::string&)> onPrepare;
AnalysisRequest analysis;
AnalysisResult analyzed;
int analysisEnds = 0;
std::shared_ptr<Model> model = std::make_shared<Model>();
std::atomic<int> simulated{0};

Error Model::run(const InferenceRequest& request, InferenceResult& result)
{
	++runs;
	if (gate.valid()) {
		gate.wait();
	}
	const auto image = request.inputs.find("image");
	if (image == request.inputs.end()) {
		result.outputs["video"] = InferenceItem(Value((folder / "made.mov").string()));
		return Error::none();
	}
	auto out = std::make_shared<ImageBuffer>(image->second.image->desc());
	const float strength = static_cast<float>(request.parameters.at("strength").toDouble());
	const RectI& bounds = out->desc().bounds;
	for (int y = bounds.y1; y < bounds.y2; ++y) {
		for (int x = bounds.x1; x < bounds.x2; ++x) {
			const auto* from = reinterpret_cast<const float*>(image->second.image->view().pixel(x, y));
			auto* to = reinterpret_cast<float*>(out->view().pixel(x, y));
			for (int i = 0; i < 4; ++i) {
				to[i] = i == 3 ? from[i] : from[i] * strength;
			}
		}
	}
	result.outputs["image"] = InferenceItem(InferenceImage(out));
	return Error::none();
}

namespace {

const EffectWindow* windowFeature = nullptr;
const InstanceTracker* trackerFeature = nullptr;
const GeneratedClips* clipFeature = nullptr;
const PhysicsBake* bakeFeature = nullptr;
std::mutex sceneLock;
SceneSnapshot sceneSeen;

class Folder final : public PathService {
public:
	std::filesystem::path cacheDirectory() override { return folder; }
	std::filesystem::path userSupportDirectory() override { return folder; }
	std::filesystem::path logDirectory() override { return folder; }
};

long frameOf(const RenderInfo& info)
{
	return std::lround(info.time.frames(info.frameRate));
}

Error fill(const RenderFrame& frame, float value)
{
	return frame.forEachPixel(Effect::kInput, [value](const PixelF& in, int, int) { return PixelF{value, value, value, in.a}; });
}

class Windowed final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Windowed";
		descriptor.matchName = "TEST Windowed";
		descriptor.category = "Tests";
		windowFeature = &descriptor.add<EffectWindow>([](InstanceWindow& window, const std::string& instance) {
			if (onPrepare) {
				onPrepare(window, instance);
			}
		});
		trackerFeature = &descriptor.add<InstanceTracker>();
	}
	void declareParams(ParamDeclarations& params) override { params.button(1, "Open"); }
	Error paramChanged(ParamChange& change) const override { return onWindow ? onWindow(change, *windowFeature) : Error::none(); }
	Error render(const RenderFrame& frame) const override { return frame.copy(kInput); }
};

/*! Stores the green of the first pixel. */
class Greens final : public AnalysisPass {
public:
	Error analyze(const ImageView& frame, Time, long, Bytes& record, bool& store) override
	{
		// 32-bit float BGRA.
		ByteWriter(record).f64(static_cast<double>(reinterpret_cast<const float*>(frame.data)[1]));
		store = true;
		return Error::none();
	}
	Error ended() override
	{
		++analysisEnds;
		return Error::none();
	}
};

class Analyzed final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Analyzed";
		descriptor.matchName = "TEST Analyzed";
		descriptor.category = "Tests";
		analysis_ = &descriptor.add<Analysis>(std::make_shared<Folder>());
	}
	void declareParams(ParamDeclarations& params) override { params.button(1, "Analyze"); }
	Error paramChanged(ParamChange& change) const override
	{
		Greens pass;
		analyzed = analysis_->run(change, analysis, pass);
		return analyzed.error;
	}
	Error preRender(PreRender& pre) const override
	{
		pre.keep(analysis_->records(pre.value(kInstanceState)));
		pre.request(kInput, pre.requested());
		pre.resultFrom(kInput);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		const auto& records = frame.kept<std::shared_ptr<const FrameData>>();
		const std::optional<Bytes> record = records == nullptr ? std::nullopt : records->at(frameOf(frame.info()));
		double value = 0;
		if (record) {
			ByteReader(*record).f64(value);
		}
		return fill(frame, static_cast<float>(value));
	}

private:
	const Analysis* analysis_{nullptr};
};

class Modelled final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Modelled";
		descriptor.matchName = "TEST Modelled";
		descriptor.category = "Tests";
		inference_ = &descriptor.add<Inference>(std::make_shared<Folder>());
		clipFeature = &descriptor.add<GeneratedClips>();
	}
	void declareParams(ParamDeclarations& params) override
	{
		strength_ = params.floatSlider(1, "Strength").range(0, 4).defaultValue(0.5);
		params.button(2, "Make a Clip");
	}
	Error paramChanged(ParamChange& change) const override
	{
		return change.changed() == 2 ? clipFeature->begin(change, model, [] { return InferenceRequest{}; }) : Error::none();
	}
	Error preRender(PreRender& pre) const override
	{
		Inference::request(pre, kInput, *model);
		return Error::none();
	}
	Error render(const RenderFrame& frame) const override
	{
		if (!GeneratedClips::file(frame.snapshot()).empty()) {
			return fill(frame, 1);
		}
		InferenceFrame asked;
		asked.backend = model;
		asked.source = kInput;
		asked.parameters = {{"strength", Value(frame.value(strength_))}};
		return inference_->render(frame, std::move(asked));
	}

private:
	const Inference* inference_{nullptr};
	FloatSliderParam strength_;
};

class Baked final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Baked";
		descriptor.matchName = "TEST Baked";
		descriptor.category = "Tests";
		bakeFeature = &descriptor.add<PhysicsBake>(std::make_shared<Folder>());
	}
	void declareParams(ParamDeclarations& params) override
	{
		pull_ = params.floatSlider(1, "Pull").range(0, 10).defaultValue(0.125);
		params.checkbox(2, "Save").notifies();
	}
	Error render(const RenderFrame& frame) const override
	{
		const double pull = frame.value(pull_);
		const std::string signature = "pull=" + std::to_string(pull);
		const long step = frameOf(frame.info());
		SimulationStore& store = bakeFeature->bake(frame.snapshot().instanceId())->store();
		store.invalidateIfSignatureChanged(signature);
		std::optional<BodyTransforms> bodies = store.transformsAt(step, signature);
		if (!bodies) {
			++simulated;
			bodies = BodyTransforms{{"body", Float4x4::translation({static_cast<float>(pull) * static_cast<float>(step), 0, 0})}};
			store.setTransforms(step, *bodies, signature);
		}
		return fill(frame, bodies->at("body").translationPart().x);
	}

private:
	FloatSliderParam pull_;
};

class Staged final : public Effect {
public:
	void setup(EffectDescriptor& descriptor) override
	{
		descriptor.name = "Staged";
		descriptor.matchName = "TEST Staged";
		descriptor.category = "Tests";
		descriptor.rendersOnGpu = true;
		SpaceOptions options;
		options.firstId = 100;
		options.lightCount = 2;
		space_ = &descriptor.add<Space>(options);
	}
	void declareParams(ParamDeclarations& params) override { space_->declare(params); }
	Error preRender(PreRender& pre) const override { return space_->request(pre, kInput); }
	Error render(const RenderFrame& frame) const override
	{
		{
			const std::lock_guard lock(sceneLock);
			sceneSeen = Space::scene(frame.snapshot());
		}
		return space_->render(frame, kInput);
	}

private:
	Space* space_{nullptr};
};

}  // namespace

const EffectWindow& windows()
{
	return *windowFeature;
}

std::vector<std::string> windowedEffects()
{
	return trackerFeature->instances();
}

const GeneratedClips& clips()
{
	return *clipFeature;
}

const PhysicsBake& bakes()
{
	return *bakeFeature;
}

SceneSnapshot lastScene()
{
	const std::lock_guard lock(sceneLock);
	return sceneSeen;
}

}  // namespace fixtures

using fixtures::Analyzed;
using fixtures::Baked;
using fixtures::Modelled;
using fixtures::Staged;
using fixtures::Windowed;

namespace windowed {
AEGRIP_EFFECT(Windowed)
}
namespace analyzed {
AEGRIP_EFFECT(Analyzed)
}
namespace modelled {
AEGRIP_EFFECT(Modelled)
}
namespace baked {
AEGRIP_EFFECT(Baked)
}
namespace staged {
AEGRIP_EFFECT(Staged)
}
