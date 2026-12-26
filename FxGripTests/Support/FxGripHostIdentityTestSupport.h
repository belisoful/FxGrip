/*!
	@file       FxGripHostIdentityTestSupport.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-25
	@header     FxGripHostIdentityTestSupport
	@abstract   Sets the connected host the shared principal delegates report, for one test.
	@discussion Introduced in FxGrip 0.1.0. FxGripConnectedHostBundleIdentifier reads the shared
	            FxGripPrincipalDelegate and the shared FxGripPluginInfo, which FxPlug fills when a
	            host connects. The test process has no host, and both objects live for the whole
	            process, so a test that sets a host restores the earlier one when it ends.
*/

#import <XCTest/XCTest.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class		FxGripHostIdentityTestSupport
	@abstract	Sets the host bundle identifier on both shared principal delegates for a test.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@interface FxGripHostIdentityTestSupport : NSObject

/*!
	@method		connectPrincipalDelegateHost:pluginInfoHost:forTest:
	@abstract	Reports a host to each shared principal delegate until the test ends.
	@param		principalHost	The identifier the shared FxGripPrincipalDelegate reports; nil for none.
	@param		pluginInfoHost	The identifier the shared FxGripPluginInfo reports; nil for none.
	@param		test			The test whose teardown restores the identifiers found at the call. */
+ (void)connectPrincipalDelegateHost:(nullable NSString *)principalHost
					  pluginInfoHost:(nullable NSString *)pluginInfoHost
							 forTest:(XCTestCase *)test;

@end

NS_ASSUME_NONNULL_END
