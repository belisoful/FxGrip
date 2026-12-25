/*!
	@file       FxGripCodeSignature.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripCodeSignature
	@abstract   Reads the entitlements a bundle's code signature carries.
	@discussion Introduced in FxGrip 0.1.0. The entitlements a process runs with come from the code
	            signature of its executable, so a configuration check reads them there. The reader
	            works on any bundle or executable on disk and needs no entitlement of its own.
*/

#ifndef FxGripCodeSignature_h
#define FxGripCodeSignature_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*! The entitlement that turns the app sandbox on. */
extern NSString *const FxGripEntitlementAppSandbox;
/*! The hardened-runtime entitlement that lets a process load code signed by another team. */
extern NSString *const FxGripEntitlementDisableLibraryValidation;

/*!
	@class      FxGripCodeSignature
	@abstract   Reads the entitlements a bundle's code signature carries.
	@discussion Introduced in FxGrip 0.1.0. The class reads the signature on disk through the
				Security framework's static code API.

	- unsigned code → nil
	- signed code with no entitlements → an empty dictionary
	- signed code with entitlements → the entitlement dictionary
*/
@interface FxGripCodeSignature : NSObject

/*!
	@method		entitlementsOfBundle:
	@abstract	Returns the entitlements in a bundle's code signature.
	@param		bundle	The bundle to read.
	@return		The entitlements, an empty dictionary when the signature carries none, or nil when
				the bundle has no code signature. */
+ (nullable NSDictionary<NSString *, id> *)entitlementsOfBundle:(NSBundle *)bundle;

/*!
	@method		entitlementsOfCodeAtURL:
	@abstract	Returns the entitlements in the code signature of a bundle or executable.
	@param		url		The file URL of a bundle or a Mach-O executable.
	@return		The entitlements, an empty dictionary when the signature carries none, or nil when
				the URL holds no signed code. */
+ (nullable NSDictionary<NSString *, id> *)entitlementsOfCodeAtURL:(NSURL *)url;

@end

NS_ASSUME_NONNULL_END

#endif
