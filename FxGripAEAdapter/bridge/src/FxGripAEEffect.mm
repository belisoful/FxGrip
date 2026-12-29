// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxGripAEEffect.h"

#import "FxGripAERowView.h"
#include "Module.hpp"
#include "RemoteWindow.hpp"
#include "Render.hpp"

#include <aegrip/ae/host/SystemServices.hpp>

#include <algorithm>
#include <atomic>
#include <map>
#include <mutex>

using namespace aegrip;
using namespace aegrip::fxplug;

namespace {

NSString *const kRenderStateKey = @"aegrip";
/*! The key of the applied effect in the record of FxGrip's own parameter. */
NSString *const kInstanceKey = @"aegrip";

/*! What the project keeps of an applied effect besides its parameters. */
struct StoredInstance {
	/*! The parameters the effect had. One that is not here came with a later version. */
	std::vector<std::uint32_t> parameters;
	Bytes instance;

	Bytes encode() const
	{
		Bytes out;
		ByteWriter writer(out);
		writer.raw("AEFX");
		writer.u16(1);
		writer.u32(static_cast<std::uint32_t>(parameters.size()));
		for (const std::uint32_t id : parameters) {
			writer.u32(id);
		}
		writer.bytes(instance);
		return out;
	}
	static std::optional<StoredInstance> decode(id value)
	{
		const Bytes in = [value isKindOfClass:NSData.class] ? toBytes(value) : Bytes();
		ByteReader reader(in);
		StoredInstance out;
		std::uint16_t version = 0;
		std::uint32_t count = 0;
		if (!reader.magic("AEFX") || !reader.u16(version) || version != 1 || !reader.u32(count)) {
			return std::nullopt;
		}
		for (std::uint32_t i = 0; i < count; ++i) {
			if (!reader.u32(out.parameters.emplace_back())) {
				return std::nullopt;
			}
		}
		return reader.bytes(out.instance) ? std::optional(out) : std::nullopt;
	}
};

/*! The record of an applied effect in the value of FxGrip's parameter data. */
id storedRecord(id value)
{
	id record = [value isKindOfClass:NSDictionary.class] ? ((NSDictionary *)value)[@(kParameterDataId)] : nil;
	return [record isKindOfClass:NSDictionary.class] ? ((NSDictionary *)record)[kInstanceKey] : nil;
}

/*! The flat form of an instance with another identifier. "AEFX" and a version of two bytes come before it, and the
    identifier has its length in four bytes in front. */
Bytes withIdentifier(const Bytes &flat, const std::string &identifier)
{
	constexpr std::size_t kStart = 6;
	std::uint32_t length = 0;
	ByteReader(std::span(flat).subspan(kStart)).u32(length);
	Bytes out(flat.begin(), flat.begin() + kStart);
	ByteWriter(out).str(identifier);
	out.insert(out.end(), flat.begin() + static_cast<std::ptrdiff_t>(kStart + 4 + length), flat.end());
	return out;
}

struct LiveEffects {
	std::mutex mutex;
	std::map<std::string, __weak FxGripAEEffect *> effects;
};

LiveEffects &liveEffects()
{
	static LiveEffects &shared = *new LiveEffects;
	return shared;
}

/*! The commands whose failure the user hears of. The others run without the user's doing. */
bool isAskedByTheUser(Command command)
{
	return command == Command::UserChangedParam || command == Command::Options || command == Command::Event;
}

}  // namespace

@implementation FxGripAEEffect {
	Module *_module;
	std::shared_ptr<const EffectDeclaration> _declaration;
	/*! Held while the data is found, and never during a call of the host. */
	std::mutex _loadLock;
	std::mutex _dataLock;
	/*! Whether the effect took its data from its document. AEGrip hears of the effect's end only then. */
	bool _isLoaded;
	bool _waitsForHost; // in the document, before the host takes values
	Bytes _instance;
	/*! Stands in for an effect that no document holds yet, such as the one behind a thumbnail. */
	Bytes _temporaryInstance;
	/*! The values the effect wrote, which the host reports as changes of the user. */
	std::map<std::uint32_t, HostValue> _written;
	std::atomic<int> _running;
	std::atomic<bool> _retriesParameterUI;
	/*! What the viewer says about the layer. */
	CGSize _viewerSize;
	double _viewerPixelAspect;
	NSHashTable<NSView *> *_rowViews;
}

+ (id)registeredPlugInInformation:(id<FxGripRegisteringGroups>)groupRegistrar
{
	Module *module = moduleOf(self);
	const auto declaration = module == nullptr ? nullptr : module->declaration();
	if (declaration == nullptr) {
		return @[];
	}
	const EffectDescriptor &effect = declaration->descriptor();
	NSString *ownGroup = groupName();
	NSString *category = toNSString(effect.category.empty() ? effect.name : effect.category);
	NSNumber *version = @(effect.version.major * 1000 + std::min(effect.version.minor, 9u) * 100 + std::min(effect.version.bugfix, 9u) * 10);
	NSMutableDictionary *plugin = [@{
		kProPlugPlugIn_ClassNameProperty : NSStringFromClass(self),
		kProPlugPlugIn_DisplayNameProperty : toNSString(effect.name),
		kProPlugPlugIn_GroupUUIDProperty : ownGroup != nil ? groupUuid() : stableUuid("group\n" + effect.category),
		kProPlugPlugInX_RegGroupNameProperty : ownGroup != nil ? ownGroup : category,
		kProPlugPlugIn_InfoStringProperty : toNSString(effect.about.empty() ? effect.name : effect.about),
		kProPlugPlugIn_ProtocolNamesProperty : @[ @"FxFilter" ],
		kProPlugPlugIn_UuidProperty : module->uuid(),
		kProPlugPlugIn_VersionProperty : version,
		kProPlugPlugInX_ManagedParameterDataProperty : @YES,
		// The identifier of FxGrip's instance record belongs to AEGrip's instance channel.
		kProPlugPlugInX_ManagedMetaProperty : @NO,
	} mutableCopy];
	if (!effect.drawsOverlay) {
		return plugin;
	}
	plugin[kProPlugPlugInX_OSCUUIDsProperty] = @[ module->overlayUuid() ];
	NSDictionary *overlay = @{
		kProPlugPlugIn_ClassNameProperty : @(module->overlayClassName().c_str()),
		kProPlugPlugIn_DisplayNameProperty : [toNSString(effect.name) stringByAppendingString:@" Control"],
		kProPlugPlugIn_GroupUUIDProperty : plugin[kProPlugPlugIn_GroupUUIDProperty],
		kProPlugPlugIn_InfoStringProperty : plugin[kProPlugPlugIn_InfoStringProperty],
		kProPlugPlugIn_ProtocolNamesProperty : @[ @"FxOnScreenControl" ],
		kProPlugPlugIn_UuidProperty : module->overlayUuid(),
		kProPlugPlugIn_VersionProperty : version,
	};
	return @[ plugin, overlay ];
}

+ (FxGripAEEffect *)effectWithInstanceIdentifier:(const std::string &)identifier
{
	const std::lock_guard lock(liveEffects().mutex);
	const auto found = liveEffects().effects.find(identifier);
	return found == liveEffects().effects.end() ? nil : found->second;
}

+ (Bytes)storedInstanceInParameterData:(id)value
{
	const auto stored = StoredInstance::decode(storedRecord(value));
	return stored ? stored->instance : Bytes();
}

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self == nil) {
		return nil;
	}
	_module = moduleOf(self.class);
	_declaration = _module == nullptr ? nullptr : _module->declaration();
	if (_declaration == nullptr) {
		return nil;
	}
	_viewerPixelAspect = 1;
	_rowViews = [NSHashTable weakObjectsHashTable];
	const EffectDescriptor &effect = _declaration->descriptor();
	self.variesWhenParamsAreStatic = effect.variesOverTime;
	self.changesOutputSize = effect.expandsOutput;
	self.mayRemapTime = effect.readsOtherTimes;
	// Adobe's effects work on the values of the display, and not on linear light.
	self.desiredProcessingColorInfo = kFxImageColorInfo_RGB_GAMMA_VIDEO;
	return self;
}

- (void)dealloc
{
	if (_declaration == nullptr || !_isLoaded) {
		return;
	}
	try {
		const Instance instance = Instance::restore(_instance, _declaration->descriptor().sequenceType);
		{
			const std::lock_guard lock(liveEffects().mutex);
			const auto found = liveEffects().effects.find(instance.id());
			if (found != liveEffects().effects.end() && found->second == nil) {
				liveEffects().effects.erase(found);
			}
		}
		LastInput::forget(instance.id());
		_declaration->sequenceDestroyed(instance);
	} catch (...) {
		systemLog().error(_declaration->descriptor().name + ": " + caught().describe());
	}
}

- (std::shared_ptr<const EffectDeclaration>)declaration
{
	return _declaration;
}

#pragma mark Parameters

- (BOOL)addParametersWithGroupID:(FxParameterId)groupID error:(NSError **)error
{
	// FxGrip's own parameters come first. FxPlug refuses the parameter data after the end of a group.
	const BOOL added = [super addParametersWithGroupID:groupID error:error];
	if (groupID != kFxParameterId_TopLevelGroup) {
		return added;
	}
	// A project has the same parameters in Motion and in Final Cut Pro, whichever has a scene.
	const Error failed = addParameters(self.apiManager, _declaration->params(), hostProfile(true), _declaration->descriptor());
	if (failed) {
		systemLog().error(_declaration->descriptor().name + ": " + failed.describe());
		if (error != NULL) {
			*error = toNSError(failed);
		}
		return NO;
	}
	return added;
}

- (Class)classForCustomParameterID:(UInt32)parameterID
{
	const ParamSpec *spec = _module->specOf(parameterID);
	return spec != nullptr && spec->type == ParamType::Arbitrary ? FxGripAEValue.class : [super classForCustomParameterID:parameterID];
}

- (NSSet<Class> *)classesForCustomParameterID:(UInt32)parameterID
{
	return [self.class valueClassesOfParameter:parameterID module:_module] ?: [super classesForCustomParameterID:parameterID];
}

+ (NSSet<Class> *)valueClassesOfParameter:(UInt32)parameterID module:(Module *)module
{
	const ParamSpec *spec = module->specOf(parameterID);
	return spec != nullptr && spec->type == ParamType::Arbitrary ? [NSSet setWithObjects:FxGripAEValue.class, NSData.class, NSString.class, nil] : nil;
}

- (NSView *)createViewForParameterID:(UInt32)parameterID
{
	const ParamSpec *spec = _module->specOf(parameterID);
	if (spec == nullptr || !spec->hasControl()) {
		return [super createViewForParameterID:parameterID];
	}
	return [[FxGripAERowView alloc] initWithEffect:self parameter:*spec];
}

- (BOOL)parameterChanged:(UInt32)paramID atTime:(CMTime)time error:(NSError **)error
{
	const ParamSpec *spec = _module->specOf(paramID);
	if (spec != nullptr && ![self isOwnChangeOfParameter:*spec atTime:time]) {
		if (spec->notifies && spec->type != ParamType::Button) {
			[self notifyChangeOfParameter:*spec atTime:time];
		}
		[self updateParameterUI];
	}
	[self redrawRowViews];
	return [super parameterChanged:paramID atTime:time error:error];
}

- (BOOL)parameterClicked:(FxParameterId)parameterID
{
	const BOOL done = [super parameterClicked:parameterID];
	const ParamSpec *spec = _module->specOf(static_cast<UInt32>(parameterID));
	const bool isOptions = parameterID == static_cast<FxParameterId>(kOptionsButtonId) && _declaration->descriptor().optionsDialog;
	if (!isOptions && (spec == nullptr || spec->type != ParamType::Button)) {
		return done;
	}
	FxGripOOBParameterAccess *access = [self startContextFlush];
	const CMTime now = access.currentTime;
	if (isOptions) {
		const auto &declaration = _declaration;
		[self runCommand:Command::Options apis:self.apiManager atTime:now hook:[&declaration](EditHost &host, Instance &instance) {
			std::string message;
			const Error failed = declaration->effect().options(instance, message);
			if (!message.empty()) {
				host.showMessage(message);
			}
			return failed;
		}];
	} else {
		[self notifyChangeOfParameter:*spec atTime:now];
	}
	[self updateParameterUI];
	access.active = NO;
	return done;
}

- (void)notifyChangeOfParameter:(const ParamSpec &)spec atTime:(CMTime)time
{
	const auto &declaration = _declaration;
	const ParameterId changed = spec.id;
	[self runCommand:Command::UserChangedParam apis:self.apiManager atTime:time hook:[&declaration, changed](EditHost &host, Instance &instance) {
		ParamChange change(changed, instance, declaration->params(), host);
		return declaration->paramChanged(change);
	}];
}

/*! Whether the host reports a value the effect wrote itself. An Adobe host does not. */
- (BOOL)isOwnChangeOfParameter:(const ParamSpec &)spec atTime:(CMTime)time
{
	HostValue written;
	{
		const std::lock_guard lock(_dataLock);
		const auto found = _written.find(hostIdOf(spec));
		if (found == _written.end()) {
			return _running > 0;
		}
		written = found->second;
		if (_running == 0) {
			_written.erase(found);
		}
	}
	HostValue now;
	return _running > 0 || (!readHost(self.apiManager.paramGetAPIv6, spec, time, now) && now == written);
}

- (void)updateParameterUI
{
	if (!_declaration->descriptor().updatesParameterUI) {
		return;
	}
	const auto &declaration = _declaration;
	__block bool isIncomplete = false;
	bool *incomplete = &isIncomplete;
	[self runCommand:Command::UpdateParamsUI apis:self.apiManager atTime:[self currentHostTime] hook:[&declaration, incomplete](EditHost &host, Instance &instance) {
		ParamAppearance appearance(declaration->params(), host);
		const Error failed = declaration->updateParamsUI(appearance, instance);
		*incomplete = host.wantsDynamicParameters();
		return failed;
	}];
	// Final Cut Pro has no interface for names and menus until its callback for a new effect returns.
	if (isIncomplete && !_retriesParameterUI.exchange(true)) {
		__weak FxGripAEEffect *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			FxGripAEEffect *effect = weakSelf;
			if (effect != nil) {
				FxGripOOBParameterAccess *access = [effect startContext];
				[effect updateParameterUI];
				access.active = NO;
			}
		});
	}
}

- (void)controlDidWrite
{
	[self updateParameterUI];
	[self redrawRowViews];
}

- (void)addRowView:(NSView *)view
{
	[_rowViews addObject:view];
}

- (void)redrawRowViews
{
	__weak FxGripAEEffect *weakSelf = self;
	dispatch_async(dispatch_get_main_queue(), ^{
		FxGripAEEffect *effect = weakSelf;
		if (effect != nil) {
			for (NSView *view in effect->_rowViews) {
				view.needsDisplay = YES;
			}
		}
	});
}

- (CMTime)currentHostTime
{
	const CMTime now = [self.apiManager.customParameterActionAPIv4 currentTime];
	return CMTIME_IS_NUMERIC(now) ? now : LayerTiming::read(self.apiManager).origin;
}

#pragma mark Applied Effect

- (BOOL)runCommand:(Command)command apis:(id<FxGripAPIAccessing>)apis atTime:(CMTime)time hook:(const FxGripAEHook &)hook
{
	const std::string &name = _declaration->descriptor().name;
	Instance instance = [self instanceOfDocument];
	EditHost::Context context;
	context.apis = apis;
	context.declaration = _declaration;
	context.now = CMTIME_IS_NUMERIC(time) ? time : kCMTimeZero;
	const CGSize size = self.layerImageSize;
	context.imageSize = {size.width, size.height};
	context.pixelAspect = [self layerPixelAspect];
	context.instanceId = instance.id();
	__unsafe_unretained FxGripAEEffect *effect = self;
	context.writes = [effect](const ParamSpec &spec, const HostValue &value) { [effect rememberValue:value ofParameter:spec]; };

	Error failed;
	std::string message;
	++_running;
	try {
		const WindowOwner owner(self);
		EditHost host(std::move(context));
		_declaration->effect().command({command, 0, nullptr});
		failed = hook(host, instance);
		message = host.message();
	} catch (...) {
		failed = caught();
	}
	--_running;
	if (!failed || failed.isCancellation()) {
		[self keepInstance:instance];
	}
	if (failed && !failed.isCancellation()) {
		systemLog().error(name + ": " + failed.describe());
		if (isAskedByTheUser(command)) {
			message = failed.message() + (failed.developerMessage().empty() ? "" : " (" + failed.developerMessage() + ")");
		}
	}
	if (!message.empty()) {
		UserInterface::shared().showMessage(name, message);
	}
	return !failed;
}

- (CGSize)layerImageSize
{
	const CGSize rendered = self.imageSize;
	if (rendered.width > 0 && rendered.height > 0) {
		return rendered;
	}
	const std::lock_guard lock(_dataLock);
	return _viewerSize.width > 0 && _viewerSize.height > 0 ? _viewerSize : CGSizeMake(1920, 1080);
}

- (double)layerPixelAspect
{
	if (self.imageSize.width > 0) {
		return self.imagePixelAspect;
	}
	const std::lock_guard lock(_dataLock);
	return _viewerPixelAspect;
}

- (void)noteViewerSize:(CGSize)size pixelAspect:(double)pixelAspect
{
	const std::lock_guard lock(_dataLock);
	_viewerSize = size;
	_viewerPixelAspect = pixelAspect > 0 ? pixelAspect : 1;
}

- (void)rememberValue:(const HostValue &)value ofParameter:(const ParamSpec &)spec
{
	const std::lock_guard lock(_dataLock);
	_written[hostIdOf(spec)] = value;
}

- (Instance)instanceOfDocument
{
	const Bytes stored = [self storedInstance];
	Instance instance = Instance::restore(stored, _declaration->descriptor().sequenceType);
	// The identifier was made this effect's own when the document got it.
	instance.confirmId();
	return instance;
}

- (Bytes)storedInstance
{
	BOOL isInDocument = self.addedToDocument;
	{
		const std::lock_guard lock(_dataLock);
		isInDocument = isInDocument && !_waitsForHost;
		if (_isLoaded) {
			return _instance;
		}
		if (!isInDocument && !_temporaryInstance.empty()) {
			return _temporaryInstance;
		}
	}
	if (isInDocument) {
		[self loadInstance];
		// A render asked first, so nothing else writes the data to the document.
		__weak FxGripAEEffect *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf startContextFlush].active = NO;
		});
		const std::lock_guard lock(_dataLock);
		return _instance;
	}
	if (const auto stored = [self storedInstanceOfHost]) {
		return stored->instance;
	}
	const std::lock_guard lock(_dataLock);
	if (_temporaryInstance.empty()) {
		_temporaryInstance = Instance::create(_declaration->descriptor().sequenceType).flatten();
	}
	return _temporaryInstance;
}

- (std::optional<StoredInstance>)storedInstanceOfHost
{
	NSObject<NSSecureCoding, NSCopying> *value = nil;
	[self.apiManager.paramGetAPIv6 getCustomParameterValue:&value fromParameter:kParameterDataId atTime:kCMTimeZero];
	return StoredInstance::decode(storedRecord(value));
}

- (void)keepInstance:(const Instance &)instance
{
	StoredInstance stored;
	stored.instance = instance.flatten();
	for (const ParamSpec &spec : _declaration->params().specs()) {
		stored.parameters.push_back(hostIdOf(spec));
	}
	{
		const std::lock_guard lock(_dataLock);
		if (!_isLoaded) {
			_temporaryInstance = stored.instance;
			return;
		}
		_instance = stored.instance;
	}
	{
		const std::lock_guard lock(liveEffects().mutex);
		liveEffects().effects[instance.id()] = self;
	}
	[self.parameterData setObject:toNSData(stored.encode()) forKey:kInstanceKey toParameter:kParameterDataId];
}

/*! Takes the applied effect's data from the document, or makes it. */
- (void)loadInstance
{
	const auto &declaration = _declaration;
	const std::shared_ptr<const FlatType> type = declaration->descriptor().sequenceType;
	std::optional<StoredInstance> stored = StoredInstance::decode([self.parameterData objectForKey:kInstanceKey fromParameter:kParameterDataId]);
	if (!stored) {
		stored = [self storedInstanceOfHost];
	}
	std::string former;
	bool isCopy = false;
	{
		const std::lock_guard loading(_loadLock);
		Bytes temporary;
		{
			const std::lock_guard lock(_dataLock);
			if (_isLoaded) {
				return;
			}
			temporary = _temporaryInstance;
		}
		Error problem;
		Instance instance = stored ? Instance::restore(stored->instance, type, &problem) : temporary.empty() ? Instance::create(type) : Instance::restore(temporary, type);
		if (problem) {
			systemLog().warning(declaration->descriptor().name + ": " + problem.describe());
		}
		former = instance.id();
		FxGripAEEffect *owner = [FxGripAEEffect effectWithInstanceIdentifier:former];
		if (stored && owner != nil && owner != self) {
			instance.takeOwnId();
			isCopy = instance.id() != former;
		}
		instance.confirmId();
		{
			const std::lock_guard lock(_dataLock);
			_instance = instance.flatten();
			_isLoaded = true;
		}
		[self keepInstance:instance];
	}
	[self runCommand:stored ? Command::SequenceResetup : Command::SequenceSetup apis:self.apiManager atTime:[self currentHostTime] hook:[&](EditHost &host, Instance &current) {
		if (!stored) {
			return declaration->sequenceCreated(current);
		}
		Error failed = [self setValuesOfOldProject:*stored host:host];
		if (!isCopy) {
			return failed ? failed : declaration->sequenceRestored(current);
		}
		// AEGrip starts a copy under the identifier of its source, and then hears of its own.
		Instance copy = Instance::restore(stored->instance, type);
		if (Error unrestored = declaration->sequenceRestored(copy); !failed) {
			failed = std::move(unrestored);
		}
		current = Instance::restore(withIdentifier(copy.flatten(), current.id()), type);
		current.confirmId();
		declaration->sequenceRenamed(former, current);
		return failed;
	}];
}

/*! A parameter that a stored project does not know gets the value its declaration states for old projects. */
- (Error)setValuesOfOldProject:(const StoredInstance &)stored host:(EditHost &)host
{
	const ParamTable &params = _declaration->params();
	for (const ParamSpec &spec : params.specs()) {
		const bool isKnown = std::find(stored.parameters.begin(), stored.parameters.end(), hostIdOf(spec)) != stored.parameters.end();
		if (isKnown || !spec.oldProjectValue || !spec.isOfferedBy(host.profile())) {
			continue;
		}
		if (Error failed = host.write(spec, params.indexOf(spec.id), *spec.oldProjectValue)) {
			return failed;
		}
	}
	return Error::none();
}

- (void)pluginInstanceAddedToDocument
{
	if (self.apiManager.paramSetAPIv5 != nil) {
		[super pluginInstanceAddedToDocument];
		[self enterDocument];
		[self extensionsFlush];
		return;
	}
	// Motion takes no value until this callback returns, and the effect writes values as it starts.
	{
		const std::lock_guard lock(_dataLock);
		_waitsForHost = true;
	}
	[super pluginInstanceAddedToDocument];
	__weak FxGripAEEffect *weakSelf = self;
	dispatch_async(dispatch_get_main_queue(), ^{
		FxGripAEEffect *effect = weakSelf;
		if (effect != nil) {
			FxGripOOBParameterAccess *access = [effect startContextFlush];
			[effect enterDocument];
			access.active = NO;
		}
	});
}

- (void)enterDocument
{
	{
		const std::lock_guard lock(_dataLock);
		_waitsForHost = false;
	}
	[self loadInstance];
	[self updateParameterUI];
}

#pragma mark Rendering

- (BOOL)failWithError:(const Error &)failed into:(NSError **)error
{
	logOnce(_declaration->descriptor().name + ": " + failed.describe());
	if (error != NULL) {
		*error = toNSError(failed);
	}
	return NO;
}

/*! Runs a step of a render with its state and its images. */
- (BOOL)renderStep:(NSCoder *)coder
	  sourceImages:(NSArray<FxImageTile *> *)sourceImages
  destinationImage:(FxImageTile *)destinationImage
			 error:(NSError **)error
			  work:(const std::function<Error(const RenderState &state, const RenderImages &images)> &)work
{
	Error failed;
	try {
		const auto state = RenderState::decode([coder decodeObjectOfClass:NSData.class forKey:kRenderStateKey]);
		if (!state.ok()) {
			return [self failWithError:state.error() into:error];
		}
		const auto images = RenderImages::make(state.value(), _declaration->params(), sourceImages, destinationImage);
		failed = images.ok() ? work(state.value(), images.value()) : images.error();
	} catch (...) {
		failed = caught();
	}
	return failed ? [self failWithError:failed into:error] : YES;
}

- (BOOL)pluginCoder:(NSCoder *)coder atTime:(CMTime)renderTime quality:(FxQuality)qualityLevel error:(NSError **)error
{
	Error failed;
	RenderState state;
	try {
		const LayerTiming timing = LayerTiming::read(self.apiManager);
		state.origin = timing.origin;
		state.time = timing.toLayer(renderTime);
		state.hostTime = renderTime;
		state.frameRate = timing.frameRate;
		state.duration = timing.duration;
		state.draft = qualityLevel == kFxQuality_LOW;
		state.instance = [self storedInstance];
		const Instance instance = Instance::restore(state.instance, _declaration->descriptor().sequenceType);
		const CGSize size = self.layerImageSize;
		failed = captureState(*_declaration, instance, self.apiManager, {size.width, size.height}, [self layerPixelAspect], state);
	} catch (...) {
		failed = caught();
	}
	if (failed) {
		return [self failWithError:failed into:error];
	}
	[coder encodeObject:toNSData(state.encode()) forKey:kRenderStateKey];
	return YES;
}

/*! The state names every frame, so FxGrip's own requests for the image wells are not needed. */
- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest *> **)inputImageRequests withPluginState:(NSData *)pluginState atTime:(CMTime)renderTime error:(NSError **)error
{
	NSArray<FxImageTileRequest *> *all = nil;
	if (![super scheduleInputs:&all withPluginState:pluginState atTime:renderTime error:error]) {
		return NO;
	}
	NSUInteger appended = 0;
	for (id<FxGripParameter> parameter in self.parameters.allValues) {
		appended += [parameter isKindOfClass:FxGripImageRefParameter.class] ? 1 : 0;
	}
	*inputImageRequests = [all subarrayWithRange:NSMakeRange(0, all.count - appended)];
	return YES;
}

- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest *> **)inputImageRequests pluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime error:(NSError **)error
{
	const auto state = RenderState::decode([pluginCoder decodeObjectOfClass:NSData.class forKey:kRenderStateKey]);
	if (!state.ok()) {
		return [self failWithError:state.error() into:error];
	}
	NSMutableArray<FxImageTileRequest *> *requests = [NSMutableArray array];
	for (const FrameRequest &frame : state.value().frames) {
		[requests addObject:[[FxImageTileRequest alloc] initWithSource:frame.layer == 0 ? kFxImageTileRequestSourceEffectClip : kFxImageTileRequestSourceParameter
																  time:state.value().toHost(frame.time)
														includeFilters:YES
														   parameterID:frame.layer]];
	}
	*inputImageRequests = requests;
	return YES;
}

- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(FxImageTile *)destinationImage
				 pluginCoder:(NSCoder *)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError **)outError
{
	return [self renderStep:pluginCoder sourceImages:sourceImages destinationImage:destinationImage error:outError work:[&](const RenderState &state, const RenderImages &images) {
		const auto rect = outputRect(*self->_declaration, state, images);
		if (rect.ok()) {
			*destinationImageRect = rect.value();
		}
		return rect.error();
	}];
}

- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder *)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError **)outError
{
	return [self renderStep:pluginCoder sourceImages:sourceImages destinationImage:destinationImage error:outError work:[&](const RenderState &state, const RenderImages &images) {
		const auto rect = sourceRect(*self->_declaration, state, images, sourceImageIndex, destinationTileRect);
		if (rect.ok()) {
			*sourceTileRect = rect.value();
		}
		return rect.error();
	}];
}

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(NSArray<FxImageTile *> *)sourceImages
				   pluginCoder:(NSCoder *)pluginCoder
						atTime:(CMTime)renderTime
						 error:(NSError **)outError
{
	return [self renderStep:pluginCoder sourceImages:sourceImages destinationImage:destinationImage error:outError work:[&](const RenderState &state, const RenderImages &images) {
		return renderTile(*self->_declaration, state, images, destinationImage);
	}];
}

@end
