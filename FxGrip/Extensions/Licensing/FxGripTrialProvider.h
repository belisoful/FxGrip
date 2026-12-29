/*!
	@file       FxGripTrialProvider.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTrialProvider
	@abstract   Declares the licensing provider of a trial with a number of days and no store.
	@discussion Introduced in FxGrip 0.1.0. The provider keeps the date of the first use in the user defaults of the plug-in process.
*/

#ifndef FxGripTrialProvider_h
#define FxGripTrialProvider_h

#import <Foundation/Foundation.h>
#import <FxGrip/FxGripLicensingProvider.h>

/*! The registry name of the trial provider. */
#define kFxGripLicensingProviderName_Trial	@"trial"
/*! Number: the days a trial lasts from the first use. Read from the `licensing` plugin property. */
#define kFxGripLicensingProperty_TrialDays	@"days"
/*! The days of a trial whose record names none. */
#define kFxGripTrialDefaultDays				14

/*!
	@class		FxGripTrialProvider
	@abstract	The licensing provider named `trial`: Trial for a number of days, then Expired.
	@discussion	Introduced in FxGrip 0.1.0. The record names it with
				`@"licensing": @{ @"provider": @"trial", @"productID": @YES, @"days": @30 }`.

	The first status query of a product starts its trial. The date lives in the user defaults of the
	plug-in process, so every plug-in of a bundle with the same product ID shares it. A clock that is set
	back does not extend the trial. Whoever deletes the preferences file starts it again: the provider
	is a reminder, and no protection. It sells nothing, so the inspector has no Buy button.
*/
@interface FxGripTrialProvider : NSObject <FxGripLicensingProvider>

/*! Creates the provider with the days of the settings, kept in the standard user defaults. */
+ (nonnull instancetype)providerWithSettings:(nonnull NSDictionary<NSString *, id> *)settings;

/*!
	@method		initWithDays:defaults:
	@abstract	The designated initializer.
	@param		days		The length of the trial. 0 or less has expired from the start.
	@param		defaults	Where the date of the first use is kept. */
- (nonnull instancetype)initWithDays:(double)days defaults:(nonnull NSUserDefaults *)defaults NS_DESIGNATED_INITIALIZER;

/*! The length of the trial, in days. */
@property (readonly) double days;

/*! The days left for a product, or 0 when its trial has expired. Starts the trial of a new product. */
- (double)remainingDaysForProduct:(nonnull NSString *)productID;

@end

#endif /* FxGripTrialProvider_h */
