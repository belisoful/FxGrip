// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
//
// OfxGrip's file without the names of OpenFX, and with parameter IDs that stay the same between runs.
#include <ofxgrip/ofx/effect/ParamDeclaration.hpp>

#include <ofxgrip/ofx/effect/Lowering.hpp>

#include <ofxgrip/core/Codec.hpp>


#include <algorithm>
#include <cmath>
#include <span>

OFXGRIP_NAMESPACE_BEGIN

const char* ofxParamTypeName(ParamType type) noexcept
{
	switch (type) {
	case ParamType::Double: return "double";
	case ParamType::Double2D: return "double2D";
	case ParamType::Double3D: return "double3D";
	case ParamType::Integer: return "integer";
	case ParamType::Integer2D: return "integer2D";
	case ParamType::Integer3D: return "integer3D";
	case ParamType::RGB: return "rgb";
	case ParamType::RGBA: return "rgba";
	case ParamType::Boolean: return "boolean";
	case ParamType::Choice: return "choice";
	case ParamType::StrChoice: return "strChoice";
	case ParamType::String: return "string";
	case ParamType::Blob: return "bytes";
	case ParamType::Custom: return "custom";
	case ParamType::Parametric: return "parametric";
	case ParamType::PushButton: return "pushButton";
	case ParamType::Group: return "group";
	case ParamType::Page: return "page";
	}
	return "";
}

int paramDimensions(ParamType type) noexcept
{
	switch (type) {
	case ParamType::Double:
	case ParamType::Integer:
	case ParamType::Boolean:
	case ParamType::Choice:
		return 1;
	case ParamType::Double2D:
	case ParamType::Integer2D:
		return 2;
	case ParamType::Double3D:
	case ParamType::Integer3D:
	case ParamType::RGB:
		return 3;
	case ParamType::RGBA:
		return 4;
	default:
		return 0;
	}
}

bool paramIsInteger(ParamType type) noexcept
{
	switch (type) {
	case ParamType::Integer:
	case ParamType::Integer2D:
	case ParamType::Integer3D:
	case ParamType::Boolean:
	case ParamType::Choice:
		return true;
	default:
		return false;
	}
}

bool paramHasValue(ParamType type) noexcept
{
	switch (type) {
	case ParamType::Parametric:
	case ParamType::PushButton:
	case ParamType::Group:
	case ParamType::Page:
		return false;
	default:
		return true;
	}
}

const char* ofxDoubleTypeName(DoubleType type) noexcept
{
	switch (type) {
	case DoubleType::Plain: return "plain";
	case DoubleType::Scale: return "scale";
	case DoubleType::Angle: return "angle";
	case DoubleType::RelativeTime: return "time";
	case DoubleType::AbsoluteTime: return "absoluteTime";
	case DoubleType::X: return "x";
	case DoubleType::Y: return "y";
	case DoubleType::XY: return "xY";
	case DoubleType::XAbsolute: return "xAbsolute";
	case DoubleType::YAbsolute: return "yAbsolute";
	case DoubleType::XYAbsolute: return "xYAbsolute";
	}
	return "plain";
}

const char* ofxStringModeName(StringMode mode) noexcept
{
	switch (mode) {
	case StringMode::SingleLine: return "singleLine";
	case StringMode::MultiLine: return "multiLine";
	case StringMode::FilePath: return "filePath";
	case StringMode::DirectoryPath: return "directoryPath";
	case StringMode::Label: return "label";
	case StringMode::RichText: return "richTextFormat";
	}
	return "singleLine";
}

const char* ofxCacheInvalidationName(CacheInvalidation invalidation) noexcept
{
	switch (invalidation) {
	case CacheInvalidation::ValueChange: return "valueChange";
	case CacheInvalidation::ValueChangeToEnd: return "valueChangeToEnd";
	case CacheInvalidation::All: return "all";
	}
	return "valueChange";
}

// ---- identifiers --------------------------------------------------------------------------------

Error ParameterIds::declare(const std::string& name, ParameterId id)
{
	const auto invalid = [&](const char* message) { return Error::make(ErrorCode::InvalidParameter, message).with("parameter", name).with("id", std::to_string(id)); };
	if (id == kParameterIdRoot) {
		return invalid("A parameter cannot have the identifier 0");
	}
	if (isReservedParameterId(id)) {
		return invalid("The identifiers from 9991 to 9999 belong to the framework");
	}
	if (id >= kParameterIdAssignedFirst) {
		return invalid("The framework assigns the identifiers from 0x80000000 on");
	}
	return record(name, id);
}

Error ParameterIds::record(const std::string& name, ParameterId id)
{
	const auto invalid = [&](const char* message) { return Error::make(ErrorCode::InvalidParameter, message).with("parameter", name).with("id", std::to_string(id)); };
	std::lock_guard<std::mutex> lock(mutex_);
	if (const auto it = byId_.find(id); it != byId_.end() && it->second != name) {
		return invalid("Two parameters have the same identifier").with("other", it->second);
	}
	if (const auto it = byName_.find(name); it != byName_.end() && it->second != id) {
		return invalid("A parameter has one identifier in every context");
	}
	byName_[name] = id;
	byId_[id] = name;
	return Error::none();
}

ParameterId ParameterIds::resolve(const std::string& name)
{
	std::lock_guard<std::mutex> lock(mutex_);
	if (const auto known = byName_.find(name); known != byName_.end()) {
		return known->second;
	}
	// A saved project names the FxPlug parameter by this number, so it comes from the name alone.
	// `bridge::planParameters` fails when two names share one.
	const ParameterId id = bridge::stableParameterId(name);
	byName_[name] = id;
	byId_.try_emplace(id, name);
	return id;
}

// ---- values -------------------------------------------------------------------------------------

namespace detail {

namespace {

int rounded(double value) noexcept
{
	return static_cast<int>(std::lround(value));
}

}  // namespace

std::vector<double> valueNumbers(const Value& value)
{
	if (const Point2D* p = value.tryAs<Point2D>()) {
		return {p->x, p->y};
	}
	if (const Point3D* p = value.tryAs<Point3D>()) {
		return {p->x, p->y, p->z};
	}
	if (const RGB* c = value.tryAs<RGB>()) {
		return {c->r, c->g, c->b};
	}
	if (const RGBA* c = value.tryAs<RGBA>()) {
		return {c->r, c->g, c->b, c->a};
	}
	return value.empty() ? std::vector<double>{} : std::vector<double>{value.toDouble(0.0)};
}

template <>
Value paramValue<Integer2D>(const Integer2D& value)
{
	return Value(Point2D{static_cast<double>(value.x), static_cast<double>(value.y)});
}
template <>
Value paramValue<Integer3D>(const Integer3D& value)
{
	return Value(Point3D{static_cast<double>(value.x), static_cast<double>(value.y), static_cast<double>(value.z)});
}
template <>
double paramValueAs<double>(const Value& value, const double& fallback)
{
	return value.toDouble(fallback);
}
template <>
int paramValueAs<int>(const Value& value, const int& fallback)
{
	return value.toInt(fallback);
}
template <>
bool paramValueAs<bool>(const Value& value, const bool& fallback)
{
	return value.toBool(fallback);
}
template <>
Integer2D paramValueAs<Integer2D>(const Value& value, const Integer2D& fallback)
{
	const Point2D* p = value.tryAs<Point2D>();
	return p != nullptr ? Integer2D{rounded(p->x), rounded(p->y)} : fallback;
}
template <>
Integer3D paramValueAs<Integer3D>(const Value& value, const Integer3D& fallback)
{
	const Point3D* p = value.tryAs<Point3D>();
	return p != nullptr ? Integer3D{rounded(p->x), rounded(p->y), rounded(p->z)} : fallback;
}

}  // namespace detail

// ---- curve samples ------------------------------------------------------------------------------

std::string curveSamplesKey(std::string_view name)
{
	return "ofxgrip.curve." + std::string(name);
}

Bytes encodeCurveSamples(Point2D range, const std::vector<std::vector<double>>& curves)
{
	Bytes out;
	ByteWriter w(out);
	w.f64(range.x);
	w.f64(range.y);
	w.u32(static_cast<std::uint32_t>(curves.size()));
	w.u32(curves.empty() ? 0 : static_cast<std::uint32_t>(curves.front().size()));
	for (const std::vector<double>& curve : curves) {
		for (double v : curve) {
			w.f64(v);
		}
	}
	return out;
}

std::optional<double> curveSampleAt(const Bytes& samples, int curve, double position)
{
	constexpr std::size_t kHeader = 24;
	ByteReader r(samples);
	Point2D range;
	std::uint32_t curves = 0;
	std::uint32_t count = 0;
	if (!r.f64(range.x) || !r.f64(range.y) || !r.u32(curves) || !r.u32(count)) {
		return std::nullopt;
	}
	if (curve < 0 || static_cast<std::uint32_t>(curve) >= curves || count == 0 || samples.size() != kHeader + std::size_t{curves} * count * 8) {
		return std::nullopt;
	}
	const double span = range.y - range.x;
	const double at = span > 0.0 && std::isfinite(position) ? std::clamp((position - range.x) / span, 0.0, 1.0) * (count - 1) : 0.0;
	const auto low = static_cast<std::size_t>(at);
	const std::size_t high = std::min<std::size_t>(low + 1, count - 1);
	const auto value = [&](std::size_t index) {
		double v = 0;
		const std::size_t offset = kHeader + (static_cast<std::size_t>(curve) * count + index) * 8;
		ByteReader entry(std::span<const std::uint8_t>(samples).subspan(offset));
		entry.f64(v);
		return v;
	};
	const double t = at - static_cast<double>(low);
	return value(low) * (1.0 - t) + value(high) * t;
}

double ParametricParam::in(const RenderSnapshot& snapshot, int curve, double position) const
{
	const Bytes* samples = snapshot.extra(curveSamplesKey(name));
	return samples != nullptr ? curveSampleAt(*samples, curve, position).value_or(position) : position;
}

OFXGRIP_NAMESPACE_END
