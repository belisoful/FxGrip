// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include <aegrip/core/StoreProviders.hpp>

#include <aegrip/core/FxFactoryLicensing.hpp>
#include <aegrip/core/StoreKitLicensing.hpp>

#include <memory>

AEGRIP_NAMESPACE_BEGIN

namespace {

void registerAll()
{
	LicensingProviders::registerProvider(kFxFactoryProviderName, [](const LicensingSettings&) { return std::make_shared<FxFactoryLicensingProvider>(); });
	LicensingProviders::registerProvider(kStoreKitProviderName, [](const LicensingSettings& settings) { return std::make_shared<StoreKitLicensingProvider>(settings); });
}

}  // namespace

bool registerStoreLicensingProviders()
{
	static const bool added = []() {
		LicensingProviders::addBuiltIns(&registerAll);
		return true;
	}();
	return added;
}

AEGRIP_NAMESPACE_END
