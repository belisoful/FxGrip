// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "EditHost.hpp"

#include "Module.hpp"
#include "Scene.hpp"

#import <AppKit/AppKit.h>

#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/ae/effect/RenderFrame.hpp>

#include <algorithm>
#include <list>
#include <map>
#include <mutex>
#include <set>

/*! Runs the system's color panel until the user closes it. */
@interface FxGripAEColorPicker : NSObject <NSWindowDelegate>
@end

@implementation FxGripAEColorPicker

- (void)windowWillClose:(NSNotification *)notification
{
	[NSApp stopModal];
}

@end

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

template <typename Work>
void onMainThread(const Work& work)
{
	if (NSThread.isMainThread) {
		work();
	} else {
		dispatch_sync(dispatch_get_main_queue(), ^{
			work();
		});
	}
}

void showAlert(const std::string& effect, const std::string& text)
{
	// The host waits for the callback that asks for the message, so the alert comes after it.
	NSString* title = toNSString(effect);
	NSString* message = toNSString(text);
	dispatch_async(dispatch_get_main_queue(), ^{
		NSAlert* alert = [[NSAlert alloc] init];
		alert.messageText = title;
		alert.informativeText = message;
		[alert runModal];
	});
}

std::optional<RGB> showColorPanel(const std::string& title, const RGB& start)
{
	RGB picked = start;
	RGB* out = &picked;
	onMainThread([&] {
		NSColorPanel* panel = NSColorPanel.sharedColorPanel;
		FxGripAEColorPicker* picker = [[FxGripAEColorPicker alloc] init];
		panel.title = toNSString(title);
		panel.showsAlpha = NO;
		panel.color = [NSColor colorWithSRGBRed:start.r green:start.g blue:start.b alpha:1];
		panel.delegate = picker;
		[NSApp runModalForWindow:panel];
		panel.delegate = nil;
		if (NSColor* color = [panel.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; color != nil) {
			*out = {color.redComponent, color.greenComponent, color.blueComponent};
		}
	});
	return picked;
}

struct KeptInput {
	std::string instanceId;
	HostTime time;
	SharedFrame frame;
	double pixelAspect;
};

struct KeptInputs {
	std::mutex mutex;
	std::list<KeptInput> frames;
};

/*! The frames are large, so only the effects the user worked with last keep one. */
constexpr std::size_t kMostInputs = 2;

KeptInputs& keptInputs()
{
	static KeptInputs& shared = *new KeptInputs;
	return shared;
}

/*! The keyframes of a parameter's first host parameter. Every channel of it. */
template <typename Visit>
NSError* eachChannel(id<FxKeyframeAPI_v3> keys, std::uint32_t parameter, const Visit& visit)
{
	NSUInteger channels = 0;
	NSError* reason = [keys channelCount:&channels forParameter:parameter];
	for (NSUInteger channel = 0; reason == nil && channel < channels; ++channel) {
		reason = visit(channel);
	}
	return reason;
}

std::vector<std::uint32_t> hostIdsOf(const ParamSpec& spec)
{
	const std::uint32_t id = hostIdOf(spec);
	return spec.type == ParamType::Point3D ? std::vector{id, id + kDepthOffset} : std::vector{id};
}

Error refused(const ParamSpec& spec, const char* what, NSError* reason)
{
	return Error::make(ErrorCode::HostCall, "The application refused a change.", what).with("parameter", spec.name).with("reason", fromNSString(reason.localizedDescription));
}

}  // namespace

UserInterface& UserInterface::shared()
{
	static UserInterface& shared = *new UserInterface{showAlert, showColorPanel};
	return shared;
}

void LastInput::keep(const std::string& instanceId, HostTime time, const SharedFrame& frame, double pixelAspect)
{
	forget(instanceId);
	const std::lock_guard lock(keptInputs().mutex);
	std::list<KeptInput>& frames = keptInputs().frames;
	frames.push_front({instanceId, time, frame, pixelAspect});
	if (frames.size() > kMostInputs) {
		frames.pop_back();
	}
}

void LastInput::forget(const std::string& instanceId)
{
	const std::lock_guard lock(keptInputs().mutex);
	keptInputs().frames.remove_if([&](const KeptInput& kept) { return kept.instanceId == instanceId; });
}

bool LastInput::find(const std::string& instanceId, HostTime time, SharedFrame& frame, double& pixelAspect)
{
	const std::lock_guard lock(keptInputs().mutex);
	const std::list<KeptInput>& frames = keptInputs().frames;
	const auto found = std::find_if(frames.begin(), frames.end(), [&](const KeptInput& kept) { return kept.instanceId == instanceId && kept.time == time; });
	if (found == frames.end()) {
		return false;
	}
	frame = found->frame;
	pixelAspect = found->pixelAspect;
	return true;
}

LayerTiming LayerTiming::read(id<FxGripAPIAccessing> apis)
{
	LayerTiming timing;
	id<FxTimingAPI_v4> api = apis.timingAPIv4;
	CMTime duration = kCMTimeInvalid;
	CMTime frame = kCMTimeInvalid;
	[api startTimeOfInputToFilter:&timing.origin];
	[api durationTimeOfInputToFilter:&duration];
	[api frameDuration:&frame];
	if (CMTIME_IS_NUMERIC(frame) && frame.value > 0) {
		timing.frameRate = {frame.timescale, frame.value};
	}
	timing.duration = toHostTime(duration, kCMTimeInvalid, timing.frameRate);
	return timing;
}

EditHost::EditHost(Context context) : context_(std::move(context)), timing_(LayerTiming::read(context_.apis)), profile_(hostProfile(hasScene(context_.apis)))
{
	size_ = {context_.imageSize.x / context_.pixelAspect, context_.imageSize.y};
}

Error EditHost::readCurrent(const ParamSpec& spec, int, ParamValue& out)
{
	HostValue value;
	if (Error error = readHost(context_.apis.paramGetAPIv6, spec, context_.now, value)) {
		return error;
	}
	out = toParamValue(spec, value, size_);
	return Error::none();
}

CMTime EditHost::toHost(HostTime time) const
{
	return CMTIME_IS_NUMERIC(context_.now) && time == currentTime() ? context_.now : toCMTime(time, timing_.origin);
}

Error EditHost::readAt(const ParamSpec& spec, int, HostTime time, ParamValue& out)
{
	HostValue value;
	if (Error error = readHost(context_.apis.paramGetAPIv6, spec, toHost(time), value)) {
		return error;
	}
	out = toParamValue(spec, value, size_);
	return Error::none();
}

Error EditHost::write(const ParamSpec& spec, int, const ParamValue& value)
{
	const HostValue host = toHostValue(spec, value, size_);
	if (context_.writes) {
		context_.writes(spec, host);
	}
	return writeHost(context_.apis.paramSetAPIv5, spec, context_.declaration->descriptor().matchName, context_.now, host);
}

Error EditHost::setFlag(const ParamSpec& spec, FxParameterFlags flag, bool on)
{
	for (const std::uint32_t id : hostIdsOf(spec)) {
		FxParameterFlags flags = 0;
		if (![context_.apis.paramGetAPIv6 getParameterFlags:&flags fromParameter:id]) {
			return refused(spec, "its flags cannot be read", nil);
		}
		const FxParameterFlags wanted = on ? flags | flag : flags & ~flag;
		if (wanted != flags && ![context_.apis.paramSetAPIv5 setParameterFlags:wanted toParameter:id]) {
			return refused(spec, "its flags cannot be changed", nil);
		}
	}
	return Error::none();
}

Error EditHost::setHidden(const ParamSpec& spec, int, bool hidden)
{
	return setFlag(spec, kFxParameterFlag_HIDDEN, hidden);
}

Error EditHost::setEnabled(const ParamSpec& spec, int, bool enabled)
{
	return setFlag(spec, kFxParameterFlag_DISABLED, !enabled);
}

id<FxDynamicParameterAPI_v3> EditHost::dynamicParameters()
{
	if (context_.apis.dynamicParamAPIv3_Raw == nil) {
		wantsDynamicParameters_ = true;
		return nil;
	}
	return context_.apis.dynamicParamAPIv3;
}

Error EditHost::setName(const ParamSpec& spec, int, const std::string& name)
{
	id<FxDynamicParameterAPI_v3> api = dynamicParameters();
	if (api == nil) {
		return Error::none();
	}
	NSString* wanted = toNSString(name);
	NSString* current = nil;
	if ([api parameter:hostIdOf(spec) name:&current] == nil && [current isEqualToString:wanted]) {
		return Error::none();
	}
	NSError* reason = [api setParameter:hostIdOf(spec) name:wanted];
	return reason == nil ? Error::none() : refused(spec, "its name cannot be changed", reason);
}

Error EditHost::setEntries(const ParamSpec& spec, int, const std::vector<PopupEntry>& entries)
{
	id<FxDynamicParameterAPI_v3> api = dynamicParameters();
	if (api == nil) {
		return Error::none();
	}
	const auto first = static_cast<UInt32>(std::clamp<double>(defaultHostValue(spec).numbers[0], 0, static_cast<double>(entries.size() - 1)));
	NSError* reason = [api setPopupMenuParameter:hostIdOf(spec) entries:menuEntries(entries) defaultValue:first];
	return reason == nil ? Error::none() : refused(spec, "its entries cannot be changed", reason);
}

Result<std::vector<HostTime>> EditHost::keyTimes(const ParamSpec& spec, int)
{
	id<FxKeyframeAPI_v3> api = context_.apis.keyframeAPIv3;
	if (api == nil) {
		return Error::make(ErrorCode::Unsupported, "This application does not tell an effect its keyframes.");
	}
	std::set<HostTime> times;
	std::set<HostTime>* found = &times;
	for (const std::uint32_t id : hostIdsOf(spec)) {
		NSError* reason = eachChannel(api, id, [&](NSUInteger channel) {
			NSUInteger count = 0;
			NSError* failed = [api keyframeCount:&count forParameter:id andChannel:channel];
			for (NSUInteger i = 0; failed == nil && i < count; ++i) {
				FxKeyframe key;
				FxInitKeyframe(key, kFxKeyframe_V3);
				failed = [api keyframe:&key forParameter:id channel:channel andIndex:i];
				if (failed == nil) {
					found->insert(timing_.toLayer(key.time));
				}
			}
			return failed;
		});
		if (reason != nil) {
			return refused(spec, "its keyframes cannot be read", reason);
		}
	}
	return std::vector<HostTime>(times.begin(), times.end());
}

Error EditHost::editKeys(const ParamSpec& spec, int, const ParamKeyEdit& edit)
{
	id<FxKeyframeAPI_v3> api = context_.apis.keyframeAPIv3;
	if (api == nil) {
		return Error::make(ErrorCode::Unsupported, "This application does not let an effect change keyframes.");
	}
	id<FxUndoAPI> undo = context_.apis.undoAPIv1;
	const BOOL isGrouped = [undo startUndoGroup:toNSString(spec.name)];
	const auto change = [&]() -> Error {
		// The host's own times of the keyframes, which can be rounded.
		std::map<HostTime, CMTime> places;
		std::map<HostTime, CMTime>* found = &places;
		for (const std::uint32_t id : hostIdsOf(spec)) {
			NSError* reason = eachChannel(api, id, [&](NSUInteger channel) {
				NSUInteger count = 0;
				NSError* failed = [api keyframeCount:&count forParameter:id andChannel:channel];
				for (NSUInteger i = count; failed == nil && i > 0; --i) {
					FxKeyframe key;
					FxInitKeyframe(key, kFxKeyframe_V3);
					failed = [api keyframe:&key forParameter:id channel:channel andIndex:i - 1];
					const HostTime time = timing_.toLayer(key.time);
					if (failed == nil) {
						found->insert_or_assign(time, key.time);
					}
					if (failed == nil && !edit.removesAll && std::find(edit.removed.begin(), edit.removed.end(), time) != edit.removed.end()) {
						failed = [api removeKeyframeAtIndex:i - 1 fromParameter:id andChannel:channel];
					}
				}
				if (failed == nil && edit.removesAll && count > 0) {
					failed = [api removeAllKeyframesForParameter:id andChannel:channel];
				}
				return failed;
			});
			if (reason != nil) {
				return refused(spec, "a keyframe cannot be removed", reason);
			}
		}
		for (const ParamKey& written : edit.written) {
			const auto place = places.find(written.time);
			const CMTime time = place != places.end() ? place->second : toHost(written.time);
			for (const std::uint32_t id : hostIdsOf(spec)) {
				NSError* reason = eachChannel(api, id, [&](NSUInteger channel) {
					BOOL exists = NO;
					NSError* failed = [api parameter:id channel:channel hasKeyframe:&exists atTime:time];
					if (failed != nil || exists) {
						return failed;
					}
					FxKeyframe key;
					FxInitKeyframe(key, kFxKeyframe_V3);
					key.time = time;
					key.segmentStyle = kFxKeyframeSegmentStyle_Linear;
					return [api addKeyframe:&key toParameter:id andChannel:channel];
				});
				if (reason != nil) {
					return refused(spec, "a keyframe cannot be added", reason);
				}
			}
			const HostValue value = toHostValue(spec, written.value, size_);
			if (context_.writes) {
				context_.writes(spec, value);
			}
			if (Error error = writeHost(context_.apis.paramSetAPIv5, spec, context_.declaration->descriptor().matchName, time, value)) {
				return error;
			}
		}
		return Error::none();
	};
	const Error error = change();
	if (isGrouped) {
		[undo endUndoGroup];
	}
	return error;
}

Error EditHost::readInput(HostTime time, const InputUse& use)
{
	SharedFrame frame;
	double pixelAspect = 1;
	const bool isShown = LastInput::find(context_.instanceId, time, frame, pixelAspect);
	if (!isShown && isPass_) {
		logOnce(context_.declaration->descriptor().name + ": FxPlug sends the frames of an analysis after a click, and AEGrip's pass reads them inside it, so a pass over frames that the viewer does not show is refused.");
		return Error::make(ErrorCode::Unsupported, "This application does not let the effect analyze the clip.", "FxPlug sends the frames of an analysis after the callback of a click, and AEGrip's pass reads them inside it")
			.with("seconds", std::to_string(time.seconds()));
	}
	if (!isShown) {
		return Error::make(ErrorCode::Unsupported, "The frame is not available. Show it in the viewer and try again.", "FxPlug gives an effect frames in a render only, and no render read this one last")
			.with("seconds", std::to_string(time.seconds()));
	}
	return use(cpuView(frame.pixels(nil), frame.bounds.height(), pixelAspect));
}

std::unique_ptr<ProgressDialog> EditHost::startProgress(const std::string& title)
{
	isPass_ = true;
	logOnce("FxPlug shows no progress for an effect, so \"" + title + "\" runs without a dialog.");
	return ParamHost::startProgress(title);
}

Error EditHost::movePlayhead(HostTime time)
{
	id<FxCommandAPI_v2> api = context_.apis.commandAPIv2;
	if (api == nil) {
		return ParamHost::movePlayhead(time);
	}
	NSError* reason = nil;
	if (![api movePlayheadToTime:toHost(time) error:&reason]) {
		return Error::make(ErrorCode::HostCall, "The application did not move the playhead.", fromNSString(reason.localizedDescription));
	}
	return Error::none();
}

Result<std::vector<HostTime>> EditHost::effectStarts()
{
	logOnce("FxPlug does not tell an effect where others are, so effectStarts is refused.");
	return ParamHost::effectStarts();
}

Result<std::optional<RGB>> EditHost::pickColor(const std::string& title, const RGB& start)
{
	return UserInterface::shared().pickColor(title, start);
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
