/*!
	@file       FxGripStoreKitProvider.swift
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-03
	@header     FxGripStoreKitProvider
	@abstract   The licensing provider for a plugin sold through the Mac App Store.
	@discussion Introduced in FxGrip 0.1.0. The provider runs in the plugin's extension process, where
	            StoreKit is unsupported, so it never calls StoreKit. It reads the entitlement records the
	            wrapper app writes into the App Group container, watches them for changes, and opens the
	            wrapper app for a purchase, the product page, or a refresh. It registers under `storekit`
	            when the framework loads.
*/

import Foundation
import FxGrip

/// The Mac App Store licensing provider for `FxGripLicensing`.
///
/// Introduced in FxGrip 0.1.0. A plugin selects it with the `licensing` plugin property set to
/// `storekit`, and its `productID` setting names the App Store product identifier. The provider's
/// status comes from the ``FxGripStoreKitEntitlementStore`` in the first App Group the extension is
/// entitled to; the wrapper app keeps that store current through `FxGripStoreKitStore`.
///
/// A record counts only when its signed transaction checks out (``FxGripStoreKitTransactionVerifier``)
/// and names the wrapper app's bundle identifier and the record's product. The purchase, expiry,
/// revocation, and trial come from the signed transaction. The renewal state comes from the record,
/// and a billing grace period lasts at most ``graceLimit`` past the signed expiry.
///
/// The provider implements no update checking, because the App Store updates the app, and no
/// license entry, because App Store builds sell through in-app purchase only.
@objc(FxGripStoreKitProvider)
public final class FxGripStoreKitProvider: NSObject, FxGripLicensingProvider {

	/// The registry name.
	public static let providerName = "storekit"

	/// A record older than this starts a background refresh of the wrapper app when observation begins.
	public static let refreshInterval: TimeInterval = 24 * 60 * 60

	/// The App Store's longest billing grace period. A lapsed subscription reads OfflineGrace for at
	/// most this long past its signed expiry.
	public static let graceLimit: TimeInterval = 28 * 24 * 60 * 60

	/// The records the wrapper app writes, or nil when the extension has no App Group.
	public let store: FxGripStoreKitEntitlementStore?
	/// Opens the wrapper app for an action.
	public let launcher: FxGripStoreKitLaunching
	/// The clock the status reads; a test substitutes a fixed date.
	public var now: @Sendable () -> Date = { Date() }
	/// How the records are trusted: the wrapper app's bundle identifier and the anchors.
	public var trust: FxGripStoreKitTrust

	private let lock = NSLock()
	private var observations: [String: FxGripStoreKitObservation] = [:]
	private var refreshedProducts: Set<String> = []
	private var checked: [String: Result<FxGripStoreKitSignedTransaction, FxGripStoreKitVerificationError>] = [:]

	/// The plugin Info.plist key that, set to NO, accepts records without checking them. Xcode's
	/// local StoreKit testing signs transactions with a local certificate, so a build tested that way
	/// sets it; a shipping build leaves it out.
	public static let verifySignatureInfoKey = "FxGripStoreKitVerifySignature"

	/// A provider over the shared App Group store and the containing application, trusting
	/// transactions that name the containing application's bundle identifier.
	@objc public override convenience init() {
		let application = FxGripStoreKitLauncher.containingApplicationURL()
		let requireSignature = (Bundle.main.object(forInfoDictionaryKey: Self.verifySignatureInfoKey) as? Bool) ?? true
		self.init(store: FxGripStoreKitEntitlementStore.sharedStore(),
				  launcher: FxGripStoreKitLauncher(applicationURL: application),
				  trust: FxGripStoreKitTrust(bundleID: application.flatMap { Bundle(url: $0)?.bundleIdentifier }, requireSignature: requireSignature))
	}

	/// A provider over an explicit store, launcher, and trust.
	public init(store: FxGripStoreKitEntitlementStore?, launcher: FxGripStoreKitLaunching, trust: FxGripStoreKitTrust = FxGripStoreKitTrust(bundleID: nil)) {
		self.store = store
		self.launcher = launcher
		self.trust = trust
		super.init()
	}

	deinit {
		for observation in observations.values {
			observation.cancel()
		}
	}

	/// Registers the provider with `FxGripLicensing` under `storekit`. The framework calls this when it loads.
	@objc public static func register() {
		FxGripLicensing.registerProviderClass(self, forName: providerName)
	}

	// MARK: FxGripLicensingProvider

	public var providerName: String { Self.providerName }

	public var isAvailable: Bool { store != nil }

	public func licenseStatus(forProduct productID: String) -> FxGripLicenseStatus {
		guard store != nil else {
			return .unknown
		}
		guard let record = try? trustedRecord(for: productID) else {
			return .unlicensed
		}
		return record.status(at: now())
	}

	/// The record that counts for a product: checked, with the signed fields in place.
	///
	/// Throws ``FxGripStoreKitVerificationError`` when the record fails the check, and
	/// `CocoaError(.fileNoSuchFile)` when the product has no record.
	public func trustedRecord(for productID: String) throws -> FxGripStoreKitEntitlementRecord {
		guard var record = store?.record(for: productID) else {
			throw CocoaError(.fileNoSuchFile)
		}
		if !trust.requireSignature {
			return record
		}
		guard let jws = record.jws, !jws.isEmpty else {
			throw FxGripStoreKitVerificationError.unsigned
		}
		lock.lock()
		var result = checked[jws]
		lock.unlock()
		if result == nil {
			let anchors = trust.anchors
			let outcome: Result<FxGripStoreKitSignedTransaction, FxGripStoreKitVerificationError>
			do {
				outcome = .success(try FxGripStoreKitTransactionVerifier.verify(jws, anchors: anchors))
			} catch let error as FxGripStoreKitVerificationError {
				outcome = .failure(error)
			} catch {
				outcome = .failure(.format(error.localizedDescription))
			}
			lock.lock()
			// The wrapper app writes one transaction per product, so a few entries cover every product.
			if checked.count >= 64 {
				checked.removeAll()
			}
			checked[jws] = outcome
			lock.unlock()
			result = outcome
		}
		let transaction = try result!.get()
		guard let bundleID = trust.bundleID, transaction.bundleID == bundleID else {
			throw FxGripStoreKitVerificationError.otherApp(transaction.bundleID)
		}
		guard transaction.productID == productID, record.productID == productID else {
			throw FxGripStoreKitVerificationError.otherProduct(transaction.productID)
		}
		record.originalTransactionID = transaction.originalTransactionID
		record.kind = transaction.isSubscription ? .subscription : .perpetual
		record.isTrial = transaction.isIntroductoryOffer
		record.purchaseDate = transaction.purchaseDate
		record.expiresAt = transaction.expiresAt
		record.revokedAt = transaction.revokedAt
		if record.inGracePeriod, now() >= (record.expiresAt ?? .distantPast).addingTimeInterval(Self.graceLimit) {
			record.inGracePeriod = false
		}
		return record
	}

	public func startObservingProduct(_ productID: String, handler: @escaping FxGripLicenseStatusHandler) {
		stopObservingProduct(productID)
		guard let store else {
			return
		}
		let observation = store.observe { [weak self] in
			guard let self else {
				return
			}
			handler(self.licenseStatus(forProduct: productID))
		}
		lock.lock()
		observations[productID] = observation
		lock.unlock()
		refreshIfStale(productID)
	}

	public func stopObservingProduct(_ productID: String) {
		lock.lock()
		let observation = observations.removeValue(forKey: productID)
		lock.unlock()
		observation?.cancel()
	}

	public func entitlement(forProduct productID: String) -> FxGripLicenseEntitlement? {
		guard let record = try? trustedRecord(for: productID) else {
			return nil
		}
		let entitlement = record.entitlement(at: now())
		return entitlement.isLicensed ? entitlement : nil
	}

	public func buyProduct(_ productID: String) -> Bool {
		launcher.open(.buy, productID: productID)
	}

	public func showProduct(_ productID: String) -> Bool {
		launcher.open(.show, productID: productID)
	}

	/// The entitlement problems that keep an App Store plugin from reading its license records.
	///
	/// The check reads the bundle's code signature. The sandbox must be on, the plugin must belong
	/// to an App Group, and library validation must stay enabled.
	public func hostConfigurationProblems(for bundle: Bundle) -> [String] {
		guard let entitlements = FxGripCodeSignature.entitlements(of: bundle) else {
			return [Self.unsignedBundleProblem]
		}
		return Self.hostConfigurationProblems(entitlements: entitlements)
	}

	/// The problem reported for a bundle with no code signature.
	static let unsignedBundleProblem = "The bundle has no code signature, so its entitlements cannot be read"

	/// The problems in a set of entitlements; see ``hostConfigurationProblems(for:)``.
	public static func hostConfigurationProblems(entitlements: [String: Any]) -> [String] {
		var problems: [String] = []

		let sandbox = entitlements[FxGripEntitlementAppSandbox]
		if let flag = sandbox as? NSNumber {
			if !flag.boolValue {
				problems.append("Entitlement '\(FxGripEntitlementAppSandbox)' must be true for the App Store")
			}
		} else if sandbox == nil {
			problems.append("Entitlement '\(FxGripEntitlementAppSandbox)' must be present and true for the App Store")
		} else {
			problems.append("Entitlement '\(FxGripEntitlementAppSandbox)' must be a Boolean")
		}

		let groupsName = FxGripStoreKitEntitlementStore.applicationGroupsEntitlement
		let groups = entitlements[groupsName]
		if groups == nil {
			problems.append("Entitlement '\(groupsName)' must name the App Group the wrapper app shares")
		} else if let list = groups as? [Any], list.isEmpty || !list.allSatisfy({ $0 is String }) {
			problems.append("Entitlement '\(groupsName)' must be a non-empty array of strings")
		} else if !(groups is [Any]) {
			problems.append("Entitlement '\(groupsName)' must be an array")
		}

		if let validation = entitlements[FxGripEntitlementDisableLibraryValidation] as? NSNumber, validation.boolValue {
			problems.append("Entitlement '\(FxGripEntitlementDisableLibraryValidation)' must not be true for the App Store")
		}
		return problems
	}

	// MARK: Refresh

	/// Opens the wrapper app in the background once per product when its record is stale or absent.
	private func refreshIfStale(_ productID: String) {
		lock.lock()
		let alreadyRefreshed = refreshedProducts.contains(productID)
		if !alreadyRefreshed {
			refreshedProducts.insert(productID)
		}
		lock.unlock()
		if alreadyRefreshed {
			return
		}
		let verifiedAt = store?.record(for: productID)?.verifiedAt ?? .distantPast
		if now().timeIntervalSince(verifiedAt) > Self.refreshInterval {
			_ = launcher.open(.refresh, productID: productID)
		}
	}
}
