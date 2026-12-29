// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  InferencePass.hpp
	@brief What an applied effect needs to run a model over its frames: the thread the model runs on, and the
	       outputs kept in memory and on disk.

	Introduced in AEGrip 0.1.0. The `Inference` feature and both adapters stand on it.

	- A frame's output comes from the memory cache, from the disk tier, or from a run.
	- An output stands for the pixels it was made from. A host can change the source of a frame and send
	  nothing but the new pixels, so each render compares them.
	- A model works on whole frames. The host can ask for a part of one, and the render writes that part.
	- A run is on the pass's thread. The render waits and asks the host whether to stop. A stopped render
	  returns at once, and its run still finishes into the cache.
	- The disk tier is off by default. It pays for a model that takes seconds per frame, because each lookup
	  takes a SHA-256 of the source.
*/
#pragma once

#include <aegrip/core/Image.hpp>
#include <aegrip/core/Inference.hpp>
#include <aegrip/core/InferenceDiskCache.hpp>
#include <aegrip/core/Services.hpp>

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>

AEGRIP_NAMESPACE_BEGIN

/*! The pass. One for each applied effect. Its functions are safe on several threads at once. */
class InferencePass {
public:
	/*! The key under which an adapter's snapshot says whether the backend is ready. */
	static constexpr std::string_view kReadyKey = "aegrip.inferenceReady";

	explicit InferencePass(std::shared_ptr<InferenceBackend> backend = std::make_shared<PassthroughInferenceBackend>());

	/*! Null brings the passthrough back. The backend is never null. */
	void setBackend(std::shared_ptr<InferenceBackend> backend);
	std::shared_ptr<InferenceBackend> backend() const;
	/*! Whether a frame's output is kept for the next render of that frame. */
	void setCacheEnabled(bool enabled);
	bool cacheEnabled() const;
	InferenceCache& cache() noexcept { return cache_; }
	/*! The most bytes the disk tier keeps. Zero turns it off. The first render after another limit opens the
	    folder `inference` in the plug-in's cache folder, which every applied effect shares. */
	void setDiskCacheLimit(std::uint64_t bytes);
	std::uint64_t diskCacheLimit() const;
	/*! Sets a disk tier in a folder of the effect's choosing. Null turns it off. */
	void setDiskCache(std::shared_ptr<InferenceDiskCache> cache);
	/*! Null while the tier is off or no render has opened it. */
	std::shared_ptr<InferenceDiskCache> diskCache() const;

	/*! Where a render writes. */
	struct Target {
		/*! The time in frames. */
		Time time{0};
		ImageView output;
		/*! The whole frame, which can be larger than `output`. Empty takes the output's bounds. */
		RectI whole;
		/*! The part of the output to write. */
		RectI window;
		std::function<bool()> aborted;

		/*! The bounds a model's image is spread over. */
		RectI frame() const noexcept { return whole.empty() ? output.desc.bounds : whole; }
	};
	/*! Fills the inputs of a request. */
	using Builder = std::function<Error(InferenceRequest& request)>;
	/*! One frame through a model. */
	struct Run {
		std::shared_ptr<InferenceBackend> backend;
		/*! What the output depends on beyond the frame's time and its source (`signature`). Another
		    signature drops every frame in memory. */
		std::string signature;
		/*! The image the model reads. An output serves only renders whose source has the same pixels.
		    Without pixels, the time and the signature alone name the output. */
		ImageView source;
		std::map<std::string, Value> parameters;
		/*! The result the output is read from. */
		std::string outputName{"image"};
		/*! Runs when no stored output serves the render. */
		Builder build;
	};
	Error render(const Target& target, Run run, LogService& log, PathService& paths);

	/*! The backend's identifier, the render scale, and the parameters. */
	static std::string signature(const InferenceBackend& backend, Point2D renderScale, const std::map<std::string, Value>& parameters);
	/*! A digest of a value for a signature. Two values that differ at all have two texts, which
	    `Value::toString` does not promise. */
	static std::string exactText(const Value& value);
	/*! Inputs as text for a signature: a value as its exact text, an image by a digest of its pixels. */
	static std::string inputsSignature(const std::map<std::string, InferenceItem>& inputs);
	/*! A builder that copies an image into a request. The image outlives the call of `render`. */
	static Builder copying(const ImageView& source, std::string inputName);
	/*! Spreads an image over the whole frame and writes the window of it. */
	static Error write(const ImageView& image, const Target& target);
	/*! Clears the window. */
	static Error clear(const Target& target);

private:
	std::shared_ptr<InferenceDiskCache> diskTier(PathService& paths);
	mutable std::mutex mutex_;
	std::shared_ptr<InferenceBackend> backend_;
	bool cacheEnabled_{true};
	std::uint64_t diskLimit_{0};
	std::shared_ptr<InferenceDiskCache> disk_;
	InferenceCache cache_;
	// Last, so its thread ends before the cache it writes to.
	InferenceRunner runner_;
};

AEGRIP_NAMESPACE_END
