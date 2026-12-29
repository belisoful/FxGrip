// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/ae/features/Licensing.hpp>

#include <aegrip/ae/host/SystemServices.hpp>
#include <aegrip/core/LicensingProviders.hpp>
#include <aegrip/core/StoreProviders.hpp>

#include <utility>

AEGRIP_NAMESPACE_BEGIN

namespace {

// Links the store providers into every program that has the feature. A static library's object is
// linked only when something names it.
[[maybe_unused]] const bool kStoresRegistered = registerStoreLicensingProviders();

/*! What a render keeps. */
struct RenderLicense {
	LicenseStatus status{LicenseStatus::Unknown};
};

/*! Gives a provider that keeps files a folder, where its settings name none. */
void supplyFolder(LicensingProvider* provider, PathService& paths)
{
	if (auto* trial = dynamic_cast<TrialLicensingProvider*>(provider); trial != nullptr && trial->directory().empty()) {
		trial->setDirectory(paths.userSupportDirectory());
	}
	if (auto* file = dynamic_cast<FileLicensingProvider*>(provider); file != nullptr && file->directory().empty()) {
		file->setDirectory(paths.userSupportDirectory());
	}
}

}  // namespace

LicenseStatus Licensing::Shared::current() const
{
	if (forced) {
		return *forced;
	}
	// A perpetual license covers the releases inside its update window. A build released after it reads
	// Expired.
	const bool closed = releaseDate != 0 && entitlement && entitlement->kind == LicenseKind::Perpetual && entitlement->updatesUntil != 0 && releaseDate > entitlement->updatesUntil;
	return closed && licenseStatusUnlocks(raw) ? LicenseStatus::Expired : raw;
}

bool Licensing::Shared::lapses() const
{
	return raw == LicenseStatus::Trial || raw == LicenseStatus::OfflineGrace || (licenseStatusUnlocks(raw) && entitlement && entitlement->expiresAt != 0);
}

Licensing::Licensing(LicensingSpec spec, LicensedProduct product, std::shared_ptr<PathService> paths, std::shared_ptr<LicensingProvider> provider, std::filesystem::path plugin)
: MenuFeature(kParameterIdLicensingMenu, "Licensing"), spec_(std::move(spec)), product_(std::move(product)), paths_(std::move(paths)), provider_(std::move(provider)), plugin_(std::move(plugin)), shared_(std::make_shared<Shared>())
{
	if (provider_ == nullptr) {
		provider_ = LicensingProviders::create(spec_.provider, spec_.settings);
	}
	if (auto* file = dynamic_cast<FileLicensingProvider*>(provider_.get()); file != nullptr && paths_ != nullptr) {
		file->setReveal([paths = paths_](const std::filesystem::path& folder) { return paths->reveal(folder); });
	}
	if (provider_ == nullptr) {
		systemLog().warning("No licensing provider is registered under " + spec_.provider);
	}
	if (!spec_.productId.empty()) {
		product_.id = spec_.productId;
	}
	if (Version covered; spec_.licensedVersion == "*") {
		shared_->licensedMajor = product_.version.major;
	} else if (Version::parse(spec_.licensedVersion, covered)) {
		shared_->licensedMajor = covered.major;
	}
	if (Version stated; Version::parse(spec_.productVersion, stated)) {
		product_.version = stated;
	}
	if (!spec_.releaseDate.empty() && !parseIso8601(spec_.releaseDate, shared_->releaseDate)) {
		systemLog().warning("The licensing release date does not parse: " + spec_.releaseDate);
	}
}

Licensing::~Licensing()
{
	stop();
}

void Licensing::start() const
{
	if (provider_ == nullptr) {
		return;
	}
	bool first = false;
	{
		const std::lock_guard lock(starting_);
		first = !std::exchange(started_, true);
		if (first && paths_ != nullptr) {
			supplyFolder(provider_.get(), *paths_);
		}
	}
	// Each thread asks for itself until there is an answer. To wait for another thread's question could wait
	// for the main thread, which the provider may need.
	if (needsAnswer()) {
		refresh();
	}
	if (!first) {
		return;
	}
	// The provider can report at once and on any thread, so the handler holds what it needs.
	provider_->startObserving(product_.id, [shared = shared_, provider = std::weak_ptr<LicensingProvider>(provider_), id = product_.id](LicenseStatus status) {
		if (const std::shared_ptr<LicensingProvider> live = provider.lock()) {
			apply(*shared, *live, id, status);
		}
	});
}

bool Licensing::needsAnswer() const
{
	const std::lock_guard lock(shared_->mutex);
	return !shared_->asked || (shared_->lapses() && std::chrono::steady_clock::now() - *shared_->asked >= recheck);
}

void Licensing::stop() const
{
	{
		const std::lock_guard lock(starting_);
		if (!started_) {
			return;
		}
		started_ = false;
	}
	provider_->stopObserving(product_.id);
}

void Licensing::apply(Shared& shared, LicensingProvider& provider, const std::string& productId, LicenseStatus raw, std::optional<unsigned> reportsBefore)
{
	// A license for an earlier version does not unlock this one, whoever reports it.
	if (shared.licensedMajor != 0 && licenseStatusUnlocks(raw) && provider.has(LicensingCapability::VersionGating)) {
		raw = provider.statusForVersion(productId, shared.licensedMajor);
	}
	const std::optional<LicenseEntitlement> entitlement = provider.has(LicensingCapability::Entitlement) ? provider.entitlement(productId) : std::nullopt;
	const bool upgrade = provider.has(LicensingCapability::VersionGating) && provider.upgradeAvailable(productId);
	LicenseStatus before = LicenseStatus::Unknown;
	LicenseStatus after = LicenseStatus::Unknown;
	{
		const std::lock_guard lock(shared.mutex);
		// A report that came while the question ran is newer than its answer.
		if (reportsBefore && *reportsBefore != shared.reports) {
			return;
		}
		shared.reports += reportsBefore ? 0 : 1;
		before = shared.current();
		shared.raw = raw;
		shared.entitlement = entitlement;
		shared.upgrade = upgrade;
		shared.asked = std::chrono::steady_clock::now();
		after = shared.current();
	}
	if (before != after) {
		systemLog().info("The license status is " + std::string(toString(after)));
	}
}

void Licensing::refresh() const
{
	if (provider_ != nullptr) {
		unsigned reports = 0;
		{
			const std::lock_guard lock(shared_->mutex);
			reports = shared_->reports;
		}
		apply(*shared_, *provider_, product_.id, provider_->status(product_.id), reports);
	}
}

LicenseStatus Licensing::status() const
{
	const std::lock_guard lock(shared_->mutex);
	return shared_->current();
}

bool Licensing::upgradeAvailable() const
{
	const std::lock_guard lock(shared_->mutex);
	return shared_->upgrade || (shared_->current() == LicenseStatus::Expired && shared_->raw != LicenseStatus::Expired);
}

std::optional<LicenseEntitlement> Licensing::entitlement() const
{
	const std::lock_guard lock(shared_->mutex);
	return shared_->entitlement;
}

void Licensing::force(LicenseStatus status) const
{
	const std::lock_guard lock(shared_->mutex);
	shared_->forced = status == LicenseStatus::Unknown ? std::nullopt : std::optional<LicenseStatus>(status);
}

std::vector<std::string> Licensing::configurationProblems() const
{
	return provider_ == nullptr ? std::vector<std::string>{} : provider_->hostConfigurationProblems(plugin_);
}

Error Licensing::sequenceCreated(Instance&) const
{
	start();
	bool lapses = false;
	{
		const std::lock_guard lock(shared_->mutex);
		lapses = shared_->lapses();
	}
	if (lapses) {
		refresh();
	}
	return Error::none();
}

Error Licensing::sequenceRestored(Instance&) const
{
	start();
	return Error::none();
}

Error Licensing::preRender(PreRender& pre) const
{
	// Premiere's GPU filter can be the first caller.
	start();
	const LicenseStatus now = status();
	pre.keep(RenderLicense{now});
	pre.dependsOn([now](ByteWriter& writer) {
		writer.str("aegrip.license");
		writer.u32(static_cast<std::uint32_t>(now));
	});
	return Error::none();
}

LicenseStatus Licensing::statusOf(const RenderSnapshot& snapshot) noexcept
{
	const RenderLicense* license = snapshot.findKept<RenderLicense>();
	return license == nullptr ? LicenseStatus::Unknown : license->status;
}

std::optional<WatermarkConfiguration> Licensing::watermark(const RenderSnapshot& snapshot) const
{
	return watermarkFor(statusOf(snapshot));
}

std::optional<WatermarkConfiguration> Licensing::watermarkFor(LicenseStatus status) const
{
	const std::string name = product_.name.empty() ? std::string("Unlicensed") : product_.name;
	const auto mark = [](const std::optional<WatermarkConfiguration>& stated, WatermarkConfiguration usual) {
		if (!stated) {
			return usual;
		}
		WatermarkConfiguration mark = *stated;
		if (mark.text.empty()) {
			mark.text = usual.text;
		}
		return mark;
	};
	switch (status) {
	case LicenseStatus::Licensed:
	case LicenseStatus::OfflineGrace:
		return std::nullopt;
	case LicenseStatus::Trial:
		return spec_.watermarkTrial ? std::optional(mark(spec_.trialWatermark, WatermarkConfiguration::trial(name + " Trial"))) : std::nullopt;
	default:
		return spec_.watermarkUnlicensed ? std::optional(mark(spec_.unlicensedWatermark, WatermarkConfiguration::unlicensed(name))) : std::nullopt;
	}
}

std::vector<PopupEntry> Licensing::rows() const
{
	std::vector<PopupEntry> rows{{"status", "Licensing"}};
	const auto offer = [&](LicensingCapability capability, const char* key, const char* label, bool wanted = true) {
		if (wanted && provider_ != nullptr && provider_->has(capability)) {
			rows.push_back({key, label});
		}
	};
	offer(LicensingCapability::Buy, "buy", "Buy...", spec_.showBuyButton);
	offer(LicensingCapability::ShowProduct, "showProduct", "Show Product...", spec_.showProductButton);
	offer(LicensingCapability::LicenseEntry, "enterLicense", "Enter License...");
	offer(LicensingCapability::Deactivation, "deactivate", "Deactivate This Machine");
	offer(LicensingCapability::UpdateChecking, "checkUpdates", "Check for Updates", spec_.autoChecking);
	rows.push_back({"refresh", "Refresh License Status"});
	return rows;
}

Error Licensing::picked(const std::string& key, ParamChange& change) const
{
	start();
	if (key == "refresh") {
		refresh();
		change.showMessage("License status: " + std::string(toString(status())));
		return Error::none();
	}
	if (provider_ == nullptr) {
		return Error::none();
	}
	if (key == "deactivate") {
		provider_->deactivateLicense(product_.id, [shared = shared_, provider = std::weak_ptr<LicensingProvider>(provider_), id = product_.id](LicenseStatus status, const Error& error) {
			if (error) {
				systemLog().warning("The deactivation failed: " + error.describe());
			}
			if (const std::shared_ptr<LicensingProvider> live = provider.lock()) {
				apply(*shared, *live, id, status);
			}
		});
		return Error::none();
	}
	if (key == "checkUpdates") {
		provider_->checkForUpdates(product_.id, product_.version.toString(), true, [](const LicenseUpdateInfo& info) {
			// The answer comes after the command, and Adobe shows no message then.
			if (info.error) {
				systemLog().warning("The update check failed: " + info.error.describe());
			} else if (info.newVersionFound) {
				systemLog().info("A newer version is available" + (info.product ? ": " + info.product->latestVersion : std::string()));
			}
		});
		return Error::none();
	}
	const bool taken = key == "buy" ? provider_->buy(product_.id) : key == "showProduct" ? provider_->showProduct(product_.id) : provider_->showLicenseEntry(product_.id);
	if (!taken) {
		change.showMessage("The store cannot do this from here.");
	}
	return Error::none();
}

AEGRIP_NAMESPACE_END
