// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  AnalysisSession.h
	@brief The frames of an FxPlug analysis, for an effect that reads them in one call.
	@discussion OfxGrip's `Analysis::run` returns after the last frame. FxPlug delivers the frames in callbacks
	that start after the plug-in's call returns. The effect's change therefore runs a second time, on a thread
	of its own, and `run` gets the frames there. That thread works only while a callback of the analysis waits
	for it.
*/
#pragma once

#include <ofxgrip/bridge/Host.hpp>
#include <ofxgrip/ofx/effect/RenderSnapshot.hpp>
#include <ofxgrip/ofx/api/Actions.hpp>

#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

/*! What an effect asks to analyze, and the change it asked in. */
struct AnalysisAsk {
	std::string clip;
	Time first{0};
	Time last{-1};  /*!< Below `first` means the end of the clip. */
	bool backward{false};
	InstanceChangedArgs change;
	/*! The parameters at the change. FxPlug refuses to read them while it delivers the frames. */
	RenderSnapshot values;
};

class AnalysisSession final : public AnalysisFrames {
public:
	explicit AnalysisSession(AnalysisAsk ask) : ask_(std::move(ask)) {}
	~AnalysisSession() override;

	const AnalysisAsk& ask() const noexcept { return ask_; }
	/*! Starts `body` on its thread, and returns when it waits for a frame or has ended. */
	void start(std::function<void()> body);
	bool started() const;
	/*! Hands a frame over, and returns when the effect is done with it. */
	void deliver(const ImageView& view, Time time);
	/*! Ends the frames, and returns when the effect has ended. */
	void finish(bool aborted);

	bool serves(const std::string& clip) override;
	bool next(ImageView& view, Time& time) override;
	bool aborted() const override;

private:
	const AnalysisAsk ask_;
	mutable std::mutex mutex_;
	std::condition_variable changed_;
	std::thread thread_;
	ImageView view_;
	Time time_{0};
	bool taken_{false};
	bool started_{false};
	bool waiting_{false};
	bool ready_{false};
	bool ended_{false};
	bool aborted_{false};
	bool done_{false};
};

}  // namespace bridge
OFXGRIP_NAMESPACE_END
