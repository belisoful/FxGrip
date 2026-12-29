// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "FxPlugHost.h"

#import <AppKit/AppKit.h>

#include <ofxgrip/core/Plist.hpp>
#include <ofxgrip/ofx/api/Names.hpp>
#include <ofxgrip/ofx/api/Properties.hpp>

#include <algorithm>
#include <cmath>

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {
namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr double kDegrees = 180.0 / kPi;

thread_local CallScope* t_scope = nullptr;

NSString *stringOf(const std::string& text)
{
	return [NSString.alloc initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding] ?: @"";
}

std::string textOf(NSString *text)
{
	return text != nil ? std::string(text.UTF8String) : std::string();
}

Error errorOf(NSError *error, const char* what)
{
	return error == nil ? Error::none() : Error::make(ErrorCode::HostCall, what).with("host", textOf(error.localizedDescription));
}

double roundedPixel(double value, bool up) noexcept
{
	// The product of a scale and a size can miss a whole pixel by the last bits.
	constexpr double kSlack = 1e-3;
	return up ? std::ceil(value - kSlack) : std::floor(value + kSlack);
}

}  // namespace

// ---- geometry -----------------------------------------------------------------------------------

FrameGeometry FrameGeometry::of(FxImageTile *image)
{
	FrameGeometry geometry;
	const CGRect rect = image.imageSpaceBounds;
	geometry.origin = {CGRectGetMinX(rect), CGRectGetMinY(rect)};
	geometry.size = {CGRectGetWidth(rect), CGRectGetHeight(rect)};
	const simd_float2 scale = image.pixelScale;
	if (scale.x > 0.0f && scale.y > 0.0f) {
		geometry.renderScale = {scale.y, scale.y};
		geometry.pixelAspect = static_cast<double>(scale.y) / scale.x;
	}
	return geometry;
}

RectD FrameGeometry::canonical(CGRect rect) const noexcept
{
	return {CGRectGetMinX(rect) - origin.x, CGRectGetMinY(rect) - origin.y, CGRectGetMaxX(rect) - origin.x, CGRectGetMaxY(rect) - origin.y};
}

/*! The image of a well has its top row first: its transform counts the rows downward. A rectangle of such an
    image, counted upward as the pixels of FxGripTilePixels are, and the other way around. */
static FxRect upward(FxImageTile *tile, FxRect pixels)
{
	FxMatrix44 *transform = tile.pixelTransform;
	if (transform == nil || [transform transform2DPoint:(FxPoint2D){0, 1}].y >= [transform transform2DPoint:(FxPoint2D){0, 0}].y) {
		return pixels;
	}
	const SInt32 edges = tile.imagePixelBounds.bottom + tile.imagePixelBounds.top;
	return {.left = pixels.left, .bottom = edges - pixels.top, .right = pixels.right, .top = edges - pixels.bottom};
}

RectI FrameGeometry::bounds(FxImageTile *tile, FxRect pixels) const
{
	pixels = upward(tile, pixels);
	const RectD place = canonical(tile.imageSpaceBounds);
	const int x = static_cast<int>(std::lround(place.x1 * renderScale.x / pixelAspect)) - tile.imagePixelBounds.left;
	const int y = static_cast<int>(std::lround(place.y1 * renderScale.y)) - tile.imagePixelBounds.bottom;
	return {pixels.left + x, pixels.bottom + y, pixels.right + x, pixels.top + y};
}

FxRect FrameGeometry::pixels(FxImageTile *tile, const RectD& rect) const
{
	const RectD place = canonical(tile.imageSpaceBounds);
	const simd_float2 scale = tile.pixelScale;
	const FxRect image = tile.imagePixelBounds;
	const auto x = [&](double value, bool up) { return static_cast<SInt32>(image.left + roundedPixel((value - place.x1) * scale.x, up)); };
	const auto y = [&](double value, bool up) { return static_cast<SInt32>(image.bottom + roundedPixel((value - place.y1) * scale.y, up)); };
	FxRect out;
	out.left = x(rect.x1, false);
	out.bottom = y(rect.y1, false);
	out.right = x(rect.x2, true);
	out.top = y(rect.y2, true);
	return upward(tile, out);
}

RectD FrameGeometry::canonical(const RectI& window) const noexcept
{
	const double x = pixelAspect / renderScale.x;
	const double y = 1.0 / renderScale.y;
	return {window.x1 * x, window.y1 * y, window.x2 * x, window.y2 * y};
}

// ---- time ---------------------------------------------------------------------------------------

double frameOfTime(CMTime time, CMTime frameDuration) noexcept
{
	if (!CMTIME_IS_NUMERIC(time) || !CMTIME_IS_NUMERIC(frameDuration) || frameDuration.value <= 0) {
		return 0.0;
	}
	const double exact = static_cast<double>(time.value) * frameDuration.timescale / (static_cast<double>(time.timescale) * static_cast<double>(frameDuration.value));
	// A time is right to half a unit of its timescale. One at a coarse timescale is exact, as FxGripTimecode counts it.
	constexpr std::int32_t kSmallestRoundedTimescale = 600;
	const double unit = static_cast<double>(frameDuration.timescale) / (static_cast<double>(time.timescale) * static_cast<double>(frameDuration.value));
	const double rounding = time.timescale >= kSmallestRoundedTimescale ? unit * 0.5 : 0.0;
	const double nearest = std::round(exact);
	return std::abs(exact - nearest) <= std::clamp(rounding, 1e-3, 0.5) ? nearest : exact;
}

CallScope::CallScope() : previous_(t_scope)
{
	t_scope = this;
}

CallScope::~CallScope()
{
	t_scope = previous_;
}

CallScope* CallScope::current() noexcept
{
	return t_scope;
}

// ---- parameters ---------------------------------------------------------------------------------

FxPlugParameter::FxPlugParameter(FxPlugHost& host, const HostParameter& plan) : host_(host), plan_(plan), options_(plan.declaration.options)
{
}

Error FxPlugParameter::failed(const char* what) const
{
	return Error::make(ErrorCode::HostCall, what).with("parameter", plan_.declaration.name);
}

std::vector<ChoiceEntry> FxPlugParameter::options() const
{
	const std::lock_guard<std::mutex> lock(mutex_);
	return options_;
}

Error FxPlugParameter::readNumbers(std::optional<Time> time, double* out, int count) const
{
	const CallScope* scope = CallScope::current();
	std::vector<double> values;
	const bool analyzes = scope != nullptr && scope->analysis != nullptr;
	if (scope == nullptr || scope->snapshot == nullptr || analyzes) {
		const Time frame = time ? *time : analyzes ? scope->frame : host_.currentTime();
		const std::lock_guard<std::mutex> lock(mutex_);
		const auto pending = std::find_if(pendingNumbers_.rbegin(), pendingNumbers_.rend(), [&](const PendingNumbers& each) { return !each.frame || std::abs(*each.frame - frame) < 1e-6; });
		if (pending != pendingNumbers_.rend()) {
			values = pending->values;
		}
	}
	if (values.empty() && scope != nullptr && scope->snapshot != nullptr) {
		const Value* held = scope->snapshot->value(plan_.declaration.id);
		if (held == nullptr) {
			if (plan_.declaration.hostControlled) {
				const RenderInfo& info = scope->snapshot->info();
				values = {info.transition ? *info.transition : info.sourceTime.value_or(0.0)};
			} else {
				return failed("The plug-in state has no value for the parameter");
			}
		} else {
			values = detail::valueNumbers(*held);
		}
	}
	if (!values.empty()) {
		values.resize(static_cast<std::size_t>(count), 0.0);
		std::copy(values.begin(), values.end(), out);
		return Error::none();
	}
	const id<FxParameterRetrievalAPI_v6> api = host_.api().paramGetAPIv6;
	if (!host_.hasParameters()) {
		const Point2D size = plan_.control == Control::Point ? host_.projectSize() : Point2D{1, 1};
		for (int i = 0; i < count; ++i) {
			out[i] = defaultNumber(plan_.declaration, static_cast<std::size_t>(i)) * (i == 0 ? size.x : i == 1 ? size.y : 1.0);
		}
		return Error::none();
	}
	if (api == nil) {
		return failed("FxPlug offers no parameter values here");
	}
	const CMTime at = time ? host_.timeOfFrame(*time) : host_.now();
	const UInt32 id = plan_.ids.front();
	double v[4] = {0, 0, 0, 1};
	bool read = false;
	switch (plan_.control) {
	case Control::Slider:
	case Control::Angle:
	case Control::Percent:
		read = true;
		for (std::size_t i = 0; i < plan_.ids.size() && i < 4; ++i) {
			read = read && [api getFloatValue:&v[i] fromParameter:plan_.ids[i] atTime:at];
			v[i] *= plan_.control == Control::Angle ? kDegrees : 1.0;
		}
		break;
	case Control::Integer:
		read = true;
		for (std::size_t i = 0; i < plan_.ids.size() && i < 4; ++i) {
			int whole = 0;
			read = read && [api getIntValue:&whole fromParameter:plan_.ids[i] atTime:at];
			v[i] = whole;
		}
		break;
	case Control::Menu: {
		int index = 0;
		read = [api getIntValue:&index fromParameter:id atTime:at];
		v[0] = index;
		break;
	}
	case Control::Toggle: {
		BOOL on = NO;
		read = [api getBoolValue:&on fromParameter:id atTime:at];
		v[0] = on ? 1.0 : 0.0;
		break;
	}
	case Control::RGB:
		read = [api getRedValue:&v[0] greenValue:&v[1] blueValue:&v[2] fromParameter:id atTime:at];
		break;
	case Control::RGBA:
		read = [api getRedValue:&v[0] greenValue:&v[1] blueValue:&v[2] alphaValue:&v[3] fromParameter:id atTime:at];
		break;
	case Control::Point: {
		read = [api getXValue:&v[0] YValue:&v[1] fromParameter:id atTime:at];
		const Point2D size = host_.projectSize();
		v[0] *= size.x;
		v[1] *= size.y;
		break;
	}
	default:
		return Error::make(ErrorCode::Unsupported, "The parameter holds no number").with("parameter", plan_.declaration.name);
	}
	if (!read) {
		return failed("FxPlug did not read the parameter");
	}
	std::copy_n(v, std::min(count, 4), out);
	return Error::none();
}

Error FxPlugParameter::store(CMTime at, const std::vector<double>& values, Point2D size) const
{
	const id<FxParameterSettingAPI_v5> api = host_.api().paramSetAPIv5;
	if (api == nil) {
		return failed("FxPlug takes no parameter values here");
	}
	const auto v = [&](std::size_t i) { return i < values.size() ? values[i] : 0.0; };
	const UInt32 id = plan_.ids.front();
	bool written = true;
	switch (plan_.control) {
	case Control::Slider:
	case Control::Angle:
	case Control::Percent:
		// FxPlug reads an angle in radians and sets it in degrees.
		for (std::size_t i = 0; i < plan_.ids.size(); ++i) {
			written = [api setFloatValue:v(i) toParameter:plan_.ids[i] atTime:at] && written;
		}
		break;
	case Control::Integer:
		for (std::size_t i = 0; i < plan_.ids.size(); ++i) {
			written = [api setIntValue:static_cast<int>(std::lround(v(i))) toParameter:plan_.ids[i] atTime:at] && written;
		}
		break;
	case Control::Menu:
		written = [api setIntValue:static_cast<int>(std::lround(v(0))) toParameter:id atTime:at];
		break;
	case Control::Toggle:
		written = [api setBoolValue:v(0) != 0.0 toParameter:id atTime:at];
		break;
	case Control::RGB:
		written = [api setRedValue:v(0) greenValue:v(1) blueValue:v(2) toParameter:id atTime:at];
		break;
	case Control::RGBA:
		written = [api setRedValue:v(0) greenValue:v(1) blueValue:v(2) alphaValue:v(3) toParameter:id atTime:at];
		break;
	case Control::Point:
		written = [api setXValue:v(0) / size.x YValue:v(1) / size.y toParameter:id atTime:at];
		break;
	default:
		return Error::make(ErrorCode::Unsupported, "The parameter holds no number").with("parameter", plan_.declaration.name);
	}
	return written ? Error::none() : failed("FxPlug did not set the parameter");
}

Error FxPlugParameter::addKey(CMTime time) const
{
	const id<FxKeyframeAPI_v3> api = host_.api().keyframeAPIv3;
	if (api == nil) {
		return failed("FxPlug offers no keyframes here");
	}
	for (const std::uint32_t id : plan_.ids) {
		NSUInteger channels = 0;
		if (Error e = errorOf([api channelCount:&channels forParameter:id], "channelCount")) {
			return e;
		}
		for (NSUInteger channel = 0; channel < channels; ++channel) {
			BOOL has = NO;
			if (Error e = errorOf([api parameter:id channel:channel hasKeyframe:&has atTime:time], "hasKeyframe")) {
				return e;
			}
			if (has) {
				continue;
			}
			FxKeyframe key;
			FxInitKeyframe(key, kFxKeyframe_CurrentVersion);
			key.time = time;
			if (Error e = errorOf([api addKeyframe:&key toParameter:id andChannel:channel], "addKeyframe")) {
				return e;
			}
		}
	}
	return Error::none();
}

Error FxPlugParameter::writeNumbers(std::optional<Time> time, const double* values, int count)
{
	const std::vector<double> numbers(values, values + count);
	const CMTime at = time ? host_.timeOfFrame(*time) : host_.now();
	// A value at a time of its own is a keyframe.
	const bool keyed = time && plan_.control != Control::Menu && plan_.control != Control::Toggle && paramAnimates(plan_.declaration, {});
	const Point2D size = host_.projectSize();
	std::uint64_t write = 0;
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		write = ++writes_;
		pendingNumbers_.push_back({write, keyed ? time : std::nullopt, numbers});
	}
	const Error error = host_.write([this, at, numbers, keyed, size, write] {
		dropPending(write);
		if (keyed) {
			if (Error e = addKey(at)) {
				return e;
			}
		}
		return store(at, numbers, size);
	});
	if (error) {
		dropPending(write);
	}
	return error;
}

Error FxPlugParameter::readText(std::optional<Time> time, std::string& out) const
{
	if (plan_.control == Control::Menu) {
		double index = 0;
		if (Error e = readNumbers(time, &index, 1)) {
			// The plug-in state holds a string choice as its text.
			const CallScope* scope = CallScope::current();
			const Value* held = scope != nullptr && scope->snapshot != nullptr ? scope->snapshot->value(plan_.declaration.id) : nullptr;
			if (held == nullptr || !held->is<std::string>()) {
				return e;
			}
			out = held->as<std::string>();
			return Error::none();
		}
		const std::vector<ChoiceEntry> entries = options();
		const auto at = static_cast<std::size_t>(std::max(0.0, index));
		out = at < entries.size() ? entries[at].value : std::string();
		return Error::none();
	}
	if (plan_.control != Control::Text && plan_.control != Control::Stored) {
		return Error::make(ErrorCode::Unsupported, "The parameter holds no text").with("parameter", plan_.declaration.name);
	}
	const bool isState = plan_.declaration.name == kInstanceStateParameterKey;
	if (isState && !host_.hasParameters()) {
		out = host_.renderState();
		return Error::none();
	}
	const CallScope* scope = CallScope::current();
	const bool renders = scope != nullptr && scope->snapshot != nullptr;
	if (!renders || scope->analysis != nullptr) {
		const std::lock_guard<std::mutex> lock(mutex_);
		if (pendingText_) {
			out = pendingText_->second;
			return Error::none();
		}
	}
	if (renders && !isState) {
		const Value* held = scope->snapshot->value(plan_.declaration.id);
		if (held == nullptr) {
			return failed("The plug-in state has no value for the parameter");
		}
		const Bytes* bytes = held->tryAs<Bytes>();
		out = bytes != nullptr ? base64Encode(*bytes) : held->is<std::string>() ? held->as<std::string>() : std::string();
		return Error::none();
	}
	if (!host_.hasParameters()) {
		out = defaultText(plan_.declaration);
		return Error::none();
	}
	const id<FxParameterRetrievalAPI_v6> api = host_.api().paramGetAPIv6;
	NSString *text = nil;
	if (api == nil || ![api getStringParameterValue:&text fromParameter:plan_.ids.front()]) {
		return failed("FxPlug did not read the parameter");
	}
	out = textOf(text);
	return Error::none();
}

Error FxPlugParameter::storeText(const std::string& text) const
{
	const id<FxParameterSettingAPI_v5> api = host_.api().paramSetAPIv5;
	return api != nil && [api setStringParameterValue:stringOf(text) toParameter:plan_.ids.front()] ? Error::none() : failed("FxPlug did not set the parameter");
}

Error FxPlugParameter::writeText(std::optional<Time> time, const std::string& text)
{
	std::uint64_t write = 0;
	if (plan_.control == Control::Menu) {
		const std::vector<ChoiceEntry> entries = options();
		const auto found = std::find_if(entries.begin(), entries.end(), [&](const ChoiceEntry& entry) { return entry.value == text; });
		if (found == entries.end()) {
			return Error::make(ErrorCode::Value, "The menu has no such entry").with("parameter", plan_.declaration.name).with("entry", text);
		}
		const auto index = static_cast<double>(found - entries.begin());
		return writeNumbers(time, &index, 1);
	}
	if (plan_.control != Control::Text && plan_.control != Control::Stored) {
		return Error::make(ErrorCode::Unsupported, "The parameter holds no text").with("parameter", plan_.declaration.name);
	}
	if (plan_.declaration.name == kInstanceStateParameterKey && host_.hasParameters() && host_.timing() == nil) {
		// An on-screen control has an instance of its own. The state belongs to the effect object's.
		return Error::none();
	}
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		write = ++writes_;
		pendingText_.emplace(write, text);
	}
	const Error error = host_.write([this, text, write] {
		dropPending(write);
		return storeText(text);
	});
	if (error) {
		dropPending(write);
	}
	return error;
}

Error FxPlugParameter::keyTimes(std::vector<Time>& out) const
{
	out.clear();
	if (!host_.hasParameters()) {
		return Error::none();
	}
	const id<FxKeyframeAPI_v3> api = host_.api().keyframeAPIv3;
	if (api == nil) {
		return failed("FxPlug offers no keyframes here");
	}
	for (const std::uint32_t id : plan_.ids) {
		NSUInteger channels = 0;
		if (Error e = errorOf([api channelCount:&channels forParameter:id], "channelCount")) {
			return e;
		}
		for (NSUInteger channel = 0; channel < channels; ++channel) {
			NSUInteger count = 0;
			if (Error e = errorOf([api keyframeCount:&count forParameter:id andChannel:channel], "keyframeCount")) {
				return e;
			}
			for (NSUInteger i = 0; i < count; ++i) {
				FxKeyframe key;
				FxInitKeyframe(key, kFxKeyframe_CurrentVersion);
				if (Error e = errorOf([api keyframe:&key forParameter:id channel:channel andIndex:i], "keyframe")) {
					return e;
				}
				out.push_back(frameOfTime(key.time, host_.frameDuration()));
			}
		}
	}
	std::sort(out.begin(), out.end());
	out.erase(std::unique(out.begin(), out.end(), [](Time a, Time b) { return std::abs(a - b) < 1e-3; }), out.end());
	return Error::none();
}

Error FxPlugParameter::deleteKey(Time time)
{
	return host_.write([this, time]() -> Error {
		const id<FxKeyframeAPI_v3> api = host_.api().keyframeAPIv3;
		if (api == nil) {
			return failed("FxPlug offers no keyframes here");
		}
		for (const std::uint32_t id : plan_.ids) {
			NSUInteger channels = 0;
			if (Error e = errorOf([api channelCount:&channels forParameter:id], "channelCount")) {
				return e;
			}
			for (NSUInteger channel = 0; channel < channels; ++channel) {
				NSUInteger count = 0;
				if (Error e = errorOf([api keyframeCount:&count forParameter:id andChannel:channel], "keyframeCount")) {
					return e;
				}
				while (count > 0) {
					--count;
					FxKeyframe key;
					FxInitKeyframe(key, kFxKeyframe_CurrentVersion);
					if (Error e = errorOf([api keyframe:&key forParameter:id channel:channel andIndex:count], "keyframe")) {
						return e;
					}
					if (std::abs(frameOfTime(key.time, host_.frameDuration()) - time) < 1e-3) {
						if (Error e = errorOf([api removeKeyframeAtIndex:count fromParameter:id andChannel:channel], "removeKeyframe")) {
							return e;
						}
					}
				}
			}
		}
		return Error::none();
	});
}

Error FxPlugParameter::deleteAllKeys()
{
	return host_.write([this]() -> Error {
		const id<FxKeyframeAPI_v3> api = host_.api().keyframeAPIv3;
		if (api == nil) {
			return failed("FxPlug offers no keyframes here");
		}
		for (const std::uint32_t id : plan_.ids) {
			NSUInteger channels = 0;
			if (Error e = errorOf([api channelCount:&channels forParameter:id], "channelCount")) {
				return e;
			}
			for (NSUInteger channel = 0; channel < channels; ++channel) {
				if (Error e = errorOf([api removeAllKeyframesForParameter:id andChannel:channel], "removeAllKeyframes")) {
					return e;
				}
			}
		}
		return Error::none();
	});
}

std::vector<double> FxPlugParameter::numbers(std::string_view name) const
{
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		if (const auto pending = pendingProperties_.find(name); pending != pendingProperties_.end()) {
			return pending->second;
		}
	}
	const bool secret = name == kOfxParamPropSecret;
	if (secret || name == kOfxParamPropEnabled) {
		FxParameterFlags flags = kFxParameterFlag_DEFAULT;
		if (![host_.api().paramGetAPIv6 getParameterFlags:&flags fromParameter:plan_.ids.front()]) {
			return {(secret ? plan_.declaration.secret : plan_.declaration.enabled) ? 1.0 : 0.0};
		}
		return {(secret ? (flags & kFxParameterFlag_HIDDEN) != 0 : (flags & kFxParameterFlag_DISABLED) == 0) ? 1.0 : 0.0};
	}
	const bool low = name == kOfxParamPropMin;
	const bool high = name == kOfxParamPropMax;
	const bool shownLow = name == kOfxParamPropDisplayMin;
	if (!low && !high && !shownLow && name != kOfxParamPropDisplayMax) {
		return {};
	}
	std::vector<double> out;
	for (std::size_t i = 0; i < plan_.ids.size(); ++i) {
		const SliderRange range = sliderRange(plan_.declaration, i);
		double v[4] = {range.minimum, range.maximum, range.sliderMinimum, range.sliderMaximum};
		const id<FxDynamicParameterAPI_v3> api = host_.api().dynamicParamAPIv3;
		if (plan_.control == Control::Integer) {
			int n[4] = {};
			if (api != nil && [api parameter:plan_.ids[i] intMinimum:&n[0] maximum:&n[1] sliderMinimum:&n[2] sliderMaximum:&n[3]] == nil) {
				std::copy_n(n, 4, v);
			}
		} else if (api != nil) {
			double n[4] = {};
			if ([api parameter:plan_.ids[i] floatMinimum:&n[0] maximum:&n[1] sliderMinimum:&n[2] sliderMaximum:&n[3]] == nil) {
				std::copy_n(n, 4, v);
			}
		}
		out.push_back(v[low ? 0 : high ? 1 : shownLow ? 2 : 3]);
	}
	return out;
}

std::vector<std::string> FxPlugParameter::strings(std::string_view name) const
{
	if (name == kOfxPropLabel) {
		NSString *label = nil;
		if (plan_.ids.size() == 1 && host_.api().dynamicParamAPIv3 != nil && [host_.api().dynamicParamAPIv3 parameter:plan_.ids.front() name:&label] == nil && label != nil) {
			return {textOf(label)};
		}
		return {plan_.label};
	}
	if (name == kOfxParamPropChoiceOption || name == kParamPropChoiceEnum) {
		std::vector<std::string> out;
		for (const ChoiceEntry& entry : options()) {
			out.push_back(name == kOfxParamPropChoiceOption ? entry.label : entry.value);
		}
		return out;
	}
	return {};
}

Error FxPlugParameter::setNumbers(std::string_view name, const std::vector<double>& values)
{
	const std::string property(name);
	{
		const std::lock_guard<std::mutex> lock(mutex_);
		pendingProperties_[property] = values;
	}
	return host_.write([this, property, values]() -> Error {
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			pendingProperties_.erase(property);
		}
		const bool secret = property == kOfxParamPropSecret;
		if (secret || property == kOfxParamPropEnabled) {
			const bool on = !values.empty() && values.front() != 0.0;
			const FxParameterFlags flag = secret ? kFxParameterFlag_HIDDEN : kFxParameterFlag_DISABLED;
			for (const std::uint32_t id : plan_.ids) {
				FxParameterFlags flags = kFxParameterFlag_DEFAULT;
				if (![host_.api().paramGetAPIv6 getParameterFlags:&flags fromParameter:id]) {
					return failed("FxPlug did not read the parameter's flags");
				}
				const FxParameterFlags wanted = on == secret ? flags | flag : flags & ~flag;
				if (wanted != flags && ![host_.api().paramSetAPIv5 setParameterFlags:wanted toParameter:id]) {
					return failed("FxPlug did not set the parameter's flags");
				}
			}
			return Error::none();
		}
		std::map<std::string, std::vector<double>, std::less<>> range;
		for (const char* each : {kOfxParamPropMin, kOfxParamPropMax, kOfxParamPropDisplayMin, kOfxParamPropDisplayMax}) {
			range[each] = property == each ? values : numbers(each);
		}
		const id<FxDynamicParameterAPI_v3> api = host_.api().dynamicParamAPIv3;
		if (!range.contains(property) || api == nil) {
			return Error::make(ErrorCode::Unsupported, "FxPlug cannot change this of the parameter").with("parameter", plan_.declaration.name).with("property", property);
		}
		for (std::size_t i = 0; i < plan_.ids.size(); ++i) {
			const auto at = [&](const char* each) { const std::vector<double>& list = range[each]; return i < list.size() ? list[i] : list.empty() ? 0.0 : list.back(); };
			const UInt32 id = plan_.ids[i];
			NSError *error = nil;
			if (plan_.control == Control::Integer) {
				error = [api setParameter:id intMinimum:static_cast<int>(at(kOfxParamPropMin)) maximum:static_cast<int>(at(kOfxParamPropMax)) sliderMinimum:static_cast<int>(at(kOfxParamPropDisplayMin)) sliderMaximum:static_cast<int>(at(kOfxParamPropDisplayMax))];
			} else {
				error = [api setParameter:id floatMinimum:at(kOfxParamPropMin) maximum:at(kOfxParamPropMax) sliderMinimum:at(kOfxParamPropDisplayMin) sliderMaximum:at(kOfxParamPropDisplayMax)];
			}
			if (error != nil) {
				return errorOf(error, "setParameter range");
			}
		}
		return Error::none();
	});
}

Error FxPlugParameter::setStrings(std::string_view name, const std::vector<std::string>& values)
{
	if (name == kParamPropChoiceEnum) {
		const std::lock_guard<std::mutex> lock(mutex_);
		options_.resize(values.size());
		for (std::size_t i = 0; i < values.size(); ++i) {
			options_[i].value = values[i];
		}
		return Error::none();
	}
	if (name == kOfxPropLabel && !values.empty()) {
		return host_.write([this, label = values.front()]() -> Error {
			const id<FxDynamicParameterAPI_v3> api = host_.api().dynamicParamAPIv3;
			if (api == nil || plan_.ids.size() != 1) {
				return failed("FxPlug cannot rename the parameter");
			}
			return errorOf([api setParameter:plan_.ids.front() name:stringOf(label)], "setParameter name");
		});
	}
	if (name == kOfxParamPropChoiceOption) {
		{
			const std::lock_guard<std::mutex> lock(mutex_);
			options_.resize(values.size());
			for (std::size_t i = 0; i < values.size(); ++i) {
				options_[i].label = values[i];
			}
		}
		return host_.write([this, values]() -> Error {
			const id<FxDynamicParameterAPI_v3> api = host_.api().dynamicParamAPIv3;
			if (api == nil) {
				return failed("FxPlug cannot change the menu here");
			}
			NSMutableArray<NSString *> *entries = [NSMutableArray new];
			for (const std::string& entry : values) {
				[entries addObject:stringOf(entry)];
			}
			const auto index = static_cast<UInt32>(std::max(0.0, defaultNumber(plan_.declaration, 0)));
			return errorOf([api setPopupMenuParameter:plan_.ids.front() entries:entries defaultValue:std::min<UInt32>(index, entries.count > 0 ? static_cast<UInt32>(entries.count - 1) : 0)], "setPopupMenuParameter");
		});
	}
	return Error::make(ErrorCode::Unsupported, "FxPlug cannot change this of the parameter").with("parameter", plan_.declaration.name).with("property", std::string(name));
}

void FxPlugParameter::dropPending(std::uint64_t write)
{
	const std::lock_guard<std::mutex> lock(mutex_);
	std::erase_if(pendingNumbers_, [write](const PendingNumbers& each) { return each.write == write; });
	if (pendingText_ && pendingText_->first == write) {
		pendingText_.reset();
	}
}

// ---- clips --------------------------------------------------------------------------------------

bool FxPlugClip::isOutput() const
{
	return name_ == kClipOutput;
}

bool FxPlugClip::connected() const
{
	if (well_ == 0) {
		return true;
	}
	if (const CallScope* scope = CallScope::current(); scope != nullptr && scope->snapshot != nullptr) {
		const ClipTiming* held = scope->snapshot->info().clip(name_);
		return scope->clips.contains(name_) || (scope->clips.empty() && held != nullptr && held->connected);
	}
	CMTime duration = kCMTimeInvalid;
	[host_.api().timingAPIv4 durationTime:&duration ofImageParameter:well_];
	return CMTIME_IS_NUMERIC(duration) && duration.value > 0;
}

ClipTiming FxPlugClip::timing() const
{
	ClipTiming timing;
	timing.name = name_;
	if (const CallScope* scope = CallScope::current(); scope != nullptr && scope->snapshot != nullptr) {
		const ClipTiming* held = scope->snapshot->info().clip(name_);
		return held != nullptr ? *held : timing;
	}
	timing.connected = connected();
	timing.frameRate = timing.unmappedFrameRate = host_.frameRate();
	if (!timing.connected) {
		return timing;
	}
	CMTime start = kCMTimeInvalid;
	CMTime duration = kCMTimeInvalid;
	FxGripTileableEffect *effect = host_.timing();
	if (well_ != 0) {
		[host_.api().timingAPIv4 startTime:&start ofImageParameter:well_];
		[host_.api().timingAPIv4 durationTime:&duration ofImageParameter:well_];
	} else if (isOutput()) {
		start = effect.effectStartTime;
		duration = effect.effectDurationTime;
	} else {
		start = effect.inputStartTime;
		duration = effect.inputDurationTime;
	}
	const CMTime frame = host_.frameDuration();
	timing.first = frameOfTime(start, frame);
	timing.last = timing.first + std::max(1.0, std::round(frameOfTime(duration, frame))) - 1.0;
	timing.unmappedFirst = timing.first;
	timing.unmappedLast = timing.last;
	return timing;
}

double FxPlugClip::pixelAspect() const
{
	return host_.pixelAspect();
}

std::optional<RectD> FxPlugClip::regionOfDefinition(Time) const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && scope->geometry != nullptr) {
		const auto found = scope->clips.find(name_);
		return found == scope->clips.end() ? std::nullopt : std::optional<RectD>(found->second);
	}
	if (well_ != 0) {
		return std::nullopt;
	}
	const Point2D size = host_.projectSize();
	return RectD{0, 0, size.x, size.y};
}

// ---- the host -----------------------------------------------------------------------------------

FxPlugHost::FxPlugHost(id<FxGripEffectHost> effect, const HostPlan& plan, const std::deque<ClipDeclaration>& clips, bool hasParameters, std::string renderState, LogService& log, std::function<void()> sync)
: effect_(effect), hasParameters_(hasParameters), renderState_(std::move(renderState)), log_(log), sync_(std::move(sync))
{
	for (const HostParameter& each : plan.parameters) {
		if (each.control != Control::Image) {
			parameters_[each.declaration.name] = std::make_unique<FxPlugParameter>(*this, each);
		}
	}
	for (const ClipDeclaration& clip : clips) {
		const HostParameter* well = plan.well(clip.name);
		const bool color = std::find(clip.components.begin(), clip.components.end(), Components::RGBA) != clip.components.end();
		clips_[clip.name] = std::make_unique<FxPlugClip>(*this, clip.name, well != nullptr ? well->ids.front() : 0, color ? Components::RGBA : clip.components.front());
	}
	clips_[kClipOutput] = std::make_unique<FxPlugClip>(*this, kClipOutput, 0, Components::RGBA);
}

Error FxPlugHost::startAnalysis(const std::string& clip, Time first, Time last, bool backward)
{
	const CallScope* scope = CallScope::current();
	if (scope == nullptr || scope->change == nullptr || scope->analysis != nullptr || !analyze) {
		return Error::make(ErrorCode::Unsupported, "FxPlug analyzes one clip for a change, and starts from the change alone").with("clip", clip);
	}
	return analyze({clip, first, last, backward, *scope->change});
}

AnalysisFrames* FxPlugHost::analysisFrames()
{
	const CallScope* scope = CallScope::current();
	return scope != nullptr ? scope->analysis : nullptr;
}

void FxPlugHost::close()
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	effect_ = nil;
	waiting_.clear();
	wantsSync_ = false;
}

Parameter* FxPlugHost::parameter(const std::string& name)
{
	const auto found = parameters_.find(name);
	return found != parameters_.end() ? found->second.get() : nullptr;
}

Clip* FxPlugHost::clip(const std::string& name)
{
	const auto found = clips_.find(name);
	return found == clips_.end() ? nullptr : found->second.get();
}

FxGripTileableEffect *FxPlugHost::timing() const
{
	const id effect = hasParameters_ ? effect_ : nil;
	return [effect isKindOfClass:FxGripTileableEffect.class] ? effect : nil;
}

id<FxGripAPIAccessing> FxPlugHost::api() const
{
	return hasParameters_ ? effect_.apiManager : nil;
}

CMTime FxPlugHost::frameDuration() const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && CMTIME_IS_NUMERIC(scope->frameDuration)) {
		return scope->frameDuration;
	}
	const id<FxTimingAPI_v4> api = this->api().timingAPIv4;
	CMTime duration = kCMTimeInvalid;
	const NSUInteger numerator = [api timelineFpsNumeratorForEffect:(id<FxTileableEffect>)effect_];
	const NSUInteger denominator = [api timelineFpsDenominatorForEffect:(id<FxTileableEffect>)effect_];
	if (numerator > 0 && denominator > 0) {
		duration = CMTimeMake(static_cast<int64_t>(denominator), static_cast<int32_t>(numerator));
	}
	return CMTIME_IS_NUMERIC(duration) ? duration : CMTimeMake(1, 24);
}

CMTime FxPlugHost::timeOfFrame(Time frame) const
{
	const CMTime duration = frameDuration();
	const CallScope* scope = CallScope::current();
	const bool based = scope != nullptr && CMTIME_IS_NUMERIC(scope->time);
	const double offset = based ? frame - scope->frame : frame;
	if (based && std::abs(offset) < 1e-9) {
		return scope->time;
	}
	const double whole = std::round(offset);
	const CMTime distance = std::abs(offset - whole) < 1e-9 ? CMTimeMultiply(duration, static_cast<int32_t>(whole)) : CMTimeMultiplyByFloat64(duration, offset);
	return based ? CMTimeAdd(scope->time, distance) : distance;
}

CMTime FxPlugHost::now() const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && CMTIME_IS_NUMERIC(scope->time)) {
		return scope->time;
	}
	const CMTime time = [api().customParameterActionAPIv4 currentTime];
	return CMTIME_IS_NUMERIC(time) && time.timescale > 0 ? time : kCMTimeZero;
}

Time FxPlugHost::currentTime() const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && CMTIME_IS_NUMERIC(scope->time)) {
		return scope->frame;
	}
	return frameOfTime(now(), frameDuration());
}

std::pair<Time, Time> FxPlugHost::timeBounds() const
{
	const auto found = clips_.find(kClipOutput);
	const ClipTiming output = found->second->timing();
	return {output.first, output.last};
}

double FxPlugHost::frameRate() const
{
	const CMTime duration = frameDuration();
	return static_cast<double>(duration.timescale) / static_cast<double>(duration.value);
}

Error FxPlugHost::movePlayhead(Time time)
{
	const id<FxCommandAPI_v2> api = this->api().commandAPIv2;
	if (api == nil) {
		return Error::make(ErrorCode::Unsupported, "FxPlug offers no way to move the playhead here");
	}
	NSError *error = nil;
	return [api movePlayheadToTime:timeOfFrame(time) error:&error] ? Error::none() : Error::make(ErrorCode::HostCall, "The host did not move the playhead").with("host", textOf(error.localizedDescription));
}

Point2D FxPlugHost::projectSize() const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && scope->geometry != nullptr) {
		return scope->geometry->size;
	}
	return imageSize ? imageSize() : kReferenceSize;
}

double FxPlugHost::pixelAspect() const
{
	if (const CallScope* scope = CallScope::current(); scope != nullptr && scope->geometry != nullptr) {
		return scope->geometry->pixelAspect;
	}
	FxGripTileableEffect *effect = timing();
	return effect != nil ? effect.imagePixelAspect : 1.0;
}

std::string FxPlugHost::colourspace() const
{
	FxGripTileableEffect *effect = timing();
	const bool wide = effect.isRec2020Gamut;
	if (effect == nil || effect.desiredProcessingColorInfo == kFxImageColorInfo_RGB_LINEAR) {
		return wide ? "lin_rec2020" : "lin_rec709_srgb";
	}
	return wide ? "rec1886_rec2020_display" : "rec1886_rec709_display";
}

bool FxPlugHost::writable() const
{
	const CallScope* scope = CallScope::current();
	return (scope != nullptr && scope->writes) || edits_ > 0;
}

Error FxPlugHost::write(std::function<Error()> work)
{
	if (!hasParameters_) {
		// The parameter keeps the value as a pending one, which ends with this object.
		return Error::none();
	}
	{
		const std::lock_guard<std::recursive_mutex> lock(mutex_);
		if (!writable() && timing() == nil) {
			return Error::make(ErrorCode::WrongPhase, "An on-screen control writes in an event alone");
		}
		if (!writable()) {
			// The host refuses a write here, so it waits for the main thread. The effect reads the new
			// value meanwhile.
			waiting_.push_back(std::move(work));
			schedule();
			return Error::none();
		}
	}
	return work();
}

void FxPlugHost::schedule()
{
	if (scheduled_) {
		return;
	}
	scheduled_ = true;
	const std::weak_ptr<FxPlugHost> weak = weak_from_this();
	dispatch_async(dispatch_get_main_queue(), ^{
		if (const std::shared_ptr<FxPlugHost> host = weak.lock()) {
			host->runScheduled();
		}
	});
}

void FxPlugHost::requestSync()
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	if (!hasParameters_) {
		return;
	}
	wantsSync_ = true;
	schedule();
}

void FxPlugHost::runScheduled()
{
	const id<FxGripEffectHost> effect = effect_;
	std::vector<std::function<Error()>> work;
	bool sync = false;
	{
		const std::lock_guard<std::recursive_mutex> lock(mutex_);
		scheduled_ = false;
		work.swap(waiting_);
		sync = std::exchange(wantsSync_, false);
	}
	if (effect == nil || (work.empty() && !sync)) {
		return;
	}
	@autoreleasepool {
		FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:effect];
		{
			CallScope scope;
			scope.host = this;
			scope.writes = true;
			scope.time = access.currentTime;
			scope.frameDuration = frameDuration();
			scope.frame = frameOfTime(scope.time, scope.frameDuration);
			for (const std::function<Error()>& each : work) {
				if (const Error e = each()) {
					log_.warning("A write that waited for the host failed: " + e.describe());
				}
			}
			if (sync && sync_) {
				sync_();
			}
		}
		access.active = NO;
	}
}

Error FxPlugHost::beginEdit(const std::string& name)
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	if (edits_++ > 0) {
		return Error::none();
	}
	const CallScope* scope = CallScope::current();
	const id<FxGripEffectHost> effect = effect_;
	if (timing() != nil && (scope == nullptr || !scope->writes)) {
		access_ = [FxGripOOBParameterAccess access:effect];
	}
	undoGroup_ = [api().undoAPIv1 startUndoGroup:stringOf(name)];
	return Error::none();
}

void FxPlugHost::endEdit()
{
	const std::lock_guard<std::recursive_mutex> lock(mutex_);
	if (edits_ == 0 || --edits_ > 0) {
		return;
	}
	if (std::exchange(undoGroup_, false)) {
		[api().undoAPIv1 endUndoGroup];
	}
	access_.active = NO;
	access_ = nil;
}

Error FxPlugHost::message(MessageKind kind, const std::string& text)
{
	switch (kind) {
	case MessageKind::Log: log_.info(text); return Error::none();
	case MessageKind::Warning: log_.warning(text); break;
	case MessageKind::Error: log_.error(text); break;
	default: log_.info(text); break;
	}
	const CallScope* scope = CallScope::current();
	if (scope == nullptr || !scope->writes || !NSThread.isMainThread) {
		// A message outside an action of the user would stop the host.
		return kind == MessageKind::Question ? Error::make(ErrorCode::Value, "No") : Error::none();
	}
	NSAlert *alert = [NSAlert new];
	alert.messageText = effect_ != nil ? ([(id)effect_ respondsToSelector:@selector(pluginDisplayName)] ? [(id)effect_ pluginDisplayName] : @"") : @"";
	alert.informativeText = stringOf(text);
	alert.alertStyle = kind == MessageKind::Error ? NSAlertStyleCritical : NSAlertStyleInformational;
	if (kind == MessageKind::Question) {
		[alert addButtonWithTitle:@"Yes"];
		[alert addButtonWithTitle:@"No"];
		return [alert runModal] == NSAlertFirstButtonReturn ? Error::none() : Error::make(ErrorCode::Value, "No");
	}
	[alert runModal];
	return Error::none();
}

// ---- the configuration --------------------------------------------------------------------------

namespace {

NSString *flagsOf(const HostParameter& p)
{
	const ParamDeclaration& d = p.declaration;
	// The adapter carries the values itself, so FxGrip does not archive them as well.
	NSMutableArray<NSString *> *flags = [NSMutableArray arrayWithObject:@"nostate"];
	if (d.secret || p.control == Control::Stored) {
		[flags addObject:@"hidden"];
	}
	if (!d.enabled) {
		[flags addObject:@"disabled"];
	}
	if (d.type != ParamType::Group && d.type != ParamType::PushButton && !paramAnimates(d, {})) {
		[flags addObject:@"notanimatable"];
	}
	if (!d.persistent) {
		[flags addObject:@"dontsave"];
	}
	if (d.type == ParamType::Group && !d.open) {
		[flags addObject:@"collapsed"];
	}
	return [flags componentsJoinedByString:@","];
}

NSString *typeOf(Control control)
{
	switch (control) {
	case Control::Slider: return @"float";
	case Control::Angle: return @"angle";
	case Control::Percent: return @"percent";
	case Control::Integer: return @"integer";
	case Control::Menu: return @"menu";
	case Control::Toggle: return @"toggle";
	case Control::RGB: return @"rgb";
	case Control::RGBA: return @"rgba";
	case Control::Point: return @"point";
	case Control::Text:
	case Control::Stored: return @"string";
	case Control::Button: return @"button";
	case Control::Group: return @"group";
	case Control::Image: return @"imageref";
	}
	return @"float";
}

NSMutableDictionary *entryOf(const HostParameter& p, std::size_t part)
{
	const ParamDeclaration& d = p.declaration;
	NSString *name = stringOf(p.label);
	if (p.ids.size() > 1) {
		const std::string suffix = part < d.dimensionLabels.size() ? d.dimensionLabels[part] : std::string(1, "XYZ"[std::min<std::size_t>(part, 2)]);
		name = [name stringByAppendingFormat:@" %@", stringOf(suffix)];
	}
	NSMutableDictionary *entry = @{ kFxParameterProperty_Id : @(p.ids[part]), kFxParameterProperty_Name : name, kFxParameterProperty_Type : typeOf(p.control) }.mutableCopy;
	if (p.control == Control::Image) {
		return entry;
	}
	entry[kFxParameterProperty_Flags] = flagsOf(p);
	switch (p.control) {
	case Control::Slider:
	case Control::Angle:
	case Control::Percent:
	case Control::Integer: {
		const SliderRange range = sliderRange(d, part);
		entry[kFxParameterProperty_Default] = @(defaultNumber(d, part));
		entry[kFxParameterProperty_Minimum] = @(range.minimum);
		entry[kFxParameterProperty_Maximum] = @(range.maximum);
		entry[kFxParameterProperty_SliderMinimum] = @(range.sliderMinimum);
		entry[kFxParameterProperty_SliderMaximum] = @(range.sliderMaximum);
		entry[kFxParameterProperty_Delta] = @(range.delta);
		break;
	}
	case Control::Menu: {
		NSMutableArray<NSString *> *items = [NSMutableArray new];
		std::size_t index = d.type == ParamType::Choice ? static_cast<std::size_t>(std::max(0.0, defaultNumber(d, 0))) : 0;
		for (std::size_t i = 0; i < d.options.size(); ++i) {
			const ChoiceEntry& option = d.options[i];
			[items addObject:stringOf(option.label.empty() ? option.value : option.label)];
			if (d.type == ParamType::StrChoice && option.value == defaultText(d)) {
				index = i;
			}
		}
		if (items.count == 0) {
			[items addObject:@"-"];
		}
		entry[kFxParameterProperty_MenuItems] = items;
		entry[kFxParameterProperty_Default] = @(index);
		break;
	}
	case Control::Toggle:
		entry[kFxParameterProperty_Default] = @(d.defaultValue.toBool(false));
		break;
	case Control::RGB:
	case Control::RGBA: {
		NSMutableDictionary *color = @{ kFxParameterProperty_Red : @(defaultNumber(d, 0)), kFxParameterProperty_Green : @(defaultNumber(d, 1)), kFxParameterProperty_Blue : @(defaultNumber(d, 2)) }.mutableCopy;
		if (p.control == Control::RGBA) {
			color[kFxParameterProperty_Alpha] = @(defaultNumber(d, 3));
		}
		entry[kFxParameterProperty_Default] = color;
		break;
	}
	case Control::Point:
		entry[kFxParameterProperty_Default] = @{ kFxParameterProperty_X : @(defaultNumber(d, 0)), kFxParameterProperty_Y : @(defaultNumber(d, 1)) };
		break;
	case Control::Text:
	case Control::Stored:
		entry[kFxParameterProperty_Default] = stringOf(defaultText(d));
		break;
	default:
		break;
	}
	return entry;
}

void addMembers(const HostPlan& plan, std::uint32_t group, NSMutableArray *out)
{
	for (const HostParameter& p : plan.parameters) {
		if (p.parent != group) {
			continue;
		}
		for (std::size_t part = 0; part < p.ids.size(); ++part) {
			NSMutableDictionary *entry = entryOf(p, part);
			if (p.control == Control::Group) {
				NSMutableArray *members = [NSMutableArray new];
				addMembers(plan, p.ids.front(), members);
				entry[kProPlugPlugInX_ParametersProperty] = members;
			}
			[out addObject:entry];
		}
	}
}

}  // namespace

NSArray<NSDictionary *> *parameterConfigurations(const HostPlan& plan)
{
	NSMutableArray<NSDictionary *> *out = [NSMutableArray new];
	addMembers(plan, 0, out);
	return out;
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
