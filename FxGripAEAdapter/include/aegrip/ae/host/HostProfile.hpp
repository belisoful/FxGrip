// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  HostProfile.hpp
	@brief What the running Adobe host is, what it offers, and which quirks apply.

	Introduced in AEGrip 0.1.0. The profile implements D-005: code asks `has` or `supports` and never
	compares the application. The bridge makes one profile at global setup, before any other thread
	runs, and every later reader shares it as a constant.
*/
#pragma once

#include <aegrip/ae/host/Quirks.hpp>
#include <aegrip/core/Error.hpp>
#include <aegrip/core/Types.hpp>

#include <bitset>
#include <compare>
#include <cstdint>
#include <map>
#include <set>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The effect API's version, as the host states it. It differs from the application's version:
    After Effects 22.0 states 13.27. */
struct ApiVersion {
	int major{0};
	int minor{0};
	constexpr auto operator<=>(const ApiVersion&) const noexcept = default;
};

/*! The effect API of After Effects 22.0, the oldest one AEGrip runs in. It is the first public
    release with multi-frame rendering. */
inline constexpr ApiVersion kOldestAfterEffectsApi{13, 27};

/*! What a host offers. */
enum class Capability : std::uint8_t {
	SmartRender = 0,           /*!< The pre-render and Smart render selectors. */
	MultiFrameRendering,       /*!< Frames render on several threads with copies of the sequence data. */
	Aegp,                      /*!< The AEGP suites, on the main thread. */
	SixteenBitWorlds,          /*!< 16-bit worlds with white at 32768. */
	PixelFormatSuite,          /*!< Pixel formats are registered at global setup. */
	GpuFilter,                 /*!< The GPU path is a separate filter entry. */
	ParameterWrites,           /*!< The host keeps a value an effect writes. */
	OutputLargerThanLayer,     /*!< An effect can grow its output. */
	Point3DParameter,
	ButtonParameter,
	CustomUI,                  /*!< An effect draws an overlay, and the control of an arbitrary parameter. */
	CustomUIOnStandardParameters,
	ParameterEnabledState,     /*!< The host shows a parameter as disabled. */
	UserInterface,             /*!< False in a render engine. */
	CompositionScene,          /*!< An effect reads the camera and the lights of its composition. */
	SharedEffectData,          /*!< The copies of one effect share memory while the host runs. */
	ClipInfo,                  /*!< An effect reads the clip it is on and the sequence's time. */
	Count,
};

/*! The name of a capability. */
std::string_view toString(Capability capability) noexcept;

/*! How the host orders the rows of a software frame. */
enum class RowOrder : std::uint8_t {
	TopFirst = 0,
	BottomFirst,
};

/*! The running host. */
class HostProfile {
public:
	/*! The profile of a host by the identifier and the API version it states. An unknown identifier
	    gives a profile with no capability. */
	static HostProfile forHost(std::uint32_t applicationId, ApiVersion api);

	/*! The identifier After Effects states: `FXTC`. */
	static constexpr std::uint32_t kAfterEffectsId = 0x46585443;
	/*! The identifier Premiere Pro states: `PrMr`. */
	static constexpr std::uint32_t kPremiereProId = 0x50724D72;

	HostApp app() const noexcept { return app_; }
	std::uint32_t applicationId() const noexcept { return applicationId_; }
	ApiVersion api() const noexcept { return api_; }

	/*! Whether the host offers something. */
	bool supports(Capability capability) const noexcept { return capabilities_.test(static_cast<std::size_t>(capability)); }
	/*! Whether a quirk applies. */
	bool has(Quirk quirk) const noexcept;
	/*! The row order of software frames. For Premiere Pro it is an assumption that a live probe has to
	    confirm. */
	RowOrder softwareRows() const noexcept { return softwareRows_; }

	/*! Whether AEGrip runs in this host. Global setup returns the error to the host, because After
	    Effects ignores a refusal at registration (Q-AE-005). */
	Error checkSupported() const;

	/*! Records a suite the bridge acquired. */
	void addSuite(std::string name, int version) { suites_.emplace(std::move(name), version); }
	/*! Whether the bridge acquired a suite. */
	bool hasSuite(std::string_view name, int version) const { return suites_.count({std::string(name), version}) != 0; }

	/*! Sets a capability the bridge probed, or one a test imitates. */
	void setCapability(Capability capability, bool on) { capabilities_.set(static_cast<std::size_t>(capability), on); }
	void setSoftwareRows(RowOrder order) noexcept { softwareRows_ = order; }
	/*! Forces a quirk on or off, for the mini host's profiles and for tests. */
	void overrideQuirk(Quirk quirk, bool on) { overrides_[quirk] = on; }

	/*! Every quirk that applies, in registry order. */
	std::vector<Quirk> activeQuirks() const;
	/*! The host, its capabilities, and the active quirks, for the load log. */
	std::string describe() const;

private:
	HostApp app_{HostApp::Unknown};
	std::uint32_t applicationId_{0};
	ApiVersion api_;
	std::bitset<static_cast<std::size_t>(Capability::Count)> capabilities_;
	RowOrder softwareRows_{RowOrder::TopFirst};
	std::set<std::pair<std::string, int>> suites_;
	std::map<Quirk, bool> overrides_;
};

AEGRIP_NAMESPACE_END
