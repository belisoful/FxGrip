// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InferenceClip.hpp
	@brief A movie file a model generates: the run that makes it, and its state.

	Introduced in AEGrip 0.1.0. A run takes seconds to minutes and has a thread of its own.

	The file stays where the model wrote it, and its path belongs to the applied effect's keyed data. Adobe
	lets an effect write data in a user's change alone, so there are two places:

	- A run that ends keeps its path here, as unsaved. Renders in this process show it.
	- The next change by the user saves it. From then on the keyed data names the clip, also after an undo.

	`pathOver` combines the two. A path whose file is gone is kept, because the file can be on a drive that is
	not connected.
*/
#pragma once

#include <aegrip/core/Error.hpp>
#include <aegrip/core/Inference.hpp>
#include <aegrip/core/Services.hpp>
#include <aegrip/core/Value.hpp>

#include <cstdint>
#include <filesystem>
#include <functional>
#include <memory>
#include <mutex>
#include <span>
#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! Where a clip is in its life. */
enum class InferenceClipState : std::uint8_t {
	Idle = 0,
	Generating,
	Ready,
	Failed,
};

/*! The clip of one applied effect. Safe on several threads at once. */
class InferenceClip {
public:
	/*! The entry of the keyed data. */
	static constexpr std::string_view kStateKey = "aegrip.inferenceClip";

	/*! Runs on the thread that moved the state: the caller's for `begin`, `cancel`, and `reset`, and the
	    run's when it ends. */
	using Observer = std::function<void(InferenceClipState state)>;
	explicit InferenceClip(Observer observer = {}) : observer_(std::move(observer)) {}
	/*! Waits for a run, and ignores its result. */
	~InferenceClip();
	InferenceClip(const InferenceClip&) = delete;
	InferenceClip& operator=(const InferenceClip&) = delete;

	InferenceClipState state() const;
	/*! 1 once the clip is ready, and -1 before. */
	double progress() const;
	/*! The clip, or empty while it is not ready. */
	std::filesystem::path path() const;
	/*! Why the last run failed, or none. */
	Error error() const;

	/*! Starts a run. Does nothing while one goes on. A backend that is not ready fails it, and `request` is
	    then not called. The clip is the result's `outputName`: a path or a `file://` URL. */
	void begin(const std::shared_ptr<InferenceBackend>& backend, const std::function<InferenceRequest()>& request, std::string outputName);
	/*! Returns a run to idle. Its result is ignored when it comes. */
	void cancel();
	/*! Returns to idle and forgets the clip. */
	void reset();

	/*! The clip a render shows: the unsaved one, or else the one the keyed data names. */
	std::filesystem::path pathOver(const std::filesystem::path& stored) const;
	/*! Writes an unsaved move to the keyed data. Call it where the host takes a write. */
	Error save(PersistenceService& state);
	/*! Takes the clip the keyed data names, which an opened project or an undo can change. Does nothing
	    during a run and for an unsaved clip. The observer does not run. */
	void follow(const std::filesystem::path& stored);
	/*! Whether a move waits for `save`. */
	bool unsaved() const;

	/*! A path in the keyed data. */
	static Bytes encoded(const std::filesystem::path& path);
	static std::filesystem::path decoded(std::span<const std::uint8_t> bytes);
	/*! The path in an applied effect's data, or empty. */
	static std::filesystem::path storedIn(PersistenceService& state);

private:
	void moveTo(InferenceClipState state, double progress, std::filesystem::path clip, Error error);
	void finish(std::uint64_t token, const std::string& outputName, const Error& error, const InferenceResult& result);
	Observer observer_;
	mutable std::mutex mutex_;
	InferenceClipState state_{InferenceClipState::Idle};
	double progress_{-1};
	std::filesystem::path clip_;
	Error error_;
	std::uint64_t token_{0};
	/*! Counts the moves. `saved_` is the count of the last one in the keyed data. */
	std::uint64_t moves_{0};
	std::uint64_t saved_{0};
	InferenceRunner runner_;
};

/*! The file a clip output names: a path, or a `file://` URL with its percent escapes decoded. Empty for
    anything else. */
std::filesystem::path clipPathFromOutput(const Value& output);

AEGRIP_NAMESPACE_END
