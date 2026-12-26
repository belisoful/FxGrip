/*!
	@file       FxGripHostIdentityTestSupport.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-25
	@header     FxGripHostIdentityTestSupport
	@abstract   Sets the connected host the shared principal delegates report, for one test.
	@discussion Introduced in FxGrip 0.1.0. See FxGripHostIdentityTestSupport.h.
*/

#import "FxGripHostIdentityTestSupport.h"
#import <FxGrip/FxGripPluginInfo.h>
#import <FxGrip/FxGripPrincipalDelegate.h>

@implementation FxGripHostIdentityTestSupport

+ (void)connectPrincipalDelegateHost:(NSString *)principalHost
					  pluginInfoHost:(NSString *)pluginInfoHost
							 forTest:(XCTestCase *)test
{
	FxGripPrincipalDelegate *principal = [FxGripPrincipalDelegate sharedInstance];
	FxGripPluginInfo *pluginInfo = [FxGripPluginInfo sharedInstance];
	NSString *earlierPrincipalHost = principal.hostBundleIdentifier;
	NSString *earlierPrincipalVersion = principal.hostVersion;
	NSString *earlierPluginInfoHost = pluginInfo.hostBundleIdentifier;
	NSString *earlierPluginInfoVersion = pluginInfo.hostVersion;
	[test addTeardownBlock:^{
		[principal didEstablishConnectionWithHost:earlierPrincipalHost version:earlierPrincipalVersion];
		[pluginInfo didEstablishConnectionWithHost:earlierPluginInfoHost version:earlierPluginInfoVersion];
	}];
	[principal didEstablishConnectionWithHost:principalHost version:principalHost != nil ? @"1.0" : nil];
	[pluginInfo didEstablishConnectionWithHost:pluginInfoHost version:pluginInfoHost != nil ? @"1.0" : nil];
}

@end
