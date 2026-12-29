// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FixtureEffects.hpp
	@brief Effects for what the examples do not use. A test sets what they do and reads what they saw.
*/
#pragma once

#include <aegrip/ae/effect/Effect.hpp>
#include <aegrip/core/LicensingSeam.hpp>
#include <aegrip/core/Path.hpp>

#include <atomic>
#include <functional>
#include <string>

namespace fixtures {

struct Seen {
	double number{0};
	int whole{0};
	bool checked{false};
	double angle{0};
	std::string entry;
	aegrip::RGB color;
	aegrip::Point2D point;
	aegrip::Point3D point3D;
	double inTopic{0};
	double pair{0};
	double percent{0};
	aegrip::PathData path;
	std::uint32_t count{0};
	aegrip::RenderInfo info;
};

/*! The identifiers of the effect "Every Kind". */
enum Kind : aegrip::ParameterId { Number = 1, Whole, Checked, Angle, Menu, Color, Point, Point3D, Layer, Path, Pair, Button, Topic, InTopic, TopicEnd, Percent };

/*! What the last render of "Every Kind" read. */
Seen seen();
/*! Runs at a click on the button of "Every Kind", and then the box is empty again. */
extern std::function<aegrip::Error(aegrip::ParamChange&)> onClick;
/*! Runs when "Every Kind" may update the panel. */
extern std::function<aegrip::Error(aegrip::ParamAppearance&)> onUpdate;

/*! The license "Every Feature" gets from its store. */
extern std::atomic<aegrip::LicenseStatus> license;
/*! Asks the store again, which AEGrip does once for a license without an end. */
void refreshLicense();
extern std::string openedUrl;

/*! The value of `Pair` as "Every Kind" keeps it. */
aegrip::Error setPair(aegrip::ParamWriter& params, double a, double b);
/*! The data each applied "Every Kind" keeps. */
struct Counter {
	static constexpr std::uint16_t kVersion = 1;
	std::uint32_t count{0};
	bool operator==(const Counter&) const = default;
	void encode(aegrip::ByteWriter& writer) const { writer.u32(count); }
	static bool decode(aegrip::ByteReader& reader, std::uint16_t, Counter& out) { return reader.u32(out.count); }
};

}  // namespace fixtures
