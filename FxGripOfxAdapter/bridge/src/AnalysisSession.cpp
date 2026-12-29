// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "AnalysisSession.h"

#include <utility>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {

bool& analysisDeclared() noexcept
{
	thread_local bool declared = false;
	return declared;
}

AnalysisSession::~AnalysisSession()
{
	finish(true);
}

void AnalysisSession::start(std::function<void()> body)
{
	std::unique_lock<std::mutex> lock(mutex_);
	if (started_) {
		return;
	}
	started_ = true;
	thread_ = std::thread([this, body = std::move(body)] {
		body();
		const std::lock_guard<std::mutex> ending(mutex_);
		done_ = true;
		changed_.notify_all();
	});
	changed_.wait(lock, [this] { return waiting_ || done_; });
}

bool AnalysisSession::started() const
{
	const std::lock_guard<std::mutex> lock(mutex_);
	return started_;
}

void AnalysisSession::deliver(const ImageView& view, Time time)
{
	std::unique_lock<std::mutex> lock(mutex_);
	if (!started_ || done_ || ended_) {
		return;
	}
	view_ = view;
	time_ = time;
	ready_ = true;
	waiting_ = false;
	changed_.notify_all();
	changed_.wait(lock, [this] { return waiting_ || done_; });
}

void AnalysisSession::finish(bool aborted)
{
	{
		std::unique_lock<std::mutex> lock(mutex_);
		if (!ended_) {
			ended_ = true;
			aborted_ = aborted;
		}
		changed_.notify_all();
	}
	if (thread_.joinable()) {
		thread_.join();
	}
}

bool AnalysisSession::serves(const std::string& clip)
{
	const std::lock_guard<std::mutex> lock(mutex_);
	return !std::exchange(taken_, true) && clip == ask_.clip;
}

bool AnalysisSession::next(ImageView& view, Time& time)
{
	std::unique_lock<std::mutex> lock(mutex_);
	ready_ = false;
	waiting_ = true;
	changed_.notify_all();
	changed_.wait(lock, [this] { return ready_ || ended_; });
	waiting_ = false;
	if (!ready_) {
		return false;
	}
	view = view_;
	time = time_;
	return true;
}

bool AnalysisSession::aborted() const
{
	const std::lock_guard<std::mutex> lock(mutex_);
	return aborted_;
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
