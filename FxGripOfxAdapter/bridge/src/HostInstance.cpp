// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
//
// OfxGrip's HostInstance over FxPlug. The effects see OfxGrip's own class.
#include <ofxgrip/ofx/effect/HostInstance.hpp>

#include <ofxgrip/ofx/effect/FileLogger.hpp>
#include <ofxgrip/ofx/effect/InstanceStateCodec.hpp>

#include <map>
#include <utility>

OFXGRIP_NAMESPACE_BEGIN

/*! The blobs of the hidden state parameter. */
class InstanceState final : public PersistenceService {
public:
	explicit InstanceState(HostInstance& host) : host_(host) {}

	Error store(std::string_view key, const Bytes& data) override
	{
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			blobs_[std::string(key)] = data;
			dirty_ = true;
		}
		host_.requestSync();
		return Error::none();
	}
	Error load(std::string_view key, Bytes& out) override
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		const auto it = blobs_.find(std::string(key));
		if (it == blobs_.end()) {
			return Error::make(ErrorCode::NotFound, "No stored blob").with("key", std::string(key));
		}
		out = it->second;
		return Error::none();
	}
	Error remove(std::string_view key) override
	{
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			if (blobs_.erase(std::string(key)) == 0) {
				return Error::none();
			}
			dirty_ = true;
		}
		host_.requestSync();
		return Error::none();
	}
	std::vector<std::string> keys() override
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		std::vector<std::string> out;
		for (const auto& [key, blob] : blobs_) {
			out.push_back(key);
		}
		return out;
	}
	Error commit() override
	{
		std::string text;
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			if (!dirty_) {
				return Error::none();
			}
			if (parameter_ == nullptr) {
				return Error::make(ErrorCode::NotFound, "The instance state parameter is not bound");
			}
			if (!host_.canWrite()) {
				// The write waits for the next phase that allows it. The state stays dirty.
				return Error::none();
			}
			text = encodeInstanceState(blobs_);
			dirty_ = false;
		}
		// FxPlug can report the change inside this call, on this thread. The mutex is free across it.
		const HostInstance::WriteScope writing(host_, kParameterIdInstanceState);
		if (Error e = parameter_->writeText(std::nullopt, text)) {
			const std::lock_guard<std::mutex> lock(mutex_);
			dirty_ = true;
			return e;
		}
		return Error::none();
	}

	void loadFrom(OfxParamHandle parameter)
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		parameter_ = parameter;
		std::string text;
		if (parameter == nullptr || parameter->readText(std::nullopt, text) || text.empty()) {
			return;
		}
		if (!decodeInstanceState(text, blobs_)) {
			host_.log().warning("The stored instance state is unreadable and was discarded");
			blobs_.clear();
		}
		dirty_ = false;
	}

private:
	HostInstance& host_;
	OfxParamHandle parameter_{nullptr};
	std::mutex mutex_;
	std::map<std::string, Bytes> blobs_;
	bool dirty_{false};
};

namespace {

class HostFeedback final : public FeedbackService {
public:
	explicit HostFeedback(HostInstance& host) : host_(host) {}

	Error message(MessageKind kind, std::string_view, std::string_view text) override
	{
		const std::string body(text);
		if (host_.handle() == nullptr) {
			host_.log().info(body);
			return Error::none();
		}
		return host_.handle()->message(kind, body);
	}
	Error setPersistentMessage(MessageKind kind, std::string_view id, std::string_view text) override
	{
		host_.logOnce("FxPlug shows no message on an effect, so persistent messages go to the log");
		return message(kind == MessageKind::Question ? MessageKind::Log : kind, id, text);
	}
	Error clearPersistentMessage() override { return Error::none(); }
	/*! FxPlug does not tell a render that it was given up. */
	bool abortRequested() override { return false; }
	Error progressStart(std::string_view label) override
	{
		host_.log().info(std::string(label));
		return Error::none();
	}
	Error progressUpdate(double) override { return Error::none(); }
	Error progressEnd() override { return Error::none(); }

private:
	HostInstance& host_;
};

class HostTime final : public TimeService {
public:
	explicit HostTime(HostInstance& host) : host_(host) {}

	Time currentTime() override { return host() ? host()->currentTime() : 0.0; }
	std::pair<Time, Time> timeBounds() override { return host() ? host()->timeBounds() : std::pair<Time, Time>{0.0, 0.0}; }
	double frameRate() override { return host() ? host()->frameRate() : 24.0; }
	Point2D projectSize() override { return host_.projectSize(); }
	Point2D projectOffset() override { return host_.projectOffset(); }
	double projectPixelAspect() override { return host() ? host()->pixelAspect() : 1.0; }
	ClipTiming clipTiming(std::string_view clip) override
	{
		if (const OfxImageClipHandle handle = host_.clipHandle(clip)) {
			ClipTiming timing = handle->timing();
			timing.name = std::string(clip);
			return timing;
		}
		return TimeService::clipTiming(clip);
	}
	Error movePlayhead(Time time) override { return host() ? host()->movePlayhead(time) : TimeService::movePlayhead(time); }

private:
	OfxImageEffectHandle host() const { return host_.handle(); }
	HostInstance& host_;
};

class HostPaths final : public PathService {
public:
	explicit HostPaths(HostInstance& host) : host_(host) {}
	std::filesystem::path cacheDirectory() override { return defaultCacheDirectory(host_.pluginId()); }
	std::filesystem::path userSupportDirectory() override { return defaultUserSupportDirectory(host_.pluginId()); }
	std::filesystem::path logDirectory() override { return defaultLogDirectory(); }
	std::filesystem::path channelDirectory() override { return defaultChannelDirectory(); }
	bool openUrl(std::string_view url) override { return openInBrowser(url); }
	bool reveal(const std::filesystem::path& path) override { return revealInFileBrowser(path); }

private:
	HostInstance& host_;
};

// Trivially destructible, so no destructor runs in the host's threads when the plug-in unloads.
struct PendingWrite {
	const HostInstance* host;
	ParameterId id;
};
constexpr int kMaxPendingWrites = 8;
thread_local PendingWrite t_pendingWrites[kMaxPendingWrites];
thread_local int t_pendingWriteCount = 0;

}  // namespace

thread_local Phase HostInstance::threadPhase_ = Phase::None;

/*! No FxPlug host leaves out a repeated message, so nothing remembers the last one. */
void HostInstance::forgetLastMessage() {}

HostInstance::WriteScope::WriteScope(const HostInstance& host, ParameterId id) noexcept
{
	if (t_pendingWriteCount < kMaxPendingWrites) {
		t_pendingWrites[t_pendingWriteCount++] = PendingWrite{&host, id};
		marked_ = true;
	}
}

HostInstance::WriteScope::~WriteScope()
{
	if (marked_) {
		--t_pendingWriteCount;
	}
}

bool HostInstance::isWriting(ParameterId id) const noexcept
{
	for (int i = 0; i < t_pendingWriteCount; ++i) {
		if (t_pendingWrites[i].host == this && t_pendingWrites[i].id == id) {
			return true;
		}
	}
	return false;
}

bool HostInstance::isWriting() const noexcept
{
	for (int i = 0; i < t_pendingWriteCount; ++i) {
		if (t_pendingWrites[i].host == this) {
			return true;
		}
	}
	return false;
}

HostInstance::HostInstance(const Suites& suites, const HostProfile& profile, std::string pluginId, LogService& log, OfxImageEffectHandle handle)
: suites_(suites), profile_(profile), pluginId_(std::move(pluginId)), log_(log), handle_(handle), threading_(suites_, profile_), state_(std::make_unique<InstanceState>(*this)),
  feedback_(std::make_unique<HostFeedback>(*this)), time_(std::make_unique<HostTime>(*this)), paths_(std::make_unique<HostPaths>(*this))
{
}

HostInstance::~HostInstance() = default;

PersistenceService& HostInstance::state() noexcept
{
	return *state_;
}

Error HostInstance::bindParameterSet()
{
	paramSet_ = handle_;
	return handle_ != nullptr ? Error::none() : Error::make(ErrorCode::BadHandle, "The instance has no host");
}

OfxParamHandle HostInstance::findParameter(const std::string& name, PropertySet* properties) const
{
	const OfxParamHandle parameter = paramSet_ != nullptr ? paramSet_->parameter(name) : nullptr;
	if (properties != nullptr) {
		*properties = PropertySet(parameter);
	}
	return parameter;
}

void HostInstance::bindContextParameter(EffectKind context)
{
	const char* required = requiredParameterName(context);
	contextParameter_ = required != nullptr ? findParameter(required) : nullptr;
}

void HostInstance::bindClips(const std::vector<std::string>& inputs)
{
	clips_.clear();
	std::vector<std::string> names = inputs;
	names.emplace_back(kClipOutput);
	for (const std::string& name : names) {
		if (const OfxImageClipHandle clip = handle_->clip(name)) {
			clips_[name] = clip;
		}
	}
}

void HostInstance::bindState()
{
	state_->loadFrom(findParameter(kInstanceStateParameterKey));
	restored_ = !state_->keys().empty();
}

bool HostInstance::canWrite() const noexcept
{
	switch (threadPhase_) {
	case Phase::Render:
	case Phase::Geometry:
	case Phase::ClipPreferences:
	case Phase::Destroy:
		// An edit another thread has open does not cover this one.
		return false;
	default:
		return phaseAllowsParameterWrites(threadPhase_) || editDepth_.load() > 0;
	}
}

Error HostInstance::beginEdit(std::string_view name)
{
	if (editDepth_++ == 0) {
		editSerial_++;
	}
	if (!canWrite()) {
		editDepth_--;
		return Error::make(ErrorCode::WrongPhase, "Parameter writes are not allowed in this phase").with("phase", std::string(toString(threadPhase_)));
	}
	if (Error e = handle_->beginEdit(std::string(name))) {
		editDepth_--;
		return e;
	}
	return Error::none();
}

Error HostInstance::endEdit()
{
	if (editDepth_.load() > 0) {
		editDepth_--;
	}
	handle_->endEdit();
	return Error::none();
}

void HostInstance::logOnce(const std::string& message)
{
	{
		const std::lock_guard<std::mutex> lock(noticeMutex_);
		if (!notices_.insert(message).second) {
			return;
		}
	}
	log_.info(message);
}

RenderInfo HostInstance::renderInfo(const RenderMoment& moment, EffectKind context, const std::vector<std::string>& inputs)
{
	RenderInfo info;
	info.time = moment.time;
	info.frameRate = time().frameRate();
	info.renderScale = moment.renderScale;
	info.field = moment.field;
	info.draft = moment.draft;
	info.interactive = moment.interactive;
	info.sequential = moment.sequential;
	info.view = moment.view;
	info.renderWindow = moment.window;
	info.projectSize = time().projectSize();
	info.projectOffset = time().projectOffset();
	info.pixelAspect = time().projectPixelAspect();
	info.effectDuration = time().effectDuration();
	for (const std::string& clip : inputs) {
		info.clips.push_back(time().clipTiming(clip));
	}
	info.clips.push_back(time().clipTiming(kClipOutput));
	if (context == EffectKind::Transition) {
		info.transition = contextParameter(moment.time);
	} else if (context == EffectKind::Retimer) {
		info.sourceTime = contextParameter(moment.time);
	}
	return info;
}

std::string HostInstance::colourspace(const std::vector<std::string>&) const
{
	return handle_ != nullptr ? handle_->colourspace() : std::string();
}

PropertySet HostInstance::properties() const
{
	return {};
}

PropertySet HostInstance::paramSetProperties() const
{
	return {};
}

PropertySet HostInstance::clipProperties(std::string_view) const
{
	return {};
}

bool HostInstance::losesStateWrites() const noexcept
{
	return false;
}

void HostInstance::requestPendingSync(Action)
{
}

void HostInstance::requestSync()
{
	// The end of instance creation commits what creation stores.
	if (threadPhase_ != Phase::CreateInstance && threadPhase_ != Phase::Destroy && handle_ != nullptr) {
		handle_->requestSync();
	}
}

Point2D HostInstance::projectSize() const
{
	return handle_ != nullptr ? handle_->projectSize() : Point2D{};
}

Point2D HostInstance::projectOffset() const
{
	return {};
}

bool HostInstance::resetProjectReference()
{
	return false;
}

/*! FxPlug's image space is the same at every quality. */
double HostInstance::canonicalScale()
{
	return 1.0;
}

std::optional<double> HostInstance::contextParameter(Time time) const
{
	double value = 0;
	if (contextParameter_ == nullptr || contextParameter_->readNumbers(time, &value, 1)) {
		return std::nullopt;
	}
	return value;
}

OfxImageClipHandle HostInstance::clipHandle(std::string_view name) const noexcept
{
	const auto it = clips_.find(std::string(name));
	return it == clips_.end() ? nullptr : it->second;
}

OFXGRIP_NAMESPACE_END
