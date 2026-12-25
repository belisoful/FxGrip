/*!
	@file       FxGripCodeSignature.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripCodeSignature
	@abstract   Implements the code-signature entitlement reader.
	@discussion Introduced in FxGrip 0.1.0. The reader asks the Security framework for the signing
	            information of the code on disk.
*/

#import "FxGripCodeSignature.h"
#import <Security/Security.h>

NSString *const FxGripEntitlementAppSandbox = @"com.apple.security.app-sandbox";
NSString *const FxGripEntitlementDisableLibraryValidation = @"com.apple.security.cs.disable-library-validation";

@implementation FxGripCodeSignature

+ (NSDictionary<NSString *, id> *)entitlementsOfBundle:(NSBundle *)bundle
{
	return [self entitlementsOfCodeAtURL:bundle.bundleURL];
}

+ (NSDictionary<NSString *, id> *)entitlementsOfCodeAtURL:(NSURL *)url
{
	NSDictionary *information = [self signingInformationOfCodeAtURL:url];
	// Unsigned code yields signing information with no identifier.
	if (information[(__bridge NSString *)kSecCodeInfoIdentifier] == nil) {
		return nil;
	}
	NSDictionary *entitlements = information[(__bridge NSString *)kSecCodeInfoEntitlementsDict];
	if (![entitlements isKindOfClass:NSDictionary.class]) {
		return @{};
	}
	return entitlements;
}

/*! The Security framework's signing information for the code at a URL, or nil when it cannot be read. */
+ (NSDictionary *)signingInformationOfCodeAtURL:(NSURL *)url
{
	SecStaticCodeRef code = NULL;
	if (SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &code) != errSecSuccess || code == NULL) {
		return nil;
	}
	CFDictionaryRef information = NULL;
	OSStatus status = SecCodeCopySigningInformation(code, kSecCSDefaultFlags, &information);
	CFRelease(code);
	if (status != errSecSuccess) {
		if (information != NULL) {
			CFRelease(information);
		}
		return nil;
	}
	return (__bridge_transfer NSDictionary *)information;
}

@end
