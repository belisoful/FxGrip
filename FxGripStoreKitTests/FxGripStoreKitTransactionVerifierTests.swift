/*!
	@file       FxGripStoreKitTransactionVerifierTests.swift
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-23
	@header     FxGripStoreKitTransactionVerifierTests
	@abstract   Unit tests for the App Store signature check and the provider's use of it.
	@discussion Introduced in FxGrip 0.1.0. A test root, intermediate, and leaf with Apple's marker
	            extensions sign the fixtures in FxGripStoreKitFixtures.swift, which OfxGrip's
	            scripts/make-storekit-fixtures.py generates. The tests pass the test root as the anchor.
*/

import CryptoKit
import Foundation
import FxGrip
import XCTest

@testable import FxGripStoreKit

final class FxGripStoreKitTransactionVerifierTests: XCTestCase {

	let testRoot = Data(base64Encoded: StoreKitFixtures.testRoot)!
	let otherRoot = Data(base64Encoded: StoreKitFixtures.otherRoot)!

	func date(_ text: String) -> Date {
		ISO8601DateFormatter().date(from: text)!
	}

	func part(_ jws: String, _ index: Int) -> String {
		String(jws.split(separator: ".", omittingEmptySubsequences: false)[index])
	}

	func refusal(_ jws: String, anchors: [Data]? = nil) -> FxGripStoreKitVerificationError? {
		do {
			_ = try FxGripStoreKitTransactionVerifier.verify(jws, anchors: anchors ?? [testRoot])
			return nil
		} catch {
			return error as? FxGripStoreKitVerificationError
		}
	}

	// MARK: Parsing

	/// The payload's fields, the chain, and the signature come out of the JWS.
	func testTheSignedFieldsAreRead() throws {
		let parsed = try FxGripStoreKitTransactionVerifier.parse(StoreKitFixtures.perpetual)
		XCTAssertEqual(parsed.transaction.productID, "com.example.forge.pro")
		XCTAssertEqual(parsed.transaction.bundleID, StoreKitFixtures.bundleID)
		XCTAssertEqual(parsed.transaction.originalTransactionID, "2000000123456789")
		XCTAssertFalse(parsed.transaction.isSubscription)
		XCTAssertEqual(parsed.transaction.environment, "Production")
		XCTAssertEqual(parsed.transaction.purchaseDate, date("2026-11-01T09:30:00Z"))
		XCTAssertEqual(parsed.transaction.signedDate, date("2026-12-20T08:00:00Z"))
		XCTAssertNil(parsed.transaction.expiresAt)
		XCTAssertEqual(parsed.chain.count, 3)
		XCTAssertEqual(parsed.signature.count, 64)

		let monthly = try FxGripStoreKitTransactionVerifier.parse(StoreKitFixtures.monthly).transaction
		XCTAssertTrue(monthly.isSubscription)
		XCTAssertTrue(monthly.isIntroductoryOffer)
		XCTAssertEqual(monthly.environment, "Sandbox")
		XCTAssertEqual(monthly.expiresAt, date("2026-12-31T00:00:00Z"))
		XCTAssertEqual(try FxGripStoreKitTransactionVerifier.parse(StoreKitFixtures.revoked).transaction.revokedAt, date("2026-12-02T00:00:00Z"))
	}

	/// Text that is not an ES256 JWS with a chain is a format error.
	func testTextThatIsNotAnES256JWSIsRefused() {
		let header = part(StoreKitFixtures.perpetual, 0)
		let payload = part(StoreKitFixtures.perpetual, 1)
		let tail = part(StoreKitFixtures.perpetual, 2)
		// {"alg":"none"}
		let unsignedHeader = "eyJhbGciOiJub25lIn0"
		for text in ["", "a.b", "\(header).\(payload).\(tail).d", "\(header).!!.\(tail)", "\(unsignedHeader).\(payload).\(tail)", "\(header).\(payload).c2hvcnQ"] {
			XCTAssertThrowsError(try FxGripStoreKitTransactionVerifier.parse(text), text) { error in
				guard case .format = error as? FxGripStoreKitVerificationError else {
					return XCTFail("\(error)")
				}
			}
		}
	}

	/// The pinned anchor is Apple Root CA - G3.
	func testTheAnchorIsAppleRootCAG3() {
		let digest = SHA256.hash(data: FxGripStoreKitTransactionVerifier.appleRootCAG3).map { String(format: "%02x", $0) }.joined()
		XCTAssertEqual(digest, "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179")
	}

	// MARK: The check

	/// Transactions signed through the anchor check out.
	func testTransactionsSignedThroughTheAnchorAreAccepted() throws {
		XCTAssertEqual(try FxGripStoreKitTransactionVerifier.verify(StoreKitFixtures.perpetual, anchors: [testRoot]).productID, "com.example.forge.pro")
		XCTAssertNil(refusal(StoreKitFixtures.monthly))
		XCTAssertNil(refusal(StoreKitFixtures.revoked))
	}

	/// A chain to another root, or to Apple's root, is refused.
	func testAChainToAnotherRootIsRefused() {
		guard case .untrustedChain = refusal(StoreKitFixtures.perpetual, anchors: [otherRoot]) else {
			return XCTFail("another root")
		}
		guard case .untrustedChain = refusal(StoreKitFixtures.perpetual, anchors: []) else {
			return XCTFail("Apple Root CA - G3 is the default anchor")
		}
	}

	/// A leaf without the App Store marker is refused.
	func testALeafWithoutTheMarkerIsRefused() {
		guard case .missingMarker = refusal(StoreKitFixtures.withoutMarker) else {
			return XCTFail("no marker")
		}
	}

	/// A signing date outside the chain's validity is refused.
	func testASigningDateOutsideTheChainIsRefused() {
		guard case .untrustedChain = refusal(StoreKitFixtures.signedAfterTheChain) else {
			return XCTFail("late signature")
		}
	}

	/// Xcode's local store is refused.
	func testXcodesLocalStoreIsRefused() {
		XCTAssertEqual(refusal(StoreKitFixtures.xcodeEnvironment), .xcodeEnvironment)
	}

	/// A changed payload or signature is refused.
	func testAChangedPayloadOrSignatureIsRefused() {
		let header = part(StoreKitFixtures.perpetual, 0)
		let signature = part(StoreKitFixtures.perpetual, 2)
		XCTAssertEqual(refusal("\(header).\(part(StoreKitFixtures.monthly, 1)).\(signature)"), .badSignature)
		var flipped = Array(signature)
		flipped[10] = flipped[10] == "A" ? "B" : "A"
		XCTAssertEqual(refusal("\(header).\(part(StoreKitFixtures.perpetual, 1)).\(String(flipped))"), .badSignature)
	}

	// MARK: The provider

	func provider(records: [String: FxGripStoreKitEntitlementRecord], now: String, bundleID: String? = StoreKitFixtures.bundleID, anchors: [Data]? = nil) throws -> FxGripStoreKitProvider {
		let directory = FileManager.default.temporaryDirectory
			.appendingPathComponent("FxGripStoreKitTransactionVerifierTests-\(UUID().uuidString)", isDirectory: true)
		addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
		let store = FxGripStoreKitEntitlementStore(fileURL: directory.appendingPathComponent("entitlements.plist"))
		try store.save(records)
		let provider = FxGripStoreKitProvider(store: store, launcher: FxGripStoreKitRecordingLauncher(),
											  trust: FxGripStoreKitTrust(bundleID: bundleID, anchors: anchors ?? [testRoot]))
		let fixed = date(now)
		provider.now = { fixed }
		return provider
	}

	/// A record that claims more than its signed transaction says.
	func claiming(_ productID: String, _ jws: String?) -> FxGripStoreKitEntitlementRecord {
		FxGripStoreKitEntitlementRecord(productID: productID, originalTransactionID: "forged", kind: .perpetual,
										verifiedAt: date("2026-12-22T00:00:00Z"), jws: jws)
	}

	/// The signed transaction decides the status: its expiry, revocation, and trial win over the record's.
	func testTheSignedTransactionDecidesTheStatus() throws {
		var monthly = claiming("com.example.forge.monthly", StoreKitFixtures.monthly)
		monthly.expiresAt = date("2030-01-01T00:00:00Z")
		monthly.inGracePeriod = true
		let records = ["com.example.forge.pro": claiming("com.example.forge.pro", StoreKitFixtures.perpetual),
					   "com.example.forge.monthly": monthly]

		let early = try provider(records: records, now: "2026-12-23T00:00:00Z")
		XCTAssertEqual(early.licenseStatus(forProduct: "com.example.forge.pro"), .licensed)
		XCTAssertEqual(early.entitlement(forProduct: "com.example.forge.pro")?.activationID, "2000000123456789")
		XCTAssertEqual(early.licenseStatus(forProduct: "com.example.forge.monthly"), .trial)
		XCTAssertEqual(try early.trustedRecord(for: "com.example.forge.monthly").kind, .subscription)
		XCTAssertEqual(try early.trustedRecord(for: "com.example.forge.monthly").expiresAt, date("2026-12-31T00:00:00Z"))

		// The grace period ends 28 days after the signed expiry.
		XCTAssertEqual(try provider(records: records, now: "2027-01-20T00:00:00Z").licenseStatus(forProduct: "com.example.forge.monthly"), .offlineGrace)
		XCTAssertEqual(try provider(records: records, now: "2027-02-01T00:00:00Z").licenseStatus(forProduct: "com.example.forge.monthly"), .expired)

		let revoked = try provider(records: ["com.example.forge.pro": claiming("com.example.forge.pro", StoreKitFixtures.revoked)], now: "2026-12-23T00:00:00Z")
		XCTAssertEqual(revoked.licenseStatus(forProduct: "com.example.forge.pro"), .revoked)
	}

	/// A record that fails the check reads as no record.
	func testARecordThatFailsTheCheckDoesNotCount() throws {
		let records = ["com.example.forge.pro": claiming("com.example.forge.pro", nil),
					   "com.example.forge.monthly": claiming("com.example.forge.monthly", StoreKitFixtures.perpetual)]
		let checked = try provider(records: records, now: "2026-12-23T00:00:00Z")
		XCTAssertThrowsError(try checked.trustedRecord(for: "com.example.forge.pro")) { error in
			XCTAssertEqual(error as? FxGripStoreKitVerificationError, .unsigned)
		}
		XCTAssertEqual(checked.licenseStatus(forProduct: "com.example.forge.pro"), .unlicensed)
		XCTAssertNil(checked.entitlement(forProduct: "com.example.forge.pro"))
		// A real transaction copied under another product.
		XCTAssertThrowsError(try checked.trustedRecord(for: "com.example.forge.monthly")) { error in
			XCTAssertEqual(error as? FxGripStoreKitVerificationError, .otherProduct("com.example.forge.pro"))
		}

		let signed = ["com.example.forge.pro": claiming("com.example.forge.pro", StoreKitFixtures.perpetual)]
		XCTAssertEqual(try provider(records: signed, now: "2026-12-23T00:00:00Z", bundleID: "com.example.other").licenseStatus(forProduct: "com.example.forge.pro"), .unlicensed)
		XCTAssertEqual(try provider(records: signed, now: "2026-12-23T00:00:00Z", bundleID: nil).licenseStatus(forProduct: "com.example.forge.pro"), .unlicensed)
		XCTAssertEqual(try provider(records: signed, now: "2026-12-23T00:00:00Z", anchors: [otherRoot]).licenseStatus(forProduct: "com.example.forge.pro"), .unlicensed)
		XCTAssertEqual(try provider(records: signed, now: "2026-12-23T00:00:00Z", anchors: []).licenseStatus(forProduct: "com.example.forge.pro"), .unlicensed)
	}
}
