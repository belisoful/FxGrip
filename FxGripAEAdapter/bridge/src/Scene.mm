// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "Scene.hpp"

#include "Module.hpp"

#include <algorithm>
#include <cmath>
#include <numbers>

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

/*! FxPlug counts from the middle of the project too, with y up and z toward the viewer. */
Point3D toPlace(const FxPoint3D& point) noexcept
{
	return {point.x, -point.y, -point.z};
}

/*! Counts a place from the upper left corner of an image. */
void moveTo(CompositionMatrix& toWorld, Point2D fullSize) noexcept
{
	toWorld[3][0] += fullSize.x / 2;
	toWorld[3][1] += fullSize.y / 2;
}

double lengthOf(const Point3D& v) noexcept
{
	return std::sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
}

Point3D across(const Point3D& a, const Point3D& b) noexcept
{
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x};
}

Point3D unit(const Point3D& v) noexcept
{
	const double length = lengthOf(v);
	return length > 0 ? Point3D{v.x / length, v.y / length, v.z / length} : Point3D{0, 0, 1};
}

CompositionMatrix matrixOf(const Point3D& x, const Point3D& y, const Point3D& z, const Point3D& origin) noexcept
{
	return {{{x.x, x.y, x.z, 0}, {y.x, y.y, y.z, 0}, {z.x, z.y, z.z, 0}, {origin.x, origin.y, origin.z, 1}}};
}

/*! Axes with z along a direction. */
CompositionMatrix lookingAlong(const Point3D& direction, const Point3D& origin) noexcept
{
	const Point3D z = unit(direction);
	const Point3D up = std::abs(z.y) > 0.999 ? Point3D{0, 0, 1} : Point3D{0, 1, 0};
	const Point3D x = unit(across(up, z));
	return matrixOf(x, across(z, x), z, origin);
}

CompositionLightKind kindOf(FxLightType type) noexcept
{
	switch (type) {
	case kFxLightType_Ambient:
		return CompositionLightKind::Ambient;
	case kFxLightType_Directional:
		return CompositionLightKind::Parallel;
	case kFxLightType_Spot:
		return CompositionLightKind::Spot;
	default:
		return CompositionLightKind::Point;
	}
}

void logFailure(const char* what, NSError* reason)
{
	logOnce(std::string("The application does not answer about ") + what + ". " + fromNSString(reason.localizedDescription));
}

}  // namespace

bool hasScene(id<FxGripAPIAccessing> apis) noexcept
{
	return apis.spaceAPIv5 != nil && apis.lightingAPIv3 != nil;
}

std::optional<CompositionCamera> readCamera(id<FxGripAPIAccessing> apis, CMTime time)
{
	NSError* reason = nil;
	id<Fx3DAPI_v5> space = apis.spaceAPIv5;
	FxMatrix44* view = [space viewMatrixAtTime:time error:&reason];
	double left = 0;
	double right = 0;
	double bottom = 0;
	double top = 0;
	double near = 0;
	double far = 0;
	if (view == nil || ![space frustumLeft:&left right:&right bottom:&bottom top:&top near:&near far:&far atTime:time error:&reason]) {
		logFailure("its camera", reason);
		return std::nullopt;
	}
	// The matrix has its translation in the last column.
	FxMatrix44* toWorld = [[FxMatrix44 alloc] initWithInverseOfFxMatrix:view];
	const Matrix44Data& m = *[toWorld matrix];
	const auto axis = [&m](int column, double sign) { return Point3D{sign * m[0][column], -sign * m[1][column], -sign * m[2][column]}; };
	CompositionCamera camera;
	camera.toWorld = matrixOf(axis(0, 1), axis(1, -1), axis(2, -1), toPlace({m[0][3], m[1][3], m[2][3]}));
	camera.distanceToImagePlane = top > bottom ? near / (top - bottom) : 0;
	return camera;
}

std::vector<CompositionLight> readLights(id<FxGripAPIAccessing> apis, CMTime time)
{
	id<FxLightingAPI_v3> api = apis.lightingAPIv3;
	std::vector<CompositionLight> out;
	const NSUInteger count = [api numberOfLightsAtTime:time];
	for (NSUInteger i = 0; i < count; ++i) {
		FxLight light;
		FxInitLight(light);
		light.version = FxLight_CurrentVersion;
		NSError* reason = nil;
		if (![api lightInfo:&light forLight:i atTime:time error:&reason]) {
			logFailure("a light", reason);
			continue;
		}
		CompositionLight made;
		made.kind = kindOf(light.lightType);
		made.intensity = static_cast<double>(light.intensity);
		if (NSColor* color = [light.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; color != nil) {
			made.color = {color.redComponent, color.greenComponent, color.blueComponent};
		}
		made.toWorld = lookingAlong({light.direction.x, -light.direction.y, -light.direction.z}, toPlace(light.position));
		if (made.kind == CompositionLightKind::Spot) {
			// FxPlug's angles go from the axis to the edge, and the penumbra lies outside the cone.
			const double inner = static_cast<double>(light.spotCutoff);
			const double outer = inner + static_cast<double>(light.spotPenumbraCutoff);
			made.coneAngle = std::min(2 * outer * 180 / std::numbers::pi, 180.0);
			made.coneFeather = outer > 0 ? std::clamp(1 - inner / outer, 0.0, 1.0) : 0;
		}
		out.push_back(made);
	}
	return out;
}

CompositionCamera inImage(CompositionCamera camera, Point2D fullSize) noexcept
{
	moveTo(camera.toWorld, fullSize);
	camera.imageWidth = fullSize.x;
	camera.imageHeight = fullSize.y;
	camera.distanceToImagePlane *= fullSize.y;
	return camera;
}

std::vector<CompositionLight> inImage(std::vector<CompositionLight> lights, Point2D fullSize) noexcept
{
	for (CompositionLight& light : lights) {
		moveTo(light.toWorld, fullSize);
	}
	return lights;
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
