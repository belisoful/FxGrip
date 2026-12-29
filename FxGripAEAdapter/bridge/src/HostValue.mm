// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "HostValue.hpp"

#include "Module.hpp"

#include <aegrip/ae/host/SystemServices.hpp>

#include <algorithm>
#include <cmath>
#include <limits>
#include <numbers>

@implementation FxGripAEValue

- (instancetype)initWithBytes:(NSData *)bytes matchName:(NSString *)matchName parameterID:(UInt32)parameterID
{
	self = [super init];
	if (self != nil) {
		_bytes = [bytes copy];
		_matchName = [matchName copy];
		_parameterID = parameterID;
	}
	return self;
}

+ (BOOL)supportsSecureCoding
{
	return YES;
}

- (instancetype)initWithCoder:(NSCoder *)coder
{
	NSData *bytes = [coder decodeObjectOfClass:NSData.class forKey:@"bytes"];
	NSString *matchName = [coder decodeObjectOfClass:NSString.class forKey:@"matchName"];
	if (bytes == nil || matchName == nil) {
		return nil;
	}
	return [self initWithBytes:bytes matchName:matchName parameterID:(UInt32)[coder decodeInt32ForKey:@"parameterID"]];
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:self.bytes forKey:@"bytes"];
	[coder encodeObject:self.matchName forKey:@"matchName"];
	[coder encodeInt32:(int32_t)self.parameterID forKey:@"parameterID"];
}

- (id)copyWithZone:(NSZone *)zone
{
	return self;
}

- (BOOL)isEqual:(NSObject<NSSecureCoding, NSCopying> *)other
{
	if (![other isKindOfClass:FxGripAEValue.class]) {
		return NO;
	}
	FxGripAEValue *value = (FxGripAEValue *)other;
	return self.parameterID == value.parameterID && [self.matchName isEqualToString:value.matchName] && [self.bytes isEqualToData:value.bytes];
}

- (NSUInteger)hash
{
	return self.bytes.hash ^ self.matchName.hash ^ self.parameterID;
}

/*! The value between two keyframes, as the effect's type blends it. A type that does not blend keeps the
	left value, and so does a value that cannot be read. */
- (NSObject<NSSecureCoding, NSCopying> *)interpolateBetween:(NSObject<NSSecureCoding, NSCopying> *)rightValue withWeight:(float)weight
{
	if (![rightValue isKindOfClass:FxGripAEValue.class]) {
		return self;
	}
	try {
		aegrip::fxplug::Module *module = aegrip::fxplug::moduleNamed(aegrip::fxplug::fromNSString(self.matchName));
		const aegrip::ParamSpec *spec = module == nullptr ? nullptr : module->specOf(self.parameterID);
		if (spec == nullptr || spec->arbitrary == nullptr) {
			return self;
		}
		const auto left = spec->arbitrary->unflatten(aegrip::fxplug::toBytes(self.bytes));
		const auto right = spec->arbitrary->unflatten(aegrip::fxplug::toBytes(((FxGripAEValue *)rightValue).bytes));
		if (!left.ok() || !right.ok()) {
			return self;
		}
		const std::shared_ptr<void> between = spec->arbitrary->interpolate(left.value().get(), right.value().get(), static_cast<double>(weight));
		return [[FxGripAEValue alloc] initWithBytes:aegrip::fxplug::toNSData(spec->arbitrary->flatten(between.get())) matchName:self.matchName parameterID:self.parameterID];
	} catch (...) {
		aegrip::systemLog().error(aegrip::fxplug::caught().describe());
		return self;
	}
}

@end

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

constexpr double kDegrees = 180 / std::numbers::pi;
/*! The dial of an angle turns this often. FxPlug wants a range, and AEGrip has none. */
constexpr double kMaxTurns = 100;
constexpr FxParameterFlags kControlFlags = kFxParameterFlag_CUSTOM_UI | kFxParameterFlag_USE_FULL_VIEW_WIDTH;

int toInt(double value) noexcept
{
	return static_cast<int>(std::clamp<double>(std::round(value), std::numeric_limits<int>::min(), std::numeric_limits<int>::max()));
}

double unitOf(const ParamSpec& spec) noexcept
{
	return spec.display == SliderDisplay::Percent ? 0.01 : 1.0;
}

Error refused(const ParamSpec& spec, const char* what)
{
	return Error::make(ErrorCode::HostCall, "The application refused a parameter.", what).with("parameter", spec.name).with("id", std::to_string(spec.id));
}

FxParameterFlags flagsOf(const ParamSpec& spec) noexcept
{
	// The adapter puts the values into the render state itself.
	FxParameterFlags flags = kFxParameterFlag_NOSTATE;
	flags |= spec.animates ? 0u : kFxParameterFlag_NOT_ANIMATABLE;
	flags |= spec.hidden ? kFxParameterFlag_HIDDEN : 0u;
	flags |= spec.collapsed ? kFxParameterFlag_COLLAPSED : 0u;
	if (spec.hasControl()) {
		flags |= kControlFlags;
	} else if (spec.type == ParamType::Arbitrary) {
		// Without a control of the effect the panel has nothing to show.
		flags |= kFxParameterFlag_HIDDEN;
	}
	return flags;
}

BOOL addParameter(id<FxParameterCreationAPI_v5> api, const ParamSpec& spec, const EffectDescriptor& effect)
{
	const UInt32 host = hostIdOf(spec);
	const FxParameterFlags flags = flagsOf(spec);
	// FxPlug has one text for a checkbox and for a button.
	const bool takesLabel = (spec.type == ParamType::Checkbox && spec.name.empty()) || (spec.type == ParamType::Button && !spec.label.empty());
	NSString* name = toNSString(takesLabel ? spec.label : spec.type == ParamType::Checkbox && !spec.label.empty() ? spec.name + ": " + spec.label : spec.name);
	const HostValue initial = defaultHostValue(spec);
	const double first = initial.numbers[0];
	switch (spec.type) {
	case ParamType::FloatSlider: {
		if (spec.integer) {
			return [api addIntSliderWithName:name parameterID:host defaultValue:toInt(first) parameterMin:toInt(spec.min) parameterMax:toInt(spec.max) sliderMin:toInt(spec.sliderMin) sliderMax:toInt(spec.sliderMax) delta:1 parameterFlags:flags];
		}
		const double unit = unitOf(spec);
		const double delta = std::pow(10.0, -spec.precision) * unit;
		if (spec.display == SliderDisplay::Percent) {
			return [api addPercentSliderWithName:name parameterID:host defaultValue:first parameterMin:spec.min * unit parameterMax:spec.max * unit sliderMin:spec.sliderMin * unit sliderMax:spec.sliderMax * unit delta:delta parameterFlags:flags];
		}
		return [api addFloatSliderWithName:name parameterID:host defaultValue:first parameterMin:spec.min parameterMax:spec.max sliderMin:spec.sliderMin sliderMax:spec.sliderMax delta:delta parameterFlags:flags];
	}
	case ParamType::Angle:
		return [api addAngleSliderWithName:name parameterID:host defaultDegrees:first * kDegrees parameterMinDegrees:-360 * kMaxTurns parameterMaxDegrees:360 * kMaxTurns parameterFlags:flags];
	case ParamType::Checkbox:
		return [api addToggleButtonWithName:name parameterID:host defaultValue:first != 0 parameterFlags:flags];
	case ParamType::Popup:
		return [api addPopupMenuWithName:name parameterID:host defaultValue:static_cast<UInt32>(std::max(first, 0.0)) menuEntries:menuEntries(spec.entries) parameterFlags:flags];
	case ParamType::Color:
		return [api addColorParameterWithName:name parameterID:host defaultRed:first defaultGreen:initial.numbers[1] defaultBlue:initial.numbers[2] parameterFlags:flags];
	case ParamType::Point:
		return [api addPointParameterWithName:name parameterID:host defaultX:first defaultY:initial.numbers[1] parameterFlags:flags];
	case ParamType::Point3D:
		return [api addPointParameterWithName:name parameterID:host defaultX:first defaultY:initial.numbers[1] parameterFlags:flags]
			&& [api addPercentSliderWithName:[name stringByAppendingString:@" Depth"] parameterID:host + kDepthOffset defaultValue:initial.numbers[2] parameterMin:-1000 parameterMax:1000 sliderMin:-1 sliderMax:1 delta:0.001 parameterFlags:flags & ~kControlFlags];
	case ParamType::Layer:
		return [api addImageReferenceWithName:name parameterID:host parameterFlags:flags];
	case ParamType::Path:
		return [api addPathPickerWithName:name parameterID:host parameterFlags:flags];
	case ParamType::Arbitrary:
		return [api addCustomParameterWithName:name parameterID:host defaultValue:[[FxGripAEValue alloc] initWithBytes:toNSData(initial.flat) matchName:toNSString(effect.matchName) parameterID:host] parameterFlags:flags];
	case ParamType::TopicStart:
		return [api startParameterSubGroup:name parameterID:host parameterFlags:flags];
	case ParamType::TopicEnd:
		return [api endParameterSubGroup];
	case ParamType::Button:
		return [api addPushButtonWithName:name parameterID:host selector:NSSelectorFromString([FxGripParameterUtility clickSelectorNameForParameter:static_cast<FxParameterId>(host)]) parameterFlags:flags];
	}
	return NO;
}

}  // namespace

void HostValue::encode(ByteWriter& writer) const
{
	for (const double number : numbers) {
		writer.f64(number);
	}
	writer.bytes(flat);
}

bool HostValue::decode(ByteReader& reader, HostValue& out)
{
	return std::all_of(out.numbers.begin(), out.numbers.end(), [&](double& number) { return reader.f64(number); }) && reader.bytes(out.flat);
}

ParamValue toParamValue(const ParamSpec& spec, const HostValue& value, Point2D layerSize)
{
	const auto& [a, b, c] = value.numbers;
	switch (spec.type) {
	case ParamType::FloatSlider:
		return spec.integer ? ParamValue{Value(toInt(a)), nullptr} : ParamValue{Value(a / unitOf(spec)), nullptr};
	case ParamType::Angle:
		return {Value(-a * kDegrees), nullptr};
	case ParamType::Checkbox:
		return {Value(a != 0), nullptr};
	case ParamType::Popup:
		return {Value(toInt(a) + 1), nullptr};
	case ParamType::Color:
		return {Value(RGB{a, b, c}), nullptr};
	case ParamType::Point:
		return {Value(Point2D{a * layerSize.x, (1 - b) * layerSize.y}), nullptr};
	case ParamType::Point3D:
		return {Value(Point3D{a * layerSize.x, (1 - b) * layerSize.y, c * layerSize.y}), nullptr};
	case ParamType::Arbitrary: {
		// AEGrip reads into a copy of the default, and an instance state would keep the default's entries.
		static const ArbitraryTypeOf<InstanceState> kEmptyState;
		const FlatType& type = spec.id == kParameterIdInstanceState ? static_cast<const FlatType&>(kEmptyState) : *spec.arbitrary;
		Result<std::shared_ptr<void>> read = type.unflatten(value.flat);
		if (!read.ok()) {
			logOnce("The stored value of " + spec.name + " cannot be read, and its default stands in. " + read.error().describe());
			return {};
		}
		return {{}, std::move(read.value())};
	}
	default:
		return {};
	}
}

HostValue toHostValue(const ParamSpec& spec, const ParamValue& value, Point2D layerSize)
{
	HostValue out;
	auto& [a, b, c] = out.numbers;
	const auto part = [](double pixels, double size) { return size > 0 ? pixels / size : 0.0; };
	switch (spec.type) {
	case ParamType::FloatSlider:
		a = spec.integer ? value.value.toInt() : value.value.toDouble() * unitOf(spec);
		break;
	case ParamType::Angle:
		a = -value.value.toDouble() / kDegrees;
		break;
	case ParamType::Checkbox:
		a = value.value.toBool() ? 1 : 0;
		break;
	case ParamType::Popup:
		a = value.value.toInt() - 1;
		break;
	case ParamType::Color: {
		const RGB color = value.value.as<RGB>();
		out.numbers = {color.r, color.g, color.b};
		break;
	}
	case ParamType::Point: {
		const Point2D point = value.value.as<Point2D>();
		out.numbers = {part(point.x, layerSize.x), 1 - part(point.y, layerSize.y), 0};
		break;
	}
	case ParamType::Point3D: {
		const Point3D point = value.value.as<Point3D>();
		out.numbers = {part(point.x, layerSize.x), 1 - part(point.y, layerSize.y), part(point.z, layerSize.y)};
		break;
	}
	case ParamType::Arbitrary:
		out.flat = spec.arbitrary->flatten(value.arbitrary.get());
		break;
	default:
		break;
	}
	return out;
}

HostValue defaultHostValue(const ParamSpec& spec)
{
	if (!spec.hasValue()) {
		return {};
	}
	// A layer of 100 pixels turns the percentages of a point into parts.
	constexpr Point2D kHundred{100, 100};
	return toHostValue(spec, spec.initialValue(kHundred), kHundred);
}

Error readHost(id<FxParameterRetrievalAPI_v6> api, const ParamSpec& spec, CMTime time, HostValue& out)
{
	const UInt32 host = hostIdOf(spec);
	auto& [a, b, c] = out.numbers;
	BOOL read = NO;
	switch (spec.type) {
	case ParamType::FloatSlider:
	case ParamType::Popup: {
		if (spec.type == ParamType::FloatSlider && !spec.integer) {
			read = [api getFloatValue:&a fromParameter:host atTime:time];
			break;
		}
		int number = 0;
		read = [api getIntValue:&number fromParameter:host atTime:time];
		a = number;
		break;
	}
	case ParamType::Angle:
		read = [api getFloatValue:&a fromParameter:host atTime:time];
		break;
	case ParamType::Checkbox: {
		BOOL isOn = NO;
		read = [api getBoolValue:&isOn fromParameter:host atTime:time];
		a = isOn ? 1 : 0;
		break;
	}
	case ParamType::Color:
		read = [api getRedValue:&a greenValue:&b blueValue:&c fromParameter:host atTime:time];
		break;
	case ParamType::Point:
		read = [api getXValue:&a YValue:&b fromParameter:host atTime:time];
		break;
	case ParamType::Point3D:
		read = [api getXValue:&a YValue:&b fromParameter:host atTime:time] && [api getFloatValue:&c fromParameter:host + kDepthOffset atTime:time];
		break;
	case ParamType::Arbitrary: {
		NSObject<NSSecureCoding, NSCopying>* value = nil;
		read = [api getCustomParameterValue:&value fromParameter:host atTime:time];
		if (read && [value isKindOfClass:FxGripAEValue.class]) {
			out.flat = toBytes(((FxGripAEValue*)value).bytes);
		} else if (read) {
			out = defaultHostValue(spec);
		}
		break;
	}
	default:
		return Error::none();
	}
	return read ? Error::none() : refused(spec, "the value cannot be read");
}

Error writeHost(id<FxParameterSettingAPI_v5> api, const ParamSpec& spec, const std::string& matchName, CMTime time, const HostValue& value)
{
	const UInt32 host = hostIdOf(spec);
	const auto& [a, b, c] = value.numbers;
	BOOL wrote = NO;
	switch (spec.type) {
	case ParamType::FloatSlider:
		wrote = spec.integer ? [api setIntValue:toInt(a) toParameter:host atTime:time] : [api setFloatValue:a toParameter:host atTime:time];
		break;
	case ParamType::Angle:
		// FxPlug reads an angle in radians and takes it in degrees.
		wrote = [api setFloatValue:a * kDegrees toParameter:host atTime:time];
		break;
	case ParamType::Checkbox:
		wrote = [api setBoolValue:a != 0 toParameter:host atTime:time];
		break;
	case ParamType::Popup:
		wrote = [api setIntValue:toInt(a) toParameter:host atTime:time];
		break;
	case ParamType::Color:
		wrote = [api setRedValue:a greenValue:b blueValue:c toParameter:host atTime:time];
		break;
	case ParamType::Point:
		wrote = [api setXValue:a YValue:b toParameter:host atTime:time];
		break;
	case ParamType::Point3D:
		wrote = [api setXValue:a YValue:b toParameter:host atTime:time] && [api setFloatValue:c toParameter:host + kDepthOffset atTime:time];
		break;
	case ParamType::Arbitrary:
		wrote = [api setCustomParameterValue:[[FxGripAEValue alloc] initWithBytes:toNSData(value.flat) matchName:toNSString(matchName) parameterID:host] toParameter:host atTime:time];
		break;
	default:
		return refused(spec, "the parameter has no value to write");
	}
	return wrote ? Error::none() : refused(spec, "the value cannot be written");
}

Error readHostPath(id<FxGripAPIAccessing> apis, const ParamSpec& spec, CMTime time, PathData& out)
{
	out = {};
	FxPathID pathId = nullptr;
	if (![apis.paramGetAPIv6 getPathID:&pathId fromParameter:hostIdOf(spec) atTime:time]) {
		return refused(spec, "the path cannot be read");
	}
	if (pathId == nullptr) {
		return Error::none();
	}
	id<FxPathAPI_v3> paths = apis.pathAPIv3;
	BOOL isOpen = NO;
	NSUInteger count = 0;
	NSError* failure = nil;
	if (paths == nil || ![paths isPath:pathId open:&isOpen atTime:time error:&failure] || ![paths numberOfVertices:&count inPath:pathId atTime:time error:&failure]) {
		return refused(spec, "the path of the application cannot be read").with("reason", fromNSString(failure.localizedDescription));
	}
	std::vector<PathVertex> vertices;
	for (NSUInteger i = 0; i < count; ++i) {
		FxVertex vertex{};
		if (![paths vertex:&vertex atIndex:i ofPath:pathId atTime:time error:&failure]) {
			return refused(spec, "a vertex cannot be read").with("reason", fromNSString(failure.localizedDescription));
		}
		vertices.push_back({{vertex.location.x, vertex.location.y}, {vertex.inTangent.x, vertex.inTangent.y}, {vertex.outTangent.x, vertex.outTangent.y}, vertex.xSplineWeight,
		                    vertex.interpStyle <= kFxPathStyle_Rectangle ? static_cast<PathStyle>(vertex.interpStyle) : PathStyle::Linear});
	}
	out = PathData(vertices, !isOpen);
	return Error::none();
}

PathData toLayerPath(const PathData& path, Point2D scale, double layerHeight)
{
	std::vector<PathVertex> vertices = path.vertices();
	for (PathVertex& vertex : vertices) {
		vertex.location = {vertex.location.x * scale.x, layerHeight - vertex.location.y * scale.y};
		vertex.inTangent = {vertex.inTangent.x * scale.x, -vertex.inTangent.y * scale.y};
		vertex.outTangent = {vertex.outTangent.x * scale.x, -vertex.outTangent.y * scale.y};
	}
	return PathData(vertices, path.closed());
}

Error addParameters(id<FxGripAPIAccessing> apis, const ParamTable& params, const HostProfile& profile, const EffectDescriptor& effect)
{
	id<FxParameterCreationAPI_v5> api = apis.paramCreateAPIv5;
	for (const ParamSpec& spec : params.specs()) {
		if (spec.isOfferedBy(profile) && !addParameter(api, spec, effect)) {
			return refused(spec, "the parameter cannot be added").with("type", std::string(toString(spec.type)));
		}
	}
	if (effect.optionsDialog) {
		NSString* name = effect.optionsName.empty() ? @"Options…" : toNSString(effect.optionsName);
		SEL click = NSSelectorFromString([FxGripParameterUtility clickSelectorNameForParameter:static_cast<FxParameterId>(kOptionsButtonId)]);
		if (![api addPushButtonWithName:name parameterID:kOptionsButtonId selector:click parameterFlags:kFxParameterFlag_NOSTATE]) {
			return Error::make(ErrorCode::HostCall, "The application refused a parameter.", "the options button cannot be added");
		}
	}
	return Error::none();
}

/*! Half a tick in seconds for a time that can be rounded, and 0 for one at a coarse timescale, which is
	exact. The limit is that of FxGripTimecode. */
static double roundingOf(CMTime time) noexcept
{
	constexpr std::int32_t kSmallestRoundedTimescale = 600;
	return CMTIME_IS_NUMERIC(time) && time.timescale >= kSmallestRoundedTimescale ? 0.5 / time.timescale : 0;
}

HostTime toHostTime(CMTime time, CMTime origin, Rational frameRate) noexcept
{
	const double rounding = roundingOf(time) + roundingOf(origin);
	if (CMTIME_IS_NUMERIC(time) && CMTIME_IS_NUMERIC(origin)) {
		time = CMTimeSubtract(time, origin);
	}
	if (!CMTIME_IS_NUMERIC(time)) {
		return HostTime();
	}
	const HostTime stated(time.value, time.timescale);
	const std::optional<HostTime> frame = HostTime::ofFrame(std::llround(stated.frames(frameRate)), frameRate);
	if (!frame) {
		return stated;
	}
	// The products stay exact, since the seconds of a long timeline leave a double little room below a tick.
	const __int128 distance = static_cast<__int128>(stated.value()) * frame->scale() - static_cast<__int128>(frame->value()) * stated.scale();
	const double seconds = std::abs(static_cast<double>(distance)) / (static_cast<double>(stated.scale()) * static_cast<double>(frame->scale()));
	return seconds <= rounding * (1 + 1e-9) ? *frame : stated;
}

CMTime toCMTime(HostTime time, CMTime origin) noexcept
{
	constexpr std::int64_t kMost = std::numeric_limits<std::int32_t>::max();
	CMTime out = time.scale() <= kMost ? CMTimeMake(time.value(), static_cast<std::int32_t>(time.scale())) : CMTimeMakeWithSeconds(time.seconds(), 1'000'000'000);
	return CMTIME_IS_NUMERIC(origin) ? CMTimeAdd(out, origin) : out;
}

NSData* toNSData(const Bytes& bytes)
{
	return [NSData dataWithBytes:bytes.data() length:bytes.size()];
}

Bytes toBytes(NSData* data)
{
	const auto* first = static_cast<const std::uint8_t*>(data.bytes);
	return first == nullptr ? Bytes() : Bytes(first, first + data.length);
}

NSArray<NSString*>* menuEntries(const std::vector<PopupEntry>& entries)
{
	NSMutableArray<NSString*>* out = [NSMutableArray arrayWithCapacity:entries.size()];
	for (const PopupEntry& entry : entries) {
		// FxPlug has no line between entries. The row stays, because a project keeps the place of the chosen one.
		[out addObject:entry.isSeparator() ? @"-" : toNSString(entry.label)];
	}
	return out;
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
