// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/InferenceClip.hpp>

#include <aegrip/core/PathText.hpp>

#include <cctype>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

int hexValue(char c) noexcept
{
	if (c >= '0' && c <= '9') {
		return c - '0';
	}
	if (c >= 'a' && c <= 'f') {
		return c - 'a' + 10;
	}
	if (c >= 'A' && c <= 'F') {
		return c - 'A' + 10;
	}
	return -1;
}

std::string percentDecoded(std::string_view text)
{
	std::string out;
	for (std::size_t i = 0; i < text.size(); ++i) {
		if (text[i] == '%' && i + 2 < text.size()) {
			const int high = hexValue(text[i + 1]);
			const int low = hexValue(text[i + 2]);
			if (high >= 0 && low >= 0) {
				out.push_back(static_cast<char>(high * 16 + low));
				i += 2;
				continue;
			}
		}
		out.push_back(text[i]);
	}
	return out;
}

}  // namespace

std::filesystem::path clipPathFromOutput(const Value& output)
{
	if (!output.is<std::string>()) {
		return {};
	}
	const std::string& text = output.as<std::string>();
	constexpr std::string_view kScheme = "file://";
	if (text.compare(0, kScheme.size(), kScheme) == 0) {
		std::string path = percentDecoded(std::string_view(text).substr(kScheme.size()));
		// file:///C:/clip.mp4 names a Windows drive.
		if (path.size() >= 3 && path[0] == '/' && std::isalpha(static_cast<unsigned char>(path[1])) && path[2] == ':') {
			path.erase(0, 1);
		}
		return pathFromText(path);
	}
	if (text.find("://") != std::string::npos) {
		return {};
	}
	return pathFromText(text);
}

InferenceClip::~InferenceClip()
{
	const std::lock_guard lock(mutex_);
	++token_;
}

InferenceClipState InferenceClip::state() const
{
	const std::lock_guard lock(mutex_);
	return state_;
}

double InferenceClip::progress() const
{
	const std::lock_guard lock(mutex_);
	return progress_;
}

std::filesystem::path InferenceClip::path() const
{
	const std::lock_guard lock(mutex_);
	return clip_;
}

Error InferenceClip::error() const
{
	const std::lock_guard lock(mutex_);
	return error_;
}

void InferenceClip::moveTo(InferenceClipState state, double progress, std::filesystem::path clip, Error error)
{
	{
		const std::lock_guard lock(mutex_);
		state_ = state;
		progress_ = progress;
		clip_ = std::move(clip);
		error_ = std::move(error);
		++moves_;
	}
	if (observer_) {
		observer_(state);
	}
}

void InferenceClip::begin(const std::shared_ptr<InferenceBackend>& backend, const std::function<InferenceRequest()>& request, std::string outputName)
{
	std::uint64_t token = 0;
	{
		const std::lock_guard lock(mutex_);
		if (state_ == InferenceClipState::Generating) {
			return;
		}
		token = ++token_;
	}
	if (!backend->isReady()) {
		moveTo(InferenceClipState::Failed, -1, {}, Error::make(ErrorCode::MissingHostFeature, "The inference backend is not ready").with("backend", backend->identifier()));
		return;
	}
	InferenceRequest asked = request();
	moveTo(InferenceClipState::Generating, -1, {}, Error::none());
	InferenceResult unused;
	// The call returns at once. The completion reports the run.
	const Error queued = runner_.run(
	    backend, std::move(asked), unused, []() { return true; }, [this, token, outputName](const Error& error, const InferenceResult& result) { finish(token, outputName, error, result); });
	if (!queued.ok() && queued.code() != ErrorCode::Cancelled) {
		finish(token, outputName, queued, InferenceResult{});
	}
}

void InferenceClip::finish(std::uint64_t token, const std::string& outputName, const Error& error, const InferenceResult& result)
{
	{
		const std::lock_guard lock(mutex_);
		if (token != token_) {
			return;
		}
		// A run that fails at once reports through its completion and through the call.
		++token_;
	}
	if (!error.ok()) {
		moveTo(InferenceClipState::Failed, -1, {}, error);
		return;
	}
	const auto output = result.outputs.find(outputName);
	std::filesystem::path clip = output == result.outputs.end() ? std::filesystem::path() : clipPathFromOutput(output->second.value);
	if (clip.empty()) {
		moveTo(InferenceClipState::Failed, -1, {}, Error::make(ErrorCode::Render, "The generation returned no clip").with("output", outputName));
		return;
	}
	moveTo(InferenceClipState::Ready, 1, std::move(clip), Error::none());
}

void InferenceClip::cancel()
{
	{
		const std::lock_guard lock(mutex_);
		if (state_ != InferenceClipState::Generating) {
			return;
		}
		++token_;
	}
	moveTo(InferenceClipState::Idle, -1, {}, Error::none());
}

void InferenceClip::reset()
{
	{
		const std::lock_guard lock(mutex_);
		++token_;
	}
	moveTo(InferenceClipState::Idle, -1, {}, Error::none());
}

std::filesystem::path InferenceClip::pathOver(const std::filesystem::path& stored) const
{
	const std::lock_guard lock(mutex_);
	return moves_ != saved_ ? clip_ : stored;
}

bool InferenceClip::unsaved() const
{
	const std::lock_guard lock(mutex_);
	return moves_ != saved_;
}

Error InferenceClip::save(PersistenceService& state)
{
	std::unique_lock lock(mutex_);
	// No lock is held across the store. A clip that moves meanwhile is stored by the next turn.
	while (moves_ != saved_) {
		const std::uint64_t move = moves_;
		const std::filesystem::path clip = clip_;
		lock.unlock();
		if (Error error = clip.empty() ? state.remove(kStateKey) : state.store(kStateKey, encoded(clip))) {
			return error;
		}
		lock.lock();
		saved_ = move;
	}
	return Error::none();
}

void InferenceClip::follow(const std::filesystem::path& stored)
{
	const std::lock_guard lock(mutex_);
	if (moves_ != saved_ || state_ == InferenceClipState::Generating || clip_ == stored) {
		return;
	}
	clip_ = stored;
	state_ = stored.empty() ? InferenceClipState::Idle : InferenceClipState::Ready;
	progress_ = stored.empty() ? -1 : 1;
	error_ = {};
}

Bytes InferenceClip::encoded(const std::filesystem::path& path)
{
	const std::string text = pathText(path);
	return {text.begin(), text.end()};
}

std::filesystem::path InferenceClip::decoded(std::span<const std::uint8_t> bytes)
{
	return pathFromText({reinterpret_cast<const char*>(bytes.data()), bytes.size()});
}

std::filesystem::path InferenceClip::storedIn(PersistenceService& state)
{
	Bytes stored;
	return state.load(kStateKey, stored).ok() ? decoded(stored) : std::filesystem::path();
}

AEGRIP_NAMESPACE_END
