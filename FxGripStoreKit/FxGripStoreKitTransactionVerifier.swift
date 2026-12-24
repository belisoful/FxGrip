/*!
	@file       FxGripStoreKitTransactionVerifier.swift
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-23
	@header     FxGripStoreKitTransactionVerifier
	@abstract   The check of the App Store's signature on a transaction the wrapper app recorded.
	@discussion Introduced in FxGrip 0.1.0. The App Store signs each transaction as a compact JWS:
	            ES256 over the header and the payload, with the signing chain in the header's x5c.
	            The check follows Apple's server library, offline. The leaf and the intermediate lead
	            to a pinned anchor, Apple Root CA - G3, at the transaction's signing date, so a
	            signature stays valid after its certificates expire. The leaf carries Apple's
	            receipt-signing marker extension and the intermediate Apple's intermediate marker.
	            The leaf's P-256 key signs the header and the payload.
*/

import CryptoKit
import Foundation
import Security

/// The fields of a signed App Store transaction the provider reads.
public struct FxGripStoreKitSignedTransaction: Equatable, Sendable {
	public var productID: String
	public var bundleID: String
	public var originalTransactionID: String?
	public var transactionID: String?
	/// `Auto-Renewable Subscription`, `Non-Consumable`, and so on.
	public var type: String?
	/// `Production`, `Sandbox`, or `Xcode`.
	public var environment: String?
	public var purchaseDate: Date?
	public var expiresAt: Date?
	public var revokedAt: Date?
	public var signedDate: Date
	public var isIntroductoryOffer: Bool

	/// YES for an auto-renewable subscription.
	public var isSubscription: Bool { type == "Auto-Renewable Subscription" }
}

/// Why a recorded transaction does not count.
public enum FxGripStoreKitVerificationError: Error, Equatable {
	/// The record carries no signed transaction.
	case unsigned
	/// The text is not an ES256 JWS with a chain and the payload fields.
	case format(String)
	/// Xcode's local store signed the transaction with a local certificate.
	case xcodeEnvironment
	/// The chain does not lead to the anchor at the signing date.
	case untrustedChain(String)
	/// A certificate lacks Apple's marker extension.
	case missingMarker(String)
	/// The leaf's key did not make the signature.
	case badSignature
	/// The transaction names another app's bundle identifier.
	case otherApp(String)
	/// The transaction is for another product.
	case otherProduct(String)
}

/// How the provider trusts the records.
public struct FxGripStoreKitTrust: Sendable {
	/// The wrapper app's bundle identifier, which each transaction must name.
	public var bundleID: String?
	/// The DER anchors; empty means Apple Root CA - G3.
	public var anchors: [Data]
	/// NO accepts a record without checking it, for Xcode's local StoreKit testing.
	public var requireSignature: Bool

	public init(bundleID: String?, anchors: [Data] = [], requireSignature: Bool = true) {
		self.bundleID = bundleID
		self.anchors = anchors
		self.requireSignature = requireSignature
	}

	/// Accepts records without checking them.
	public static let unsignedRecords = FxGripStoreKitTrust(bundleID: nil, requireSignature: false)
}

/// Parses and checks App Store transaction JWS strings.
public enum FxGripStoreKitTransactionVerifier {

	/// The marker extension of an App Store signing leaf.
	public static let leafMarkerOID = "1.2.840.113635.100.6.11.1"
	/// The marker extension of Apple's Worldwide Developer Relations intermediate.
	public static let intermediateMarkerOID = "1.2.840.113635.100.6.2.1"

	/// Apple Root CA - G3 in DER (SHA-256 fingerprint 63343ABF...653E9179), from
	/// https://www.apple.com/certificateauthority/AppleRootCA-G3.cer.
	public static let appleRootCAG3 = Data(base64Encoded: "MIICQzCCAcmgAwIBAgIILcX8iNLFS5UwCgYIKoZIzj0EAwMwZzEbMBkGA1UEAwwSQXBwbGUgUm9vdCBDQSAtIEczMSYwJAYDVQQLDB1BcHBsZSBDZXJ0aWZpY2F0aW9uIEF1dGhvcml0eTETMBEGA1UECgwKQXBwbGUgSW5jLjELMAkGA1UEBhMCVVMwHhcNMTQwNDMwMTgxOTA2WhcNMzkwNDMwMTgxOTA2WjBnMRswGQYDVQQDDBJBcHBsZSBSb290IENBIC0gRzMxJjAkBgNVBAsMHUFwcGxlIENlcnRpZmljYXRpb24gQXV0aG9yaXR5MRMwEQYDVQQKDApBcHBsZSBJbmMuMQswCQYDVQQGEwJVUzB2MBAGByqGSM49AgEGBSuBBAAiA2IABJjpLz1AcqTtkyJygRMc3RCV8cWjTnHcFBbZDuWmBSp3ZHtfTjjTuxxEtX/1H7YyYl3J6YRbTzBPEVoA/VhYDKX1DyxNB0cTddqXl5dvMVztK517IDvYuVTZXpmkOlEKMaNCMEAwHQYDVR0OBBYEFLuw3qFYM4iapIqZ3r6966/ayySrMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAoGCCqGSM49BAMDA2gAMGUCMQCD6cHEFl4aXTQY2e3v9GwOAEZLuN+yRhHFD/3meoyhpmvOwgPUnPWTxnS4at+qIxUCMG1mihDK1A3UT82NQz60imOlM27jbdoXt2QfyFMm+YhidDkLF1vLUagM6BgD56KyKA==")!

	/// A JWS read without checking it.
	public struct Parsed {
		public var transaction: FxGripStoreKitSignedTransaction
		/// DER certificates, leaf first.
		public var chain: [Data]
		/// The ASCII `header.payload` the signature covers.
		public var signingInput: Data
		/// The raw `r || s` signature.
		public var signature: Data
	}

	/// Reads a compact JWS without checking it.
	public static func parse(_ jws: String) throws -> Parsed {
		let parts = jws.split(separator: ".", omittingEmptySubsequences: false)
		guard parts.count == 3 else {
			throw FxGripStoreKitVerificationError.format("A compact JWS has three parts")
		}
		guard let header = jsonObject(parts[0]), let payload = jsonObject(parts[1]) else {
			throw FxGripStoreKitVerificationError.format("The JWS header or payload is not base64url JSON")
		}
		guard header["alg"] as? String == "ES256" else {
			throw FxGripStoreKitVerificationError.format("The JWS algorithm is not ES256")
		}
		guard let x5c = header["x5c"] as? [String], x5c.count >= 2 else {
			throw FxGripStoreKitVerificationError.format("The JWS header has no certificate chain")
		}
		let chain = x5c.compactMap { Data(base64Encoded: $0) }
		guard chain.count == x5c.count, !chain.contains(where: \.isEmpty) else {
			throw FxGripStoreKitVerificationError.format("A certificate in the JWS chain is not base64")
		}
		guard let signature = base64URLDecode(parts[2]), signature.count == 64 else {
			throw FxGripStoreKitVerificationError.format("The JWS signature is not a 64-byte ES256 signature")
		}
		guard let productID = payload["productId"] as? String, !productID.isEmpty,
			  let bundleID = payload["bundleId"] as? String, !bundleID.isEmpty,
			  let signedDate = date(payload["signedDate"]) else {
			throw FxGripStoreKitVerificationError.format("The JWS payload lacks a product, a bundle identifier, or a signing date")
		}
		let transaction = FxGripStoreKitSignedTransaction(productID: productID,
														  bundleID: bundleID,
														  originalTransactionID: payload["originalTransactionId"] as? String,
														  transactionID: payload["transactionId"] as? String,
														  type: payload["type"] as? String,
														  environment: payload["environment"] as? String,
														  purchaseDate: date(payload["purchaseDate"]),
														  expiresAt: date(payload["expiresDate"]),
														  revokedAt: date(payload["revocationDate"]),
														  signedDate: signedDate,
														  isIntroductoryOffer: (payload["offerType"] as? NSNumber)?.intValue == 1)
		return Parsed(transaction: transaction, chain: chain, signingInput: Data("\(parts[0]).\(parts[1])".utf8), signature: signature)
	}

	/// Parses a transaction JWS and checks its signature at its signing date.
	public static func verify(_ jws: String, anchors: [Data] = []) throws -> FxGripStoreKitSignedTransaction {
		let parsed = try parse(jws)
		if parsed.transaction.environment == "Xcode" {
			throw FxGripStoreKitVerificationError.xcodeEnvironment
		}
		try verifySignature(chain: parsed.chain, signingInput: parsed.signingInput, signature: parsed.signature,
							at: parsed.transaction.signedDate, anchors: anchors.isEmpty ? [appleRootCAG3] : anchors)
		return parsed.transaction
	}

	/// Checks the chain to an anchor at a date, the marker extensions, and the leaf's ES256 signature.
	/// A certificate after the intermediate is ignored, because the anchor is pinned.
	public static func verifySignature(chain: [Data], signingInput: Data, signature: Data, at date: Date, anchors: [Data]) throws {
		guard chain.count >= 2,
			  let leaf = SecCertificateCreateWithData(nil, chain[0] as CFData),
			  let intermediate = SecCertificateCreateWithData(nil, chain[1] as CFData) else {
			throw FxGripStoreKitVerificationError.format("A certificate in the chain is not DER")
		}
		let anchorCertificates = anchors.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
		var trust: SecTrust?
		guard !anchorCertificates.isEmpty,
			  SecTrustCreateWithCertificates([leaf, intermediate] as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess,
			  let trust else {
			throw FxGripStoreKitVerificationError.untrustedChain("The chain could not be evaluated")
		}
		SecTrustSetAnchorCertificates(trust, anchorCertificates as CFArray)
		SecTrustSetAnchorCertificatesOnly(trust, true)
		SecTrustSetNetworkFetchAllowed(trust, false)
		SecTrustSetVerifyDate(trust, date as CFDate)
		var error: CFError?
		guard SecTrustEvaluateWithError(trust, &error) else {
			throw FxGripStoreKitVerificationError.untrustedChain((error as Error?)?.localizedDescription ?? "The chain does not lead to the anchor")
		}
		guard hasExtension(leaf, leafMarkerOID) else {
			throw FxGripStoreKitVerificationError.missingMarker("The leaf lacks the App Store receipt-signing marker")
		}
		guard hasExtension(intermediate, intermediateMarkerOID) else {
			throw FxGripStoreKitVerificationError.missingMarker("The intermediate lacks Apple's intermediate marker")
		}
		guard let key = SecCertificateCopyKey(leaf),
			  let external = SecKeyCopyExternalRepresentation(key, nil) as Data?,
			  let publicKey = try? P256.Signing.PublicKey(x963Representation: external),
			  let ecdsa = try? P256.Signing.ECDSASignature(rawRepresentation: signature),
			  publicKey.isValidSignature(ecdsa, for: signingInput) else {
			throw FxGripStoreKitVerificationError.badSignature
		}
	}

	private static func hasExtension(_ certificate: SecCertificate, _ oid: String) -> Bool {
		let values = SecCertificateCopyValues(certificate, [oid] as CFArray, nil) as? [String: Any]
		return values?[oid] != nil
	}

	private static func base64URLDecode(_ text: Substring) -> Data? {
		if text.contains(where: { $0 == "+" || $0 == "/" || $0 == "=" }) {
			return nil
		}
		var standard = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
		standard += String(repeating: "=", count: (4 - standard.count % 4) % 4)
		return Data(base64Encoded: standard)
	}

	private static func jsonObject(_ text: Substring) -> [String: Any]? {
		guard let data = base64URLDecode(text) else {
			return nil
		}
		return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
	}

	/// A millisecond time field as a date.
	private static func date(_ value: Any?) -> Date? {
		guard let number = value as? NSNumber else {
			return nil
		}
		return Date(timeIntervalSince1970: number.doubleValue / 1000)
	}
}
