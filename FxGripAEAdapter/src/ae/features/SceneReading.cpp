// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/SceneReading.hpp>

#include <algorithm>
#include <cctype>
#include <numbers>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

using Form = SceneParameter::Form;

constexpr double kFarthestPlace = 1000000;

Float3 toFloat3(const Point3D& p) noexcept
{
	return {static_cast<float>(p.x), static_cast<float>(p.y), static_cast<float>(p.z)};
}

class ParameterList {
public:
	void group(std::string key, std::string label) { out_.push_back({Form::Group, std::move(key), std::move(label), 0, 0, 0, 0, 0, {}, {}}); }
	SceneParameter& add(Form form, std::string_view field, std::string label, double value, double minimum, double maximum, double shownMinimum, double shownMaximum)
	{
		return out_.emplace_back(SceneParameter{form, sceneParameterKey(field, light), std::move(label), value, minimum, maximum, shownMinimum, shownMaximum, {}, rule});
	}
	void place(std::string_view field, const std::string& label, const Point3D& start)
	{
		for (const auto& [axis, value] : {std::pair{"X", start.x}, std::pair{"Y", start.y}, std::pair{"Z", start.z}}) {
			add(Form::Number, std::string(field) + axis, label + " " + axis, value, -kFarthestPlace, kFarthestPlace, -5, 5);
		}
	}
	std::vector<SceneParameter> take() { return std::move(out_); }

	unsigned light{0};
	std::string rule;

private:
	std::vector<SceneParameter> out_;
};

void addLight(ParameterList& list, unsigned n)
{
	const std::string number = std::to_string(n);
	const std::string kind = sceneParameterKey("kind", n);
	list.light = n;
	list.group("light" + number, "Light " + number);
	list.rule.clear();
	list.add(Form::Menu, "kind", "Kind", 0, 0, 0, 0, 0);
	list.rule = kind + " != 'off'";
	list.add(Form::Color, "color", "Color", 1, 0, 1, 0, 1);
	list.add(Form::Number, "intensity", "Intensity", 1, 0, 1000, 0, 4);
	list.rule = kind + " in ('directional', 'point', 'spot')";
	list.place("position", "Position", {0, 0, 1});
	list.place("target", "Target", {0, 0, 0});
	list.rule = kind + " == 'spot'";
	list.add(Form::Number, "cone", "Cone Angle", 45, 0, 180, 0, 180);
	list.add(Form::Number, "falloff", "Falloff Angle", 0, 0, 180, 0, 90);
}

/*! Reads parameters at one time. A name the source lacks, and a value of another kind, leave `out`. The
    first failure stays. */
class Reader {
public:
	Reader(const SceneSource& source, Time time) : source_(source), time_(time) {}

	bool has(const std::string& key) const { return source_.has(key); }
	const Error& error() const noexcept { return error_; }

	template <typename T>
	void read(const std::string& key, T& out)
	{
		Value value;
		if (error_ || !has(key)) {
			return;
		}
		error_ = source_.read(key, time_, value);
		if (const T* found = value.tryAs<T>(); found != nullptr && !error_) {
			out = *found;
		}
	}
	void number(const std::string& key, float& out)
	{
		double value = out;
		read(key, value);
		out = static_cast<float>(value);
	}
	void place(const std::string& key, Point3D& out)
	{
		read(key, out);
		read(key + "X", out.x);
		read(key + "Y", out.y);
		read(key + "Z", out.z);
	}

private:
	const SceneSource& source_;
	Time time_;
	Error error_;
};

Float4x4 readCameraPlace(Reader& reader)
{
	Point3D position = kSceneCameraPosition;
	Point3D target;
	double roll = 0;
	reader.place(sceneParameterKey("position"), position);
	reader.place(sceneParameterKey("target"), target);
	reader.read(sceneParameterKey("roll"), roll);
	return SceneCamera::lookAt(toFloat3(position), toFloat3(target), static_cast<float>(roll * std::numbers::pi / 180.0));
}

void readLight(Reader& reader, unsigned n, std::vector<SceneLight>& lights)
{
	int kind = 0;
	reader.read(sceneParameterKey("kind", n), kind);
	if (kind <= 0 || kind >= static_cast<int>(kSceneLightKinds.size())) {
		return;
	}
	SceneLight light;
	light.kind = static_cast<LightKind>(kind - 1);
	Point3D position{0, 0, 1};
	Point3D target;
	reader.read(sceneParameterKey("color", n), light.color);
	reader.number(sceneParameterKey("intensity", n), light.intensity);
	reader.place(sceneParameterKey("position", n), position);
	reader.place(sceneParameterKey("target", n), target);
	reader.number(sceneParameterKey("cone", n), light.coneAngle);
	reader.number(sceneParameterKey("falloff", n), light.falloffAngle);
	light.position = toFloat3(position);
	const Float3 toward = toFloat3(target) - light.position;
	light.direction = length(toward) > 1e-12f ? normalize(toward) : Float3{0, 0, -1};
	lights.push_back(light);
}

}  // namespace

std::string sceneParameterKey(std::string_view field, unsigned light)
{
	std::string key = light == 0 ? std::string("camera") : "light" + std::to_string(light);
	if (!field.empty()) {
		key += static_cast<char>(std::toupper(static_cast<unsigned char>(field.front())));
		key.append(field.substr(1));
	}
	return key;
}

std::vector<SceneParameter> sceneParameters(unsigned lightCount)
{
	ParameterList list;
	SceneParameter& composition = list.add(Form::Toggle, {}, "Composition Camera and Lights", 1, 0, 1, 0, 1);
	composition.key = std::string(kSceneCompositionKey);
	composition.hint = "The camera and the lights of the composition take the place of the ones below, where the composition has some.";
	list.group("camera", "Camera");
	list.place("position", "Position", kSceneCameraPosition);
	list.place("target", "Target", {0, 0, 0});
	list.add(Form::Angle, "roll", "Roll", 0, 0, 0, 0, 0);
	list.add(Form::Number, "focalLength", "Focal Length", kSceneFocalLength, 1, 2000, 10, 300).hint = "The focal length in millimeters on a sensor 24 mm high.";
	list.add(Form::Number, "near", "Near Plane", 0.01, 0.0001, kFarthestPlace, 0.001, 10);
	list.add(Form::Number, "far", "Far Plane", 1000, 0.001, kFarthestPlace, 10, 10000);
	for (unsigned n = 1; n <= std::min(lightCount, kMaximumSceneLightParameters); ++n) {
		addLight(list, n);
	}
	return list.take();
}

Error captureScene(const SceneSource& source, Time time, double frameRate, SceneSnapshot& out)
{
	SceneSnapshot scene;
	if (frameRate > 0) {
		scene.frameDuration = static_cast<float>(1.0 / frameRate);
	}
	Reader now(source, time);
	scene.camera.cameraToWorld = readCameraPlace(now);
	now.number(sceneParameterKey("focalLength"), scene.camera.focalLength);
	now.number(sceneParameterKey("near"), scene.camera.nearPlane);
	now.number(sceneParameterKey("far"), scene.camera.farPlane);
	Reader before(source, time - 1);
	Reader after(source, time + 1);
	if (now.has(sceneParameterKey("position")) || now.has(sceneParameterKey("positionX"))) {
		scene.previousCamera = readCameraPlace(before);
		scene.nextCamera = readCameraPlace(after);
	}
	for (unsigned n = 1; n <= kMaximumSceneLightParameters && now.has(sceneParameterKey("kind", n)); ++n) {
		readLight(now, n, scene.lights);
	}
	for (const Reader* reader : {&now, &before, &after}) {
		if (reader->error()) {
			return reader->error();
		}
	}
	out = std::move(scene);
	return Error::none();
}

AEGRIP_NAMESPACE_END
