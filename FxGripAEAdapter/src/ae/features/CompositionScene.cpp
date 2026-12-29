// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/CompositionScene.hpp>

#include <aegrip/ae/host/SystemServices.hpp>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <limits>
#include <numeric>
#include <optional>
#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

/*! A direction of the composition in the scene, one long. */
Float3 direction(const std::array<double, 4>& row) noexcept
{
	const Float3 turned{static_cast<float>(row[0]), static_cast<float>(-row[1]), static_cast<float>(-row[2])};
	return length(turned) > 1e-12f ? normalize(turned) : Float3{0, 0, -1};
}

Float3 place(const std::array<double, 4>& row, Point2D center, double unit) noexcept
{
	return {static_cast<float>((row[0] - center.x) / unit), static_cast<float>((center.y - row[1]) / unit), static_cast<float>(-row[2] / unit)};
}

LightKind kindOf(CompositionLightKind kind) noexcept
{
	switch (kind) {
	case CompositionLightKind::Parallel:
		return LightKind::Directional;
	case CompositionLightKind::Spot:
		return LightKind::Spot;
	case CompositionLightKind::Ambient:
		return LightKind::Ambient;
	default:
		return LightKind::Point;
	}
}

}  // namespace

HostTime framesFrom(HostTime time, Rational rate, std::int64_t frames) noexcept
{
	constexpr std::int64_t kMost = std::numeric_limits<std::int64_t>::max() / 4;
	const std::optional<HostTime> step = HostTime::ofFrame(frames, rate);
	if (frames == 0 || !step) {
		return time;
	}
	const std::int64_t reduced = step->scale() / std::gcd(step->value(), step->scale());
	const std::int64_t factor = reduced / std::gcd(time.scale(), reduced);
	if (time.scale() <= kMost / factor) {
		const std::int64_t scale = time.scale() * factor;
		const std::optional<HostTime> from = time.atScale(scale);
		const std::optional<HostTime> by = step->atScale(scale);
		if (from && by && std::abs(from->value()) < kMost && std::abs(by->value()) < kMost) {
			return HostTime(from->value() + by->value(), scale);
		}
	}
	return HostTime(time.value() + std::llround(step->seconds() * static_cast<double>(time.scale())), time.scale());
}

SceneCamera sceneCamera(const CompositionCamera& camera, Point2D layerSize, const SceneCamera& like)
{
	SceneCamera out = like;
	const double unit = std::max(1.0, layerSize.y);
	const Float3 right = direction(camera.toWorld[0]);
	// The scene's camera looks down its own -z with y up, so its y and z axes turn round.
	const Float3 up = direction(camera.toWorld[1]) * -1.0f;
	const Float3 back = direction(camera.toWorld[2]) * -1.0f;
	const Float3 eye = place(camera.toWorld[3], {camera.imageWidth / 2, camera.imageHeight / 2}, unit);
	out.cameraToWorld.columns[0] = {right.x, right.y, right.z, 0};
	out.cameraToWorld.columns[1] = {up.x, up.y, up.z, 0};
	out.cameraToWorld.columns[2] = {back.x, back.y, back.z, 0};
	out.cameraToWorld.columns[3] = {eye.x, eye.y, eye.z, 1};
	if (camera.distanceToImagePlane > 0) {
		out.focalLength = static_cast<float>(out.sensorHeight * camera.distanceToImagePlane / unit);
	}
	return out;
}

SceneLight sceneLight(const CompositionLight& light, Point2D center, double layerHeight)
{
	SceneLight out;
	out.kind = kindOf(light.kind);
	out.color = light.color;
	out.intensity = static_cast<float>(light.intensity);
	if (out.kind != LightKind::Ambient) {
		out.position = place(light.toWorld[3], center, std::max(1.0, layerHeight));
		out.direction = direction(light.toWorld[2]);
	}
	if (out.kind == LightKind::Spot) {
		const double feather = std::clamp(light.coneFeather, 0.0, 1.0);
		out.coneAngle = static_cast<float>(light.coneAngle * (1 - feather));
		out.falloffAngle = static_cast<float>(light.coneAngle * feather);
	}
	return out;
}

void useComposition(PreRender& pre, SceneSnapshot& scene)
{
	const RenderInfo& info = pre.info();
	const Point2D layer{info.layerWidth / info.downsample.x, info.layerHeight / info.downsample.y};
	try {
		SceneSnapshot found = scene;
		Point2D center{layer.x / 2, layer.y / 2};
		const auto cameraAt = [&](std::int64_t frames) { return pre.camera(framesFrom(info.time, info.frameRate, frames)); };
		if (const std::optional<CompositionCamera> camera = cameraAt(0)) {
			const auto placeOf = [&](const std::optional<CompositionCamera>& at) { return at ? std::optional<Float4x4>(sceneCamera(*at, layer, scene.camera).cameraToWorld) : std::nullopt; };
			center = {camera->imageWidth / 2, camera->imageHeight / 2};
			found.camera = sceneCamera(*camera, layer, scene.camera);
			found.previousCamera = placeOf(cameraAt(-1));
			found.nextCamera = placeOf(cameraAt(1));
		}
		const std::vector<CompositionLight> lights = pre.lights(info.time);
		if (!lights.empty()) {
			found.lights.clear();
			for (const CompositionLight& light : lights) {
				if (found.lights.size() < SceneSnapshot::kMaximumLights) {
					found.lights.push_back(sceneLight(light, center, layer.y));
				}
			}
		}
		scene = std::move(found);
	} catch (const AEGripException& failure) {
		systemLog().warning(std::string("The composition's camera and lights were not read: ") + failure.what());
	}
}

AEGRIP_NAMESPACE_END
