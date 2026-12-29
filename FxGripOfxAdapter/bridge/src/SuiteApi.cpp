// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <ofxgrip/ofx/api/SuiteApi.hpp>

#include <ofxgrip/core/Plist.hpp>

#include <algorithm>
#include <cstdlib>
#include <sstream>

OFXGRIP_NAMESPACE_BEGIN

Error ParameterApiV1::keyCount(OfxParamHandle parameter, unsigned& out) const
{
	std::vector<Time> times;
	const Error e = parameter->keyTimes(times);
	out = static_cast<unsigned>(times.size());
	return e;
}

Error ParameterApiV1::keyTime(OfxParamHandle parameter, unsigned index, Time& out) const
{
	std::vector<Time> times;
	if (Error e = parameter->keyTimes(times)) {
		return e;
	}
	if (index >= times.size()) {
		return Error::make(ErrorCode::BadIndex, "The parameter has no such keyframe").with("index", std::to_string(index));
	}
	out = times[index];
	return Error::none();
}

Error ParameterApiV1::integrate(OfxParamHandle parameter, Time from, Time to, double* sum, int count)
{
	const int steps = std::clamp(static_cast<int>(std::ceil(std::abs(to - from))), 1, 100000);
	const double step = (to - from) / steps;
	std::array<double, 4> value{};
	for (int i = 0; i <= steps; ++i) {
		if (Error e = parameter->readNumbers(from + step * i, value.data(), count)) {
			return e;
		}
		for (int n = 0; n < count; ++n) {
			sum[n] += value[static_cast<std::size_t>(n)] * step * (i == 0 || i == steps ? 0.5 : 1.0);
		}
	}
	return Error::none();
}

Error ParameterApiV1::readText(OfxParamHandle parameter, std::optional<Time> time, char** out)
{
	thread_local std::string text;
	std::string read;
	if (Error e = parameter->readText(time, read)) {
		return e;
	}
	text = std::move(read);
	*out = text.data();
	return Error::none();
}

Error ParameterApiV1::readBytes(OfxParamHandle parameter, std::optional<Time> time, OfxBytes* out)
{
	thread_local Bytes bytes;
	std::string text;
	if (Error e = parameter->readText(time, text)) {
		return e;
	}
	Bytes read;
	if (!text.empty() && !base64Decode(text, read)) {
		return Error::make(ErrorCode::Value, "The stored bytes are unreadable");
	}
	bytes = std::move(read);
	*out = {bytes.data(), bytes.size()};
	return Error::none();
}

Error ParameterApiV1::writeBytes(OfxParamHandle parameter, std::optional<Time> time, const OfxBytes& bytes)
{
	return parameter->writeText(time, base64Encode(Bytes(bytes.data, bytes.data + bytes.length)));
}

// ---- curves -------------------------------------------------------------------------------------

std::string encodeParametricCurves(const ParametricCurves& curves)
{
	std::ostringstream out;
	out.imbue(std::locale::classic());
	out.precision(17);
	for (const std::vector<Point2D>& curve : curves) {
		for (const Point2D& point : curve) {
			out << point.x << ' ' << point.y << ' ';
		}
		out << ';';
	}
	return out.str();
}

bool decodeParametricCurves(const std::string& text, ParametricCurves& out)
{
	out.clear();
	std::istringstream lines(text);
	for (std::string line; std::getline(lines, line, ';');) {
		std::istringstream numbers(line);
		numbers.imbue(std::locale::classic());
		std::vector<Point2D>& curve = out.emplace_back();
		for (Point2D point; numbers >> point.x;) {
			if (!(numbers >> point.y)) {
				return false;
			}
			curve.push_back(point);
		}
		if (!numbers.eof()) {
			return false;
		}
	}
	return true;
}

namespace {

template <typename Work>
Error withCurve(OfxParamHandle parameter, int curve, bool write, const Work& work)
{
	std::string text;
	if (Error e = parameter->readText(std::nullopt, text)) {
		return e;
	}
	ParametricCurves curves;
	if (!decodeParametricCurves(text, curves)) {
		return Error::make(ErrorCode::Value, "The stored curves are unreadable");
	}
	if (curve < 0 || static_cast<std::size_t>(curve) >= curves.size()) {
		return Error::make(ErrorCode::BadIndex, "The parameter has no such curve").with("curve", std::to_string(curve));
	}
	std::vector<Point2D>& points = curves[static_cast<std::size_t>(curve)];
	if (Error e = work(points)) {
		return e;
	}
	if (!write) {
		return Error::none();
	}
	std::stable_sort(points.begin(), points.end(), [](const Point2D& a, const Point2D& b) { return a.x < b.x; });
	return parameter->writeText(std::nullopt, encodeParametricCurves(curves));
}

Error noSuchPoint(int index)
{
	return Error::make(ErrorCode::BadIndex, "The curve has no such point").with("index", std::to_string(index));
}

bool has(const std::vector<Point2D>& points, int index)
{
	return index >= 0 && static_cast<std::size_t>(index) < points.size();
}

}  // namespace

Error ParametricApiV1::value(OfxParamHandle parameter, int curve, Time, double position, double& out) const
{
	return withCurve(parameter, curve, false, [&](std::vector<Point2D>& points) {
		out = position;
		if (points.empty()) {
			return Error::none();
		}
		const auto after = std::find_if(points.begin(), points.end(), [&](const Point2D& p) { return p.x >= position; });
		if (after == points.begin() || after == points.end()) {
			out = after == points.end() ? points.back().y : points.front().y;
			return Error::none();
		}
		const Point2D& a = *(after - 1);
		const double span = after->x - a.x;
		out = span > 0.0 ? a.y + (after->y - a.y) * (position - a.x) / span : after->y;
		return Error::none();
	});
}

Error ParametricApiV1::pointCount(OfxParamHandle parameter, int curve, Time, int& out) const
{
	return withCurve(parameter, curve, false, [&](std::vector<Point2D>& points) {
		out = static_cast<int>(points.size());
		return Error::none();
	});
}

Error ParametricApiV1::point(OfxParamHandle parameter, int curve, Time, int index, Point2D& out) const
{
	return withCurve(parameter, curve, false, [&](std::vector<Point2D>& points) {
		if (!has(points, index)) {
			return noSuchPoint(index);
		}
		out = points[static_cast<std::size_t>(index)];
		return Error::none();
	});
}

Error ParametricApiV1::setPoint(OfxParamHandle parameter, int curve, Time, int index, Point2D point, bool) const
{
	return withCurve(parameter, curve, true, [&](std::vector<Point2D>& points) {
		if (!has(points, index)) {
			return noSuchPoint(index);
		}
		points[static_cast<std::size_t>(index)] = point;
		return Error::none();
	});
}

Error ParametricApiV1::addPoint(OfxParamHandle parameter, int curve, Time, Point2D point, bool) const
{
	return withCurve(parameter, curve, true, [&](std::vector<Point2D>& points) {
		points.push_back(point);
		return Error::none();
	});
}

Error ParametricApiV1::deletePoint(OfxParamHandle parameter, int curve, int index) const
{
	return withCurve(parameter, curve, true, [&](std::vector<Point2D>& points) {
		if (!has(points, index)) {
			return noSuchPoint(index);
		}
		points.erase(points.begin() + index);
		return Error::none();
	});
}

Error ParametricApiV1::deleteAllPoints(OfxParamHandle parameter, int curve) const
{
	return withCurve(parameter, curve, true, [](std::vector<Point2D>& points) {
		points.clear();
		return Error::none();
	});
}

OFXGRIP_NAMESPACE_END
