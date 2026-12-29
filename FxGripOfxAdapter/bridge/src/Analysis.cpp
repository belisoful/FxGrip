// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Analysis.cpp
	@brief `Analysis` of OfxGrip over FxPlug's analysis.
	@discussion Records load, save and answer as in OfxGrip. `run` reads frames while it is called, and FxPlug
	delivers frames after the call. The first `run` of a change starts FxPlug's analysis and returns as an
	aborted pass. The change runs again when the frames come, and its `run` then gets them.
*/
#include <ofxgrip/ofx/features/Analysis.hpp>

#include "../../src/ofx/features/StoredFrames.hpp"

#include <ofxgrip/ofx/effect/ImageEffect.hpp>

#include <cmath>
#include <mutex>
#include <optional>
#include <utility>

OFXGRIP_NAMESPACE_BEGIN

namespace {

/*! Held while records are read or changed, and never across a call of the effect or the host's parameters.
    FxPlug can ask for the plug-in state while an analysis runs. */
std::mutex& recordsMutex()
{
	static std::mutex mutex;
	return mutex;
}

class CalledPass final : public AnalysisPass {
public:
	explicit CalledPass(Analysis::AnalyzeFrame analyze) : analyze_(std::move(analyze)) {}
	Error analyze(const ImageView& frame, Time time, long frameIndex, Bytes& record, bool& store) override { return analyze_ ? analyze_(frame, time, frameIndex, record, store) : Error::none(); }

private:
	Analysis::AnalyzeFrame analyze_;
};

long frameIndexOf(Time time) noexcept
{
	return static_cast<long>(std::floor(time + 1e-9));
}

}  // namespace

Error Analysis::created(ImageEffect& effect)
{
	const LoadedFrames loaded = loadStoredFrames(effect.host(), kPersistenceKey, "analysis", "analysis", data_);
	loadedFromDocument_ = loaded.found;
	dirtyOverride_ = dirtyOverride_ || loaded.fresh;
	const double rate = effect.host().time().frameRate();
	if (!loadedFromDocument_ && rate > 0.0) {
		data_.frameDuration = 1.0 / rate;
	}
	return Error::none();
}

Error Analysis::flush(ImageEffect& effect)
{
	Bytes encoded;
	{
		const std::lock_guard<std::mutex> lock(recordsMutex());
		if (!data_.dirty() && !dirtyOverride_) {
			return Error::none();
		}
		encoded = data_.encode();
		data_.clearDirty();
		dirtyOverride_ = false;
	}
	const Error error = effect.host().state().store(kPersistenceKey, std::move(encoded));
	if (error) {
		const std::lock_guard<std::mutex> lock(recordsMutex());
		dirtyOverride_ = true;
	}
	return error;
}

std::optional<Bytes> Analysis::recordAt(Time time) const
{
	const std::lock_guard<std::mutex> lock(recordsMutex());
	return data_.latestAtOrBefore(frameIndexOf(time));
}

AnalysisResult Analysis::run(ImageEffect& effect, const AnalysisRequest& request, AnalyzeFrame analyze)
{
	CalledPass pass(std::move(analyze));
	return run(effect, request, pass);
}

AnalysisResult Analysis::run(ImageEffect& effect, const AnalysisRequest& request, AnalysisPass& pass)
{
	AnalysisResult result;
	HostInstance& host = effect.host();
	bridge::EffectHost& plugin = *host.suites().host;
	if (plugin.clip(request.clip) == nullptr) {
		result.error = Error::make(ErrorCode::NotFound, "No such clip").with("clip", request.clip);
		return result;
	}
	bridge::AnalysisFrames* frames = plugin.analysisFrames();
	if (frames == nullptr) {
		result.error = plugin.startAnalysis(request.clip, request.first, request.last, request.backward);
		if (result.error) {
			host.log().error(result.error.describe());
		} else {
			result.aborted = true;
			host.log().info("FxPlug analyzes " + request.clip + ", and the change runs again with its frames");
		}
		return result;
	}
	if (!frames->serves(request.clip)) {
		result.error = Error::make(ErrorCode::Unsupported, "FxPlug analyzes one clip for a change").with("clip", request.clip);
		host.log().error(result.error.describe());
		return result;
	}
	{
		const std::lock_guard<std::mutex> lock(recordsMutex());
		startNewFiles(data_, !request.clearFirst);
	}
	const double step = request.step > 0.0 ? request.step : 1.0;
	std::optional<Time> first;
	ImageView view;
	Time time = 0;
	while (frames->next(view, time)) {
		if (!first) {
			first = time;
			pass.began(time);
		}
		const double steps = std::abs(time - *first) / step;
		if (std::abs(steps - std::round(steps)) > 1e-3) {
			continue;
		}
		const long frameIndex = frameIndexOf(time);
		Bytes record;
		bool store = false;
		if (Error e = pass.analyze(view, time, frameIndex, record, store)) {
			result.error = e.with("time", std::to_string(time));
			break;
		}
		++result.framesAnalyzed;
		if (store) {
			const std::lock_guard<std::mutex> lock(recordsMutex());
			data_.set(frameIndex, std::move(record));
			++result.framesStored;
		}
	}
	result.aborted = frames->aborted();
	if (!first && !result.aborted) {
		result.error = Error::make(ErrorCode::Value, "The analysis range is empty");
	}
	if (first) {
		if (Error e = pass.ended(); e && !result.error) {
			result.error = std::move(e);
		}
	}
	const std::lock_guard<std::mutex> lock(recordsMutex());
	markDirty();
	return result;
}

OFXGRIP_NAMESPACE_END
