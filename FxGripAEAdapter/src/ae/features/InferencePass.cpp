// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/InferencePass.hpp>

#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/core/Codec.hpp>
#include <aegrip/core/Digest.hpp>

#include <cmath>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

InferencePass::InferencePass(std::shared_ptr<InferenceBackend> backend)
{
	setBackend(std::move(backend));
}

void InferencePass::setBackend(std::shared_ptr<InferenceBackend> backend)
{
	const std::lock_guard lock(mutex_);
	backend_ = backend ? std::move(backend) : std::make_shared<PassthroughInferenceBackend>();
}

std::shared_ptr<InferenceBackend> InferencePass::backend() const
{
	const std::lock_guard lock(mutex_);
	return backend_;
}

void InferencePass::setCacheEnabled(bool enabled)
{
	const std::lock_guard lock(mutex_);
	cacheEnabled_ = enabled;
}

bool InferencePass::cacheEnabled() const
{
	const std::lock_guard lock(mutex_);
	return cacheEnabled_;
}

void InferencePass::setDiskCacheLimit(std::uint64_t bytes)
{
	const std::lock_guard lock(mutex_);
	if (bytes != diskLimit_) {
		diskLimit_ = bytes;
		disk_.reset();
	}
}

std::uint64_t InferencePass::diskCacheLimit() const
{
	const std::lock_guard lock(mutex_);
	return disk_ ? disk_->byteLimit() : diskLimit_;
}

void InferencePass::setDiskCache(std::shared_ptr<InferenceDiskCache> cache)
{
	const std::lock_guard lock(mutex_);
	diskLimit_ = cache ? cache->byteLimit() : 0;
	disk_ = std::move(cache);
}

std::shared_ptr<InferenceDiskCache> InferencePass::diskCache() const
{
	const std::lock_guard lock(mutex_);
	return disk_;
}

std::shared_ptr<InferenceDiskCache> InferencePass::diskTier(PathService& paths)
{
	const std::lock_guard lock(mutex_);
	if (!disk_ && diskLimit_ > 0) {
		disk_ = std::make_shared<InferenceDiskCache>(paths.cacheDirectory() / "inference", diskLimit_);
	}
	return disk_;
}

std::string InferencePass::exactText(const Value& value)
{
	Bytes bytes;
	ByteWriter writer(bytes);
	writeValue(writer, value);
	return hexDigest(sha256(bytes));
}

std::string InferencePass::signature(const InferenceBackend& backend, Point2D renderScale, const std::map<std::string, Value>& parameters)
{
	std::string out = backend.identifier();
	out += "|" + exactText(Value(renderScale.x)) + "x" + exactText(Value(renderScale.y));
	for (const auto& [key, value] : parameters) {
		out += "|" + key + "=" + exactText(value);
	}
	return out;
}

std::string InferencePass::inputsSignature(const std::map<std::string, InferenceItem>& inputs)
{
	std::string out;
	for (const auto& [key, item] : inputs) {
		out += "|in:" + key + "=";
		out += item.isImage() ? "#" + InferenceDiskCache::key({}, item.image->view()) : exactText(item.value);
	}
	return out;
}

InferencePass::Builder InferencePass::copying(const ImageView& source, std::string inputName)
{
	return [source, name = std::move(inputName)](InferenceRequest& request) {
		auto input = std::make_shared<ImageBuffer>(source.desc);
		if (Error error = input->view().copyFrom(source)) {
			return error;
		}
		request.inputs[name] = InferenceItem(InferenceImage(std::move(input)));
		return Error::none();
	};
}

Error InferencePass::write(const ImageView& image, const Target& target)
{
	const RectI frame = target.frame();
	if (frame == target.output.desc.bounds) {
		return convertInferenceImage(image, target.output, target.window);
	}
	ImageDesc desc = target.output.desc;
	desc.bounds = frame;
	const ImageBuffer whole(desc);
	if (Error error = convertInferenceImage(image, whole.view(), target.window)) {
		return error;
	}
	const ImageView part = whole.view().subView(target.window.intersect(frame).intersect(target.output.desc.bounds));
	return part.valid() ? target.output.copyFrom(part) : Error::none();
}

Error InferencePass::clear(const Target& target)
{
	const ImageView part = target.output.subView(target.window.intersect(target.output.desc.bounds));
	if (part.valid()) {
		part.clear();
	}
	return Error::none();
}

Error InferencePass::render(const Target& target, Run run, LogService& log, PathService& paths)
{
	// Milliframes: two renders of one frame agree, and a fractional time stays distinct.
	const auto number = static_cast<std::int64_t>(std::llround(target.time * 1000.0));
	const bool caches = cacheEnabled();
	const std::uint64_t source = caches ? pixelFingerprint(run.source) : 0;
	if (caches) {
		if (const InferenceImage stored = cache_.find(number, run.signature, source)) {
			return write(stored->view(), target);
		}
	}
	const std::shared_ptr<InferenceDiskCache> disk = caches ? diskTier(paths) : nullptr;
	std::string diskKey;
	if (disk) {
		ImageView key = run.source;
		if (!key.valid()) {
			key = {};
			key.desc = target.output.desc;
			key.desc.bounds = target.frame();
		}
		diskKey = InferenceDiskCache::key(run.source.valid() ? run.signature : run.signature + "|at=" + std::to_string(number), key);
		if (const InferenceImage stored = disk->find(diskKey)) {
			cache_.store(number, run.signature, stored, source);
			return write(stored->view(), target);
		}
	}
	InferenceRequest request;
	if (Error error = run.build(request)) {
		return error;
	}
	request.parameters = std::move(run.parameters);
	InferenceRunner::Completion keep;
	if (caches) {
		// It can run after the render, whose log is gone by then.
		keep = [this, number, source, signature = run.signature, output = run.outputName, disk, diskKey](const Error& error, const InferenceResult& finished) {
			const InferenceImage image = error.ok() ? finished.image(output) : nullptr;
			if (!image) {
				return;
			}
			cache_.store(number, signature, image, source);
			if (disk) {
				if (const Error failed = disk->store(diskKey, image->view())) {
					systemLog().warning("The inference output was not kept on disk: " + failed.describe());
				}
			}
		};
	}
	InferenceResult result;
	if (Error error = runner_.run(run.backend, std::move(request), result, target.aborted, std::move(keep))) {
		return error;
	}
	const InferenceImage output = result.image(run.outputName);
	if (!output) {
		log.error("The model " + run.backend->identifier() + " made no image");
		return Error::make(ErrorCode::Render, "The inference result has no image output").with("output", run.outputName).with("backend", run.backend->identifier());
	}
	return write(output->view(), target);
}

AEGRIP_NAMESPACE_END
