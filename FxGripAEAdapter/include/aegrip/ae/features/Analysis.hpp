// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Analysis.hpp
	@brief The feature that reads a layer frame by frame at a click, and keeps a record for each frame.

	Introduced in AEGrip 0.1.0.

		void setup(EffectDescriptor& d) override { analysis_ = &d.add<Analysis>(paths); }
		Error paramChanged(ParamChange& change) const override
		{
			BrightnessPass pass;
			return change.is(analyze_) ? analysis_->run(change, {}, pass).error : Error::none();
		}
		Error preRender(PreRender& pre) const override
		{
			pre.keep(analysis_->records(pre.value(kInstanceState)));
			...

	@discussion Adobe runs no analysis for an effect. The pass runs inside the user's click, and After Effects
	shows its progress window. The records are part of the effect's keyed data (`kInstanceState`), so they
	follow undo and copies, and a render that reads them renders again when they change. Premiere Pro gives an
	effect no frames outside a render, so a pass returns `Unsupported` there.
*/
#pragma once

#include <aegrip/ae/effect/EffectFeature.hpp>
#include <aegrip/ae/features/StoredFrames.hpp>

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

/*! What to analyze. Times are frames of the layer. */
struct AnalysisRequest {
	std::optional<Time> first;  /*!< Without one, the start of the layer. */
	std::optional<Time> last;   /*!< Without one, the last frame of the layer. */
	double step{1.0};
	bool backward{false};
	bool clearFirst{true};      /*!< Drop the stored records. */
	std::string title{"Analyzing"};  /*!< The progress window's. */
};

/*! What a pass did. */
struct AnalysisResult {
	long framesAnalyzed{0};
	long framesStored{0};
	bool aborted{false};  /*!< The user cancelled. The records so far are kept. */
	Error error;
};

/*! The work of a pass. */
class AnalysisPass {
public:
	virtual ~AnalysisPass() = default;
	/*! Runs before the first frame, with its time. */
	virtual void began(Time first) { (void)first; }
	/*! Analyzes a frame. Sets `store` to keep `record` for it. An error ends the pass. */
	virtual Error analyze(const ImageView& frame, Time time, long frameIndex, Bytes& record, bool& store) = 0;
	/*! Runs after the last frame, also after a cancel or an error. */
	virtual Error ended() { return Error::none(); }
};

/*! What a pass reads from. */
struct AnalysisInput {
	/*! The first and the last frame there is. */
	Time first{0};
	Time last{0};
	/*! Lends the frame at a time in frames. */
	std::function<Error(Time time, const InputUse& use)> read;
	/*! Makes the progress window. */
	std::function<std::unique_ptr<ProgressDialog>(const std::string& title)> progress;
};
/*! Runs a pass and puts its records into `data`. */
AnalysisResult runAnalysis(const AnalysisInput& input, const AnalysisRequest& request, AnalysisPass& pass, FrameData& data);

/*! The feature. */
class Analysis final : public EffectFeature {
public:
	static constexpr std::string_view kStateKey = "aegrip.analysis";

	/*! `paths` names the cache folder for large records. Null keeps every record in the project. */
	explicit Analysis(std::shared_ptr<PathService> paths);

	void setup(EffectDescriptor& descriptor) override;
	/*! Runs a pass over the effect's input and stores the records, in one step of the undo history with the
	    click. After an error the stored records stay as they were. */
	AnalysisResult run(ParamChange& change, const AnalysisRequest& request, AnalysisPass& pass) const;
	/*! The records in an effect's keyed data, or null. */
	std::shared_ptr<const FrameData> records(const InstanceState& state) const { return frames_.in(state); }

private:
	StoredFrames frames_;
};

AEGRIP_NAMESPACE_END
