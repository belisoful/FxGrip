// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripOfxEffect.h"

#import "FxPlugHost.h"
#import "FxPlugImages.h"

#include <InstanceActions.hpp>
#include <ofxgrip/ofx/api/Names.hpp>

#import <objc/runtime.h>

#include <algorithm>
#include <cmath>
#include <map>
#include <mutex>
#include <set>

using namespace ofxgrip;
using bridge::CallScope;
using bridge::FrameGeometry;
using bridge::FxPlugHost;

namespace {

NSString *const kSnapshotKey = @"FxGripOfxSnapshot";
NSString *const kInstanceStateKey = @"FxGripOfxInstanceState";
NSString *const kFrameValueKey = @"FxGripOfxFrameValue";
NSString *const kFrameScaleKey = @"FxGripOfxFrameScale";
NSString *const kObjectKey = @"FxGripOfxObject";

/*! The image sizes that renders found, by the object whose parameters they read. FxPlug tells the size to a
    render alone, which can run in another object than the one with the parameters. */
class ImageSizes {
public:
	static ImageSizes& shared()
	{
		static ImageSizes *sizes = new ImageSizes;
		return *sizes;
	}
	std::int64_t add()
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		sizes_[++last_] = {0, 0};
		return last_;
	}
	void remove(std::int64_t object)
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		sizes_.erase(object);
	}
	void found(std::int64_t object, Point2D size)
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		if (const auto known = sizes_.find(object); known != sizes_.end()) {
			known->second = size;
		}
	}
	Point2D of(std::int64_t object)
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		const auto known = sizes_.find(object);
		return known != sizes_.end() ? known->second : Point2D{0, 0};
	}

private:
	std::mutex mutex_;
	std::map<std::int64_t, Point2D> sizes_;
	std::int64_t last_{0};
};

/*! An image a render reads, as `scheduleInputs` asked for it. */
struct Request {
	std::string clip;
	Time frame{0};
	std::uint32_t parameter{0};
	bool asked{true};  /*!< FxGrip itself asks for an image well at the render's time. */
};

struct Delivered {
	Request request;
	FxImageTile *tile;
};

/*! The frames of a range. A range of one time keeps that time, whole or not. */
void addFrames(const FrameRange& range, std::vector<Time>& out)
{
	const auto add = [&](Time time) {
		if (std::none_of(out.begin(), out.end(), [&](Time each) { return std::abs(each - time) < 1e-3; })) {
			out.push_back(time);
		}
	};
	if (range.last - range.first < 1e-6) {
		add(range.first);
		return;
	}
	for (Time time = std::floor(range.first + 1e-6); time <= std::ceil(range.last - 1e-6); time += 1.0) {
		add(time);
	}
}

/*! The clip and time an effect passes through, with the names it left out. */
std::optional<Identical> identityOf(const NativeSlot::Description& description, ImageEffect& effect, const RenderSnapshot& snapshot)
{
	const RenderInfo& info = snapshot.info();
	std::optional<Identical> answer = InstanceActions::identity(effect, {.time = info.time, .renderScale = info.renderScale, .renderWindow = info.renderWindow}, snapshot);
	if (answer && answer->clip.empty() && !description.clips.empty()) {
		const bool source = std::any_of(description.clips.begin(), description.clips.end(), [](const ClipDeclaration& clip) { return clip.name == kClipSource; });
		answer->clip = source ? std::string(kClipSource) : description.clips.front().name;
	}
	return answer;
}

/*! The images a render reads, in the order FxPlug delivers them. The answer comes from the plug-in state
    alone, so the render finds the same list. */
std::vector<Request> requestsFor(const NativeSlot::Description& description, ImageEffect& effect, const RenderSnapshot& snapshot, const std::optional<ClipFrames>& answer)
{
	const Time now = snapshot.info().time;
	const std::optional<Identical> identical = identityOf(description, effect, snapshot);
	std::vector<Request> requests;
	std::vector<Request> wells;
	for (const ClipDeclaration& clip : description.clips) {
		const bridge::HostParameter* well = description.plan.well(clip.name);
		const std::uint32_t parameter = well != nullptr ? well->ids.front() : 0;
		std::vector<Time> frames;
		// A render always has each clip's image at its own time.
		frames.push_back(snapshot.info().sourceTime && clip.name == kClipSource ? std::floor(*snapshot.info().sourceTime) : now);
		if (answer) {
			if (const auto found = answer->find(clip.name); found != answer->end()) {
				for (const FrameRange& range : found->second) {
					addFrames(range, frames);
				}
			}
		}
		if (identical && identical->clip == clip.name) {
			addFrames({*identical->time, *identical->time}, frames);
		}
		for (const Time frame : frames) {
			if (parameter != 0 && std::abs(frame - now) < 1e-9) {
				wells.push_back({clip.name, frame, parameter, false});
			} else {
				requests.push_back({clip.name, frame, parameter, true});
			}
		}
	}
	std::stable_sort(requests.begin(), requests.end(), [](const Request& a, const Request& b) { return (a.parameter == 0) > (b.parameter == 0); });
	std::sort(wells.begin(), wells.end(), [](const Request& a, const Request& b) { return a.parameter < b.parameter; });
	requests.insert(requests.end(), wells.begin(), wells.end());
	return requests;
}

/*! Pairs the tiles with the requests. A host can leave a tile out, so the parameter has to match. */
std::vector<Delivered> deliveredTiles(const std::vector<Request>& requests, NSArray<FxImageTile *> *tiles)
{
	std::vector<Delivered> out;
	std::size_t next = 0;
	for (FxImageTile *tile in tiles) {
		for (std::size_t i = next; i < requests.size(); ++i) {
			if (requests[i].parameter == tile.parameterID) {
				out.push_back({requests[i], tile});
				next = i + 1;
				break;
			}
		}
	}
	return out;
}

bool hasImage(FxImageTile *tile)
{
	const FxRect image = tile.imagePixelBounds;
	return tile.requestError == nil && image.right > image.left && image.top > image.bottom;
}

FxImageTile *mainImage(const std::vector<Delivered>& tiles, FxImageTile *destination)
{
	const auto found = std::find_if(tiles.begin(), tiles.end(), [](const Delivered& each) { return each.request.parameter == 0 && hasImage(each.tile); });
	return found == tiles.end() ? destination : found->tile;
}

FxRect intersection(FxRect a, FxRect b)
{
	FxRect out;
	out.left = std::max(a.left, b.left);
	out.bottom = std::max(a.bottom, b.bottom);
	out.right = std::min(a.right, b.right);
	out.top = std::min(a.top, b.top);
	return out;
}

/*! The state with what only the images tell: the project's size, the scale, and the window. Positions are
    in the canonical units of the size the state was taken with, so they move along. */
RenderSnapshot finished(const RenderSnapshot& state, const bridge::HostPlan& plan, const FrameGeometry& geometry, const RectI& window)
{
	RenderInfo info = state.info();
	const Point2D from = info.projectSize;
	info.projectSize = geometry.size;
	info.renderScale = geometry.renderScale;
	info.pixelAspect = geometry.pixelAspect;
	info.renderWindow = window;
	RenderSnapshotBuilder builder;
	builder.setInfo(std::move(info));
	builder.setLicense(state.license());
	for (const auto& [key, data] : state.extras()) {
		builder.setExtra(key, data);
	}
	for (const auto& [id, value] : state.values()) {
		builder.set(id, value);
	}
	if (from.x > 0.0 && from.y > 0.0) {
		for (const bridge::HostParameter& p : plan.parameters) {
			if (p.control == bridge::Control::Point && state.has(p.declaration.id)) {
				const Point2D at = state.point(p.declaration.id);
				builder.set(p.declaration.id, Value(Point2D{at.x * geometry.size.x / from.x, at.y * geometry.size.y / from.y}));
			}
		}
	}
	return builder.build();
}

/*! The state's bytes and the frame duration that turns its times into the host's. */
bool readState(NSCoder *coder, RenderSnapshot& snapshot, CMTime& frameDuration, Error& error)
{
	NSData *data = [coder decodeObjectOfClass:NSData.class forKey:kSnapshotKey];
	if (data == nil) {
		error = Error::make(ErrorCode::Codec, "The plug-in state holds no snapshot");
		return false;
	}
	error = RenderSnapshot::decode({static_cast<const std::uint8_t*>(data.bytes), data.length}, snapshot);
	frameDuration = CMTimeMake([coder decodeInt64ForKey:kFrameValueKey], [coder decodeInt32ForKey:kFrameScaleKey]);
	return error.ok();
}

}  // namespace

NSError *FxGripOfxError(const Error& error)
{
	NSString *text = [NSString stringWithUTF8String:error.describe().c_str()] ?: @"";
	return [NSError errorWithDomain:FxGripPlugErrorDomain code:kFxError_ThirdPartyDeveloperStart + static_cast<NSInteger>(error.code()) userInfo:@{ NSLocalizedDescriptionKey : text }];
}

/*! What the callbacks that see the plug-in state share. */
struct FxGripOfxCall {
	std::shared_ptr<FxPlugHost> host;
	std::shared_ptr<NativeSlot::Live> live;
	const NativeSlot::Description* description{nullptr};
	RenderSnapshot snapshot;
	std::vector<Request> requests;
	/*! The object that read the parameters. */
	std::int64_t object{0};
	CallScope scope;
};

@implementation FxGripOfxEffect
{
	std::recursive_mutex _liveMutex;
	std::shared_ptr<FxPlugHost> _host;
	std::shared_ptr<NativeSlot::Live> _live;
	BOOL _liveHasParameters;
	BOOL _liveFailed;
	Bytes _framesState;
	std::optional<ClipFrames> _framesRead;
	std::shared_ptr<bridge::AnalysisSession> _analysis;
	/*! The name the plug-in state gives this object. */
	std::int64_t _object;
	/*! The changes that came while an analysis ran. */
	std::vector<InstanceChangedArgs> _waitingChanges;
}

+ (NativeSlot *)slot
{
	return FxGripOfxSlotOfClass(self);
}

+ (BOOL)isRegisteredPlugIn
{
	NativeSlot *slot = self.slot;
	[self adoptAnalysis];
	return slot != nullptr && slot->description().error.ok();
}

/*! FxPlug sends an analysis to a class that conforms, and FxGrip then keeps a hidden parameter for it. Only
    an effect that keeps an analysis conforms. */
+ (void)adoptAnalysis
{
	NativeSlot *slot = self.slot;
	if (slot != nullptr && slot->description().analyzes) {
		class_addProtocol(self, @protocol(FxAnalyzer));
	}
}

+ (id)registeredPlugInInformation:(id<FxGripRegisteringGroups>)groupRegistrar
{
	NativeSlot *slot = self.slot;
	return FxGripOfxRegistration(self, *slot, nil, slot->description().generator ? @"FxGenerator" : @"FxFilter");
}

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	[self.class adoptAnalysis];
	self = [super initWithAPIManager:apiManager];
	NativeSlot *slot = self.class.slot;
	if (self) {
		_object = ImageSizes::shared().add();
	}
	if (self && slot != nullptr) {
		const NativeSlot::Description& description = slot->description();
		const EffectDescriptor& effect = description.effect;
		const bool temporal = effect.temporalAccess || description.context == EffectKind::Retimer || std::any_of(description.clips.begin(), description.clips.end(), [](const ClipDeclaration& clip) { return clip.temporalAccess; });
		self.needsFullBuffer = !effect.tiles;
		self.mayRemapTime = temporal;
		// OfxGrip has no question an effect must answer about this, and a frame shown again where the
		// effect moves is wrong. Rendering a still effect again costs time only.
		self.variesWhenParamsAreStatic = YES;
		// OpenFX hosts hand over the values of the display, and an effect that wants linear light converts them.
		self.desiredProcessingColorInfo = kFxImageColorInfo_RGB_GAMMA_VIDEO;
	}
	return self;
}

- (void)dealloc
{
	if (_analysis) {
		_analysis->finish(true);
	}
	ImageSizes::shared().remove(_object);
	if (_host) {
		_host->close();
	}
}

- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	NSMutableArray<NSDictionary *> *configuration = [super parametersConfiguration] ?: [NSMutableArray new];
	NativeSlot *slot = self.class.slot;
	if (slot != nullptr && slot->description().error.ok()) {
		[configuration addObjectsFromArray:bridge::parameterConfigurations(slot->description().plan)];
	}
	return configuration;
}

// ---- the effect's object ------------------------------------------------------------------------

- (std::shared_ptr<NativeSlot::Live>)liveWithParameters:(BOOL)hasParameters
{
	return [self liveWithParameters:hasParameters state:std::string()];
}

- (std::shared_ptr<NativeSlot::Live>)liveWithParameters:(BOOL)hasParameters state:(const std::string&)state
{
	const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
	NativeSlot *slot = self.class.slot;
	if (slot == nullptr || ((_live || _liveFailed) && (_liveHasParameters || (!hasParameters && _host->renderState() == state)))) {
		return _live;
	}
	// FxPlug can render with an object that has no parameters. The object keeps its effect, and gets
	// another one when its parameters appear or the instance state is another one.
	const auto weak = std::make_shared<std::weak_ptr<NativeSlot::Live>>();
	auto host = std::make_shared<FxPlugHost>(self, slot->description().plan, slot->description().clips, hasParameters, state, slot->log(), [weak, slot] {
		if (const std::shared_ptr<NativeSlot::Live> live = weak->lock()) {
			bridge::guarded(slot->log(), "The sync", [&] { return InstanceActions::sync(live->effect()); });
		}
	});
	const std::int64_t object = _object;
	host->imageSize = [object] {
		const Point2D size = ImageSizes::shared().of(object);
		return size.x > 0.0 && size.y > 0.0 ? size : bridge::kReferenceSize;
	};
	if (hasParameters) {
		__weak FxGripOfxEffect *weakSelf = self;
		host->analyze = [weakSelf](bridge::AnalysisAsk ask) {
			FxGripOfxEffect *effect = weakSelf;
			return effect != nil ? [effect startAnalysis:std::move(ask)] : Error::make(ErrorCode::Unsupported, "The effect object is gone");
		};
	}
	std::unique_ptr<NativeSlot::Live> made;
	_liveFailed = !slot->create(host, made).ok();
	_liveHasParameters = hasParameters;
	if (_host) {
		_host->close();
	}
	_host = std::move(host);
	_live = std::move(made);
	*weak = _live;
	if (_live) {
		[self noteClipPreferences:_live->effect() log:slot->log()];
	}
	return _live;
}

- (void)noteClipPreferences:(ImageEffect&)effect log:(LogService&)log
{
	std::optional<ClipPreferences> answer;
	bridge::guarded(log, "The clip preferences", [&] {
		answer = InstanceActions::clipPreferences(effect);
		return Error::none();
	});
	if (answer && (!answer->components.empty() || !answer->depths.empty() || !answer->pixelAspects.empty() || answer->frameRate || answer->fieldOrder || answer->premultiplication)) {
		effect.host().logOnce("Left out: FxPlug takes no clip preferences, so the clips keep their format, rate and fields");
	}
}

/*! Starts a callback in which the parameters are open. */
- (void)openScope:(CallScope&)scope atTime:(CMTime)time writes:(BOOL)writes
{
	scope.host = _host.get();
	scope.frameDuration = _host ? _host->frameDuration() : kCMTimeInvalid;
	scope.time = time;
	scope.frame = bridge::frameOfTime(time, scope.frameDuration);
	scope.writes = writes;
}

- (void)pluginInstanceAddedToDocument
{
	[super pluginInstanceAddedToDocument];
	CallScope scope;
	// Motion takes no value until this callback returns. The writes then wait for the main queue.
	scope.writes = self.apiManager.paramSetAPIv5 != nil;
	[self liveWithParameters:YES];
}

// ---- changes ------------------------------------------------------------------------------------

- (void)change:(FxParameterId)parameterID atTime:(CMTime)time
{
	const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES];
	NativeSlot *slot = self.class.slot;
	const bridge::HostParameter *parameter = live ? slot->description().plan.byId(parameterID) : nullptr;
	if (parameter == nullptr) {
		return;
	}
	HostInstance& host = live->effect().host();
	const bool isClip = parameter->control == bridge::Control::Image;
	if (!isClip && (host.isWriting(parameter->declaration.id) || parameter->declaration.name == kInstanceStateParameterKey)) {
		// The report of the plug-in's own write.
		return;
	}
	CallScope scope;
	[self openScope:scope atTime:time writes:YES];
	InstanceChangedArgs change;
	change.isClip = isClip;
	change.name = isClip ? parameter->clip : parameter->declaration.name;
	change.reason = ChangeReason::UserEdited;
	change.time = scope.frame;
	{
		const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
		if (_analysis && _analysis->started()) {
			_waitingChanges.push_back(change);
			return;
		}
	}
	scope.change = &change;
	bridge::guarded(slot->log(), "The change", [&] { return InstanceActions::changed(live->effect(), change); });
}

- (BOOL)parameterChanged:(UInt32)parameterID atTime:(CMTime)time error:(NSError **)error
{
	if (![super parameterChanged:parameterID atTime:time error:error]) {
		return NO;
	}
	[self change:parameterID atTime:time];
	return YES;
}

- (BOOL)parameterClicked:(FxParameterId)parameterID
{
	const BOOL done = [super parameterClicked:parameterID];
	const id<FxCustomParameterActionAPI_v4> action = self.apiManager.customParameterActionAPIv4;
	[action startAction:self];
	[self change:parameterID atTime:action.currentTime];
	[action endAction:self];
	return done;
}

// ---- analysis -----------------------------------------------------------------------------------

- (Error)startAnalysis:(bridge::AnalysisAsk)ask
{
	const bridge::HostPlan& plan = self.class.slot->description().plan;
	const bridge::HostParameter* well = plan.well(ask.clip);
	const bool backward = ask.backward;
	const std::string clip = ask.clip;
	if (const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES]) {
		const HostInstance::PhaseScope phase(Phase::Geometry);
		ask.values = live->effect().snapshotAt({.time = ask.change.time});
	}
	{
		const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
		if (_analysis && _analysis->started()) {
			return Error::make(ErrorCode::WrongPhase, "An analysis runs already");
		}
		_analysis = std::make_shared<bridge::AnalysisSession>(std::move(ask));
	}
	NSError *error = nil;
	BOOL asked = NO;
	if (well == nullptr) {
		asked = backward ? [self startBackwardAnalysisAtLocation:kFxAnalysisLocation_GPU error:&error] : [self startForwardAnalysisAtLocation:kFxAnalysisLocation_GPU error:&error];
	} else {
		const UInt32 parameter = well->ids.front();
		asked = backward ? [self startBackwardAnalysisOfParameter:parameter atLocation:kFxAnalysisLocation_GPU error:&error] : [self startForwardAnalysisOfParameter:parameter atLocation:kFxAnalysisLocation_GPU error:&error];
	}
	if (asked) {
		return Error::none();
	}
	const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
	_analysis.reset();
	return Error::make(ErrorCode::HostCall, "FxPlug did not start the analysis").with("clip", clip).with("host", error.localizedDescription.UTF8String ?: "no reason");
}

- (std::shared_ptr<bridge::AnalysisSession>)analysis
{
	const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
	return _analysis;
}

- (BOOL)desiredAnalysisTimeRange:(CMTimeRange *)desiredRange forInputWithTimeRange:(CMTimeRange)inputTimeRange error:(NSError **)error
{
	if (![super desiredAnalysisTimeRange:desiredRange forInputWithTimeRange:inputTimeRange error:error]) {
		return NO;
	}
	const std::shared_ptr<bridge::AnalysisSession> session = [self analysis];
	if (session && desiredRange != NULL) {
		const bridge::AnalysisAsk& ask = session->ask();
		const CMTime frame = _host->frameDuration();
		CMTime start = CMTimeMultiplyByFloat64(frame, ask.first);
		CMTime end = CMTimeRangeGetEnd(inputTimeRange);
		start = CMTimeMaximum(start, inputTimeRange.start);
		if (ask.last >= ask.first) {
			end = CMTimeMinimum(end, CMTimeAdd(CMTimeMultiplyByFloat64(frame, ask.last), frame));
		}
		*desiredRange = CMTimeRangeFromTimeToTime(start, CMTimeMaximum(start, end));
	}
	return YES;
}

- (BOOL)setupAnalysisForTimeRange:(CMTimeRange)analysisRange frameDuration:(CMTime)frameDuration error:(NSError **)error
{
	if (![super setupAnalysisForTimeRange:analysisRange frameDuration:frameDuration error:error]) {
		return NO;
	}
	const std::shared_ptr<bridge::AnalysisSession> session = [self analysis];
	const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES];
	if (!session || !live) {
		self.class.slot->log().error("FxPlug analyzes a clip the effect did not ask for, and the frames go nowhere");
		return YES;
	}
	return YES;
}

/*! Runs the change again for the frames, once the first one tells the size of the image. */
- (void)startSession:(const std::shared_ptr<bridge::AnalysisSession>&)session geometry:(const FrameGeometry&)first
{
	const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES];
	if (!live || session->started()) {
		return;
	}
	NativeSlot *slot = self.class.slot;
	const CMTime duration = _host->frameDuration();
	bridge::AnalysisSession *frames = session.get();
	const std::shared_ptr<FxPlugHost> host = _host;
	FrameGeometry geometry = first;
	geometry.renderScale = {1, 1};
	const bool ofClip = slot->description().plan.well(session->ask().clip) == nullptr;
	// The image of a well tells nothing of the project's size.
	const RectI window{0, 0, static_cast<int>(std::lround(geometry.size.x)), static_cast<int>(std::lround(geometry.size.y))};
	const RenderSnapshot values = ofClip ? finished(session->ask().values, slot->description().plan, geometry, window) : session->ask().values;
	session->start([frames, live, slot, host, duration, geometry, ofClip, values] {
		@autoreleasepool {
			const InstanceChangedArgs change = frames->ask().change;
			CallScope scope;
			scope.frameDuration = duration;
			scope.time = CMTimeMultiplyByFloat64(duration, change.time);
			scope.frame = change.time;
			scope.change = &change;
			scope.analysis = frames;
			scope.snapshot = &values;
			// The image of a well has a size of its own.
			scope.geometry = ofClip ? &geometry : nullptr;
			bridge::guarded(slot->log(), "The analysis", [&] { return InstanceActions::changed(live->effect(), change); });
		}
	});
}

- (BOOL)analyzeFrame:(FxImageTile *)frame atTime:(CMTime)frameTime error:(NSError **)error
{
	const std::shared_ptr<bridge::AnalysisSession> session = [self analysis];
	if (!session) {
		return YES;
	}
	const FrameGeometry geometry = FrameGeometry::of(frame);
	NSError *unread = nil;
	const bridge::TileImage tile = bridge::readTile(frame, geometry, &unread);
	if (tile.pixels == nil) {
		if (error != NULL) {
			*error = unread;
		}
		return NO;
	}
	[self startSession:session geometry:geometry];
	if (self.class.slot->description().plan.well(session->ask().clip) == nullptr) {
		ImageSizes::shared().found(_object, geometry.size);
	}
	const FrameImage image = bridge::fullSizeImage(tile, geometry);
	session->deliver(image.view, bridge::frameOfTime(frameTime, _host->frameDuration()));
	return YES;
}

- (BOOL)cleanupAnalysis:(NSError **)error
{
	const std::shared_ptr<bridge::AnalysisSession> session = [self analysis];
	if (session) {
		session->finish(self.analysisState == kFxAnalysisState_AnalysisInterrupted);
		std::vector<InstanceChangedArgs> waiting;
		{
			const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
			_analysis.reset();
			waiting.swap(_waitingChanges);
		}
		if (!waiting.empty()) {
			dispatch_async(dispatch_get_main_queue(), ^{
				[self runWaitingChanges:waiting];
			});
		}
	}
	return [super cleanupAnalysis:error];
}

- (void)runWaitingChanges:(const std::vector<InstanceChangedArgs>&)changes
{
	const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES];
	if (!live) {
		return;
	}
	for (const InstanceChangedArgs& change : changes) {
		CallScope scope;
		[self openScope:scope atTime:CMTimeMultiplyByFloat64(_host->frameDuration(), change.time) writes:NO];
		scope.change = &change;
		bridge::guarded(self.class.slot->log(), "The change", [&] { return InstanceActions::changed(live->effect(), change); });
	}
}

// ---- the state ----------------------------------------------------------------------------------

- (BOOL)pluginCoder:(NSCoder *)coder atTime:(CMTime)renderTime quality:(FxQuality)qualityLevel error:(NSError **)error
{
	const std::shared_ptr<NativeSlot::Live> live = [self liveWithParameters:YES];
	if (!live) {
		if (error != NULL) {
			*error = FxGripOfxError(Error::make(ErrorCode::Failed, "The effect was not created"));
		}
		return NO;
	}
	CallScope scope;
	[self openScope:scope atTime:renderTime writes:NO];
	const Error failed = bridge::guarded(self.class.slot->log(), "Reading the parameters", [&] {
		const HostInstance::PhaseScope phase(Phase::Geometry);
		const Bytes bytes = live->effect().snapshotAt({.time = scope.frame, .draft = qualityLevel == kFxQuality_LOW}).encode();
		[coder encodeObject:[NSData dataWithBytes:bytes.data() length:bytes.size()] forKey:kSnapshotKey];
		// A render object without parameters gets the instance state here.
		const std::string state = InstanceActions::stateText(live->effect());
		[coder encodeObject:[NSData dataWithBytes:state.data() length:state.size()] forKey:kInstanceStateKey];
		[coder encodeInt64:self->_object forKey:kObjectKey];
		[coder encodeInt64:scope.frameDuration.value forKey:kFrameValueKey];
		[coder encodeInt32:scope.frameDuration.timescale forKey:kFrameScaleKey];
		return Error::none();
	});
	if (failed && error != NULL) {
		*error = FxGripOfxError(failed);
	}
	return failed.ok();
}

/*! The frames the effect names. For an effect that reads other frames and names none, the frames it reads
    in a trial render, kept until the state changes. */
- (std::optional<ClipFrames>)framesOf:(FxGripOfxCall&)call
{
	ImageEffect& effect = call.live->effect();
	std::optional<ClipFrames> answer = InstanceActions::framesNeeded(effect, call.snapshot.info().time, call.snapshot);
	const NativeSlot::Description& description = *call.description;
	const bool temporal = description.effect.temporalAccess || std::any_of(description.clips.begin(), description.clips.end(), [](const ClipDeclaration& clip) { return clip.temporalAccess; });
	if (answer || !temporal) {
		return answer;
	}
	if (!description.effect.cpuRender) {
		effect.host().logOnce("The effect names no frames and has no CPU render to find them with, so it gets the current one alone");
		return answer;
	}
	const Bytes state = call.snapshot.encode();
	{
		const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
		if (_framesRead && _framesState == state) {
			return _framesRead;
		}
	}
	answer = InstanceActions::framesRead(effect, call.snapshot);
	const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
	_framesState = state;
	_framesRead = answer;
	return answer;
}

/*! Reads the state and the list of images, and answers from them until the call ends. */
- (Error)open:(FxGripOfxCall&)call coder:(NSCoder *)coder atTime:(CMTime)renderTime
{
	call.description = &self.class.slot->description();
	Error error;
	if (!readState(coder, call.snapshot, call.scope.frameDuration, error)) {
		return error;
	}
	call.object = [coder decodeInt64ForKey:kObjectKey];
	call.scope.time = renderTime;
	call.scope.frame = call.snapshot.info().time;
	call.scope.snapshot = &call.snapshot;
	NSData *state = [coder decodeObjectOfClass:NSData.class forKey:kInstanceStateKey];
	{
		const std::lock_guard<std::recursive_mutex> lock(_liveMutex);
		call.live = [self liveWithParameters:self.addedParameters || self.addedToDocument state:std::string(static_cast<const char*>(state.bytes), state.length)];
		call.host = _host;
	}
	if (!call.live) {
		return Error::make(ErrorCode::Failed, "The effect was not created");
	}
	call.requests = requestsFor(*call.description, call.live->effect(), call.snapshot, [self framesOf:call]);
	return Error::none();
}

/*! Takes the geometry of the images into the state. */
- (std::vector<Delivered>)place:(FxGripOfxCall&)call geometry:(FrameGeometry&)geometry sources:(NSArray<FxImageTile *> *)sources destination:(FxImageTile *)destination window:(FxRect)window
{
	std::vector<Delivered> tiles = deliveredTiles(call.requests, sources);
	geometry = FrameGeometry::of(mainImage(tiles, destination));
	ImageSizes::shared().found(call.object, geometry.size);
	call.snapshot = finished(call.snapshot, call.description->plan, geometry, geometry.bounds(destination, window));
	call.scope.geometry = &geometry;
	for (const Delivered& each : tiles) {
		if (hasImage(each.tile)) {
			call.scope.clips.try_emplace(each.request.clip, geometry.canonical(each.tile.imageSpaceBounds));
		}
	}
	call.scope.clips[kClipOutput] = geometry.canonical(destination.imageSpaceBounds);
	return tiles;
}

- (BOOL)run:(const char *)what error:(NSError **)error work:(Error (^NS_NOESCAPE)(void))work
{
	const Error failed = bridge::guarded(self.class.slot->log(), what, [&] { return work(); });
	if (failed && error != NULL) {
		*error = FxGripOfxError(failed);
	}
	return failed.ok();
}

- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest *> **)inputImageRequests pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime error:(NSError **)error
{
	NSMutableArray<FxImageTileRequest *> *requests = [NSMutableArray new];
	const BOOL done = [self run:"Naming the images" error:error work:^Error {
		FxGripOfxCall call;
		if (Error e = [self open:call coder:pluginCoder atTime:renderTime]) {
			return e;
		}
		for (const Request& each : call.requests) {
			// FxGrip finds the wells through the parameters of this object, and an object of the render can
			// have none.
			if (!each.asked && [self.parameters[@(each.parameter)] isKindOfClass:FxGripImageRefParameter.class]) {
				continue;
			}
			const CMTime time = call.host->timeOfFrame(each.frame);
			const FxImageTileRequestSource source = each.parameter == 0 ? kFxImageTileRequestSourceEffectClip : kFxImageTileRequestSourceParameter;
			[requests addObject:[FxImageTileRequest.alloc initWithSource:source time:time includeFilters:YES parameterID:each.parameter]];
		}
		return Error::none();
	}];
	*inputImageRequests = requests;
	return done;
}

- (BOOL)destinationImageRect:(FxRect *)destinationImageRect sourceImages:(NSArray<FxImageTile *> *)sourceImages destinationImage:(FxImageTile *)destinationImage pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime error:(NSError **)outError
{
	return [self run:"The region of definition" error:outError work:^Error {
		FxGripOfxCall call;
		if (Error e = [self open:call coder:pluginCoder atTime:renderTime]) {
			return e;
		}
		FrameGeometry geometry;
		const std::vector<Delivered> tiles = [self place:call geometry:geometry sources:sourceImages destination:destinationImage window:destinationImage.imagePixelBounds];
		const RenderInfo& info = call.snapshot.info();
		const std::optional<RectD> answer = InstanceActions::regionOfDefinition(call.live->effect(), {.time = info.time, .renderScale = info.renderScale}, call.snapshot);
		RectD region{0, 0, geometry.size.x, geometry.size.y};
		if (answer) {
			region = *answer;
			// An unlimited region is as large as the project.
			constexpr double kUnlimited = 1.0e6;
			region.x1 = region.x1 < -kUnlimited ? 0.0 : region.x1;
			region.y1 = region.y1 < -kUnlimited ? 0.0 : region.y1;
			region.x2 = region.x2 > kUnlimited ? geometry.size.x : region.x2;
			region.y2 = region.y2 > kUnlimited ? geometry.size.y : region.y2;
		} else if (call.description->context == EffectKind::Transition || call.description->context == EffectKind::General) {
			// OpenFX's default is the union of the clips the context requires.
			for (const Delivered& each : tiles) {
				const auto clip = std::find_if(call.description->clips.begin(), call.description->clips.end(), [&](const ClipDeclaration& c) { return c.name == each.request.clip; });
				if (hasImage(each.tile) && clip != call.description->clips.end() && !clip->optional) {
					const RectD one = geometry.canonical(each.tile.imageSpaceBounds);
					region = {std::min(region.x1, one.x1), std::min(region.y1, one.y1), std::max(region.x2, one.x2), std::max(region.y2, one.y2)};
				}
			}
		}
		if (call.description->generator) {
			// The image's size is the project's, and a render finds it nowhere else. The render leaves what is
			// outside the region empty.
			region = {0, 0, geometry.size.x, geometry.size.y};
		}
		FxRect rect = geometry.pixels(destinationImage, region);
		// FxPlug takes no empty image.
		rect.right = std::max(rect.right, rect.left + 1);
		rect.top = std::max(rect.top, rect.bottom + 1);
		*destinationImageRect = rect;
		return Error::none();
	}];
}

- (BOOL)sourceTileRect:(FxRect *)sourceTileRect sourceImageIndex:(NSUInteger)sourceImageIndex sourceImages:(NSArray<FxImageTile *> *)sourceImages destinationTileRect:(FxRect)destinationTileRect destinationImage:(FxImageTile *)destinationImage pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime error:(NSError **)outError
{
	return [self run:"The regions of interest" error:outError work:^Error {
		if (sourceImageIndex >= sourceImages.count) {
			return Error::make(ErrorCode::BadIndex, "FxPlug asks for the region of an image it does not name");
		}
		FxImageTile *source = sourceImages[sourceImageIndex];
		*sourceTileRect = source.imagePixelBounds;
		FxGripOfxCall call;
		if (Error e = [self open:call coder:pluginCoder atTime:renderTime]) {
			return e;
		}
		FrameGeometry geometry;
		const std::vector<Delivered> tiles = [self place:call geometry:geometry sources:sourceImages destination:destinationImage window:destinationTileRect];
		const auto found = std::find_if(tiles.begin(), tiles.end(), [&](const Delivered& each) { return each.tile == source; });
		if (found == tiles.end()) {
			return Error::none();
		}
		const std::string& name = found->request.clip;
		const auto clip = std::find_if(call.description->clips.begin(), call.description->clips.end(), [&](const ClipDeclaration& c) { return c.name == name; });
		if (!call.description->effect.tiles || (clip != call.description->clips.end() && !clip->tiles)) {
			return Error::none();
		}
		const RenderInfo& info = call.snapshot.info();
		RectD region = geometry.canonical(info.renderWindow);
		const std::optional<ClipRegions> answer = InstanceActions::regionsOfInterest(call.live->effect(), {.time = info.time, .renderScale = info.renderScale, .regionOfInterest = region}, call.snapshot);
		if (answer) {
			if (const auto stated = answer->find(name); stated != answer->end()) {
				region = stated->second;
			}
		}
		const RectD whole = geometry.canonical(source.imageSpaceBounds);
		region = {std::max(region.x1, whole.x1), std::max(region.y1, whole.y1), std::min(region.x2, whole.x2), std::min(region.y2, whole.y2)};
		const FxRect image = source.imagePixelBounds;
		if (region.x2 <= region.x1 || region.y2 <= region.y1) {
			// The render reads nothing of this image. FxPlug takes no empty tile.
			(*sourceTileRect).right = image.left + 1;
			(*sourceTileRect).top = image.bottom + 1;
			return Error::none();
		}
		*sourceTileRect = intersection(geometry.pixels(source, region), image);
		return Error::none();
	}];
}

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage sourceImages:(NSArray<FxImageTile *> *)sourceImages pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime error:(NSError **)outError
{
	return [self run:"Render" error:outError work:^Error {
		FxGripOfxCall call;
		if (Error e = [self open:call coder:pluginCoder atTime:renderTime]) {
			return e;
		}
		FrameGeometry geometry;
		const std::vector<Delivered> tiles = [self place:call geometry:geometry sources:sourceImages destination:destinationImage window:destinationImage.tilePixelBounds];
		ImageEffect& effect = call.live->effect();
		if (call.description->generator) {
			const RenderInfo& whole = call.snapshot.info();
			if (const std::optional<RectD> region = InstanceActions::regionOfDefinition(effect, {.time = whole.time, .renderScale = whole.renderScale}, call.snapshot)) {
				const RectI drawn = geometry.bounds(destinationImage, geometry.pixels(destinationImage, *region));
				const RectI& tile = whole.renderWindow;
				const RectI window{std::max(tile.x1, drawn.x1), std::max(tile.y1, drawn.y1), std::min(tile.x2, drawn.x2), std::min(tile.y2, drawn.y2)};
				if (window.empty()) {
					NSError *unwritten = nil;
					const bridge::TileImage empty = bridge::makeTile(destinationImage, geometry, &unwritten);
					return empty.pixels != nil && [empty.pixels writeToTile:destinationImage error:&unwritten] ? Error::none() : Error::make(ErrorCode::HostCall, "The output image was not written");
				}
				call.snapshot = finished(call.snapshot, call.description->plan, geometry, window);
			}
		}
		const RenderInfo& info = call.snapshot.info();
		const auto hostFailed = [](const char* what, NSError *cause) { return Error::make(ErrorCode::HostCall, what).with("host", cause != nil ? std::string(cause.localizedDescription.UTF8String) : std::string()); };

		NSError *failure = nil;
		const bridge::TileImage output = bridge::makeTile(destinationImage, geometry, &failure);
		if (output.pixels == nil) {
			return hostFailed("The output image has no pixels", failure);
		}
		const std::optional<Identical> identical = identityOf(*call.description, effect, call.snapshot);
		if (identical) {
			const auto same = std::find_if(tiles.begin(), tiles.end(), [&](const Delivered& each) { return each.request.clip == identical->clip && std::abs(each.request.frame - *identical->time) < 1e-3 && each.tile.ioSurface != nil; });
			if (same != tiles.end()) {
				const bridge::TileImage input = bridge::readTile(same->tile, geometry, &failure);
				if (input.pixels == nil) {
					return hostFailed("An input image has no pixels", failure);
				}
				bridge::copyPixels(input, output);
				if (![output.pixels writeToTile:destinationImage error:&failure]) {
					return hostFailed("The output image was not written", failure);
				}
				return Error::none();
			}
		}

		id<MTLCommandQueue> queue = call.description->effect.metalRender ? [FxGripMTLDeviceCache commandQueueForImageTile:destinationImage] : nil;
		struct Return {
			id<MTLCommandQueue> queue;
			~Return()
			{
				if (queue != nil) {
					[FxGripMTLDeviceCache returnCommandQueue:queue];
				}
			}
		} giveBack{queue};
		if (queue == nil && !call.description->effect.cpuRender) {
			return Error::make(ErrorCode::MissingHostFeature, "The effect renders on Metal alone, and the image has no device");
		}

		FrameImages images;
		images.output = bridge::frameImage(output, {}, geometry, queue);
		for (const Delivered& each : tiles) {
			if (each.tile.ioSurface == nil || !hasImage(each.tile)) {
				continue;
			}
			const bridge::TileImage input = bridge::readTile(each.tile, geometry, &failure);
			if (input.pixels == nil) {
				return hostFailed("An input image has no pixels", failure);
			}
			const auto clip = std::find_if(call.description->clips.begin(), call.description->clips.end(), [&](const ClipDeclaration& c) { return c.name == each.request.clip; });
			FrameImage image = bridge::frameImage(input, clip->components, geometry, queue);
			image.clip = each.request.clip;
			image.time = each.request.frame;
			images.inputs.push_back(std::move(image));
		}

		RenderArgs args;
		args.time = info.time;
		args.renderScale = info.renderScale;
		args.renderWindow = info.renderWindow;
		args.draft = info.draft;
		args.gpu = queue != nil ? GpuApi::Metal : GpuApi::None;
		args.gpuQueue = (__bridge void*)queue;
		if (Error e = InstanceActions::render(effect, call.snapshot, args, images)) {
			return e;
		}
		if (queue != nil) {
			// The effect's work is on the queue. A last empty buffer ends after it.
			id<MTLCommandBuffer> last = [queue commandBuffer];
			[last commit];
			[last waitUntilCompleted];
		}
		if (![output.pixels writeToTile:destinationImage error:&failure]) {
			return hostFailed("The output image was not written", failure);
		}
		return Error::none();
	}];
}

@end
