// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  Licensing.hpp
	@brief The license of a product: its status, its menu, and the mark on an unlicensed output.

	Introduced in AEGrip 0.1.0. A provider answers for a store (`core/LicensingSeam.hpp`). The feature asks it
	once, before the first use of the effect in a host, and follows its reports.

	The status belongs to the process and not to an applied effect. Each render keeps the status it started
	with, and the status is part of the host's cache key, so a purchase renders the frames again. The license
	is not stored in a project.
*/
#pragma once

#include <aegrip/ae/features/LicensingSpec.hpp>
#include <aegrip/ae/features/MenuFeature.hpp>
#include <aegrip/core/LicensingSeam.hpp>
#include <aegrip/core/Services.hpp>

#include <chrono>
#include <filesystem>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

AEGRIP_NAMESPACE_BEGIN

/*! The disk ID of the licensing menu. */
inline constexpr ParameterId kParameterIdLicensingMenu = 9997;

/*! What the license is for. The spec's own values come first. */
struct LicensedProduct {
	std::string id;
	std::string name;
	Version version;
};

/*! The feature. The functions that are not hooks are safe on any thread. */
class Licensing final : public MenuFeature {
public:
	static constexpr int kPriority = -13;

	/*! Without a provider, the registry creates the one the spec names. `paths` gives a provider that
	    keeps files the support folder. `plugin` is the plug-in's own file, for `configurationProblems`. */
	Licensing(LicensingSpec spec, LicensedProduct product, std::shared_ptr<PathService> paths, std::shared_ptr<LicensingProvider> provider = nullptr, std::filesystem::path plugin = {});
	~Licensing() override;

	/*! How long an answer holds that ends with time alone: a trial, an offline grace period, or a license
	    with an end. A new effect asks for it at once. Set it in `setup`. */
	std::chrono::steady_clock::duration recheck{std::chrono::minutes(1)};

	int priority() const noexcept override { return kPriority; }
	void setup(EffectDescriptor& descriptor) override { descriptor.mixesDependencies = true; }
	void teardown() override { stop(); }
	Error sequenceCreated(Instance& instance) const override;
	Error sequenceRestored(Instance& instance) const override;
	Error preRender(PreRender& pre) const override;
	std::optional<WatermarkConfiguration> watermark(const RenderSnapshot& snapshot) const override;

	const LicensingSpec& spec() const noexcept { return spec_; }
	LicensingProvider* provider() const noexcept { return provider_.get(); }
	/*! The status after the update window and a forced status. */
	LicenseStatus status() const;
	bool isLicensed() const { return licenseStatusUnlocks(status()); }
	/*! Whether the holder has a license for an earlier version only. */
	bool upgradeAvailable() const;
	std::optional<LicenseEntitlement> entitlement() const;
	/*! Asks the provider again. */
	void refresh() const;
	/*! The mark of a frame rendered under a status, or none. */
	std::optional<WatermarkConfiguration> watermarkFor(LicenseStatus status) const;
	/*! Forces a status, for the debug menu. `Unknown` ends it. */
	void force(LicenseStatus status) const;
	/*! The mistakes in the plug-in's bundle that keep the store from working. */
	std::vector<std::string> configurationProblems() const;

	/*! The status a snapshot was made under. `Unknown` for an effect without licensing. */
	static LicenseStatus statusOf(const RenderSnapshot& snapshot) noexcept;

protected:
	std::vector<PopupEntry> rows() const override;
	Error picked(const std::string& key, ParamChange& change) const override;

private:
	/*! What the provider's thread reaches. It outlives the feature while a report runs. */
	struct Shared {
		mutable std::mutex mutex;
		std::int64_t releaseDate{0};
		LicenseStatus raw{LicenseStatus::Unknown};
		std::optional<LicenseStatus> forced;
		std::optional<LicenseEntitlement> entitlement;
		bool upgrade{false};
		unsigned reports{0};
		/*! The major version a license has to cover, or 0 for any. */
		unsigned licensedMajor{0};
		/*! When the provider last answered. */
		std::optional<std::chrono::steady_clock::time_point> asked;
		LicenseStatus current() const;
		/*! Whether the status ends without a report. */
		bool lapses() const;
	};
	void start() const;
	bool needsAnswer() const;
	void stop() const;
	/*! Takes a status. An answer to a question states the number of reports from before it. */
	static void apply(Shared& shared, LicensingProvider& provider, const std::string& productId, LicenseStatus raw, std::optional<unsigned> reportsBefore = std::nullopt);

	LicensingSpec spec_;
	LicensedProduct product_;
	std::shared_ptr<PathService> paths_;
	std::shared_ptr<LicensingProvider> provider_;
	std::filesystem::path plugin_;
	std::shared_ptr<Shared> shared_;
	mutable std::mutex starting_;
	mutable bool started_{false};
};

AEGRIP_NAMESPACE_END
