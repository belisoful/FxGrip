/*!
	@file       FxGripTrialProvider.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripTrialProvider
	@abstract   Implements the licensing provider of a trial with a number of days and no store.
	@discussion Introduced in FxGrip 0.1.0. The provider keeps the date of the first use, and the last date it saw, for each product.
*/

#import "FxGripTrialProvider.h"
#import "FxGripLicenseEntitlement.h"
#import "FxGripLicensing.h"

static const NSTimeInterval kFxGripTrialDay = 24 * 60 * 60;
/*! How far the clock moves before the last date seen is written again. */
static const NSTimeInterval kFxGripTrialSeenInterval = 60 * 60;

/*!
	@abstract	The `trial` licensing provider.
	@discussion	Introduced in FxGrip 0.1.0. */
@implementation FxGripTrialProvider
{
	NSUserDefaults *_defaults;
}

+ (void)load
{
	[FxGripLicensing registerProviderClass:self forName:kFxGripLicensingProviderName_Trial];
}

- (nonnull instancetype)initWithDays:(double)days defaults:(nonnull NSUserDefaults *)defaults
{
	self = [super init];
	if (self != nil) {
		_days = days;
		_defaults = defaults;
	}
	return self;
}

+ (nonnull instancetype)providerWithSettings:(nonnull NSDictionary<NSString *, id> *)settings
{
	NSNumber *days = settings[kFxGripLicensingProperty_TrialDays];
	return [[self alloc] initWithDays:[days isKindOfClass:NSNumber.class] ? days.doubleValue : kFxGripTrialDefaultDays
							 defaults:NSUserDefaults.standardUserDefaults];
}

- (nonnull instancetype)init
{
	return [self initWithDays:kFxGripTrialDefaultDays defaults:NSUserDefaults.standardUserDefaults];
}

/*! The date under a name for a product, stored as now when there is none. */
- (nonnull NSDate *)date:(NSString *)name ofProduct:(NSString *)productID now:(NSDate *)now
{
	NSString *key = [NSString stringWithFormat:@"FxGripTrial%@-%@", name, productID];
	NSDate *date = [_defaults objectForKey:key];
	if (![date isKindOfClass:NSDate.class]) {
		date = now;
		[_defaults setObject:date forKey:key];
	}
	return date;
}

/*! The date of the first use. The later of now and the last date seen comes back in latest. */
- (nonnull NSDate *)firstUseOfProduct:(NSString *)productID latest:(NSDate * _Nullable * _Nonnull)latest
{
	@synchronized (self) {
		NSDate *now = NSDate.date;
		NSDate *first = [self date:@"FirstUse" ofProduct:productID now:now];
		NSDate *seen = [self date:@"LastSeen" ofProduct:productID now:now];
		if ([now timeIntervalSinceDate:seen] > kFxGripTrialSeenInterval) {
			[_defaults setObject:now forKey:[@"FxGripTrialLastSeen-" stringByAppendingString:productID]];
		}
		*latest = [now laterDate:seen];
		return first;
	}
}

- (double)remainingDaysForProduct:(nonnull NSString *)productID
{
	NSDate *latest = nil;
	NSDate *first = [self firstUseOfProduct:productID latest:&latest];
	return MAX(_days - [latest timeIntervalSinceDate:first] / kFxGripTrialDay, 0);
}

#pragma mark FxGripLicensingProvider

- (NSString *)providerName
{
	return kFxGripLicensingProviderName_Trial;
}

- (BOOL)isAvailable
{
	return YES;
}

- (FxGripLicenseStatus)licenseStatusForProduct:(NSString *)productID
{
	return [self remainingDaysForProduct:productID] > 0 ? FxGripLicenseStatusTrial : FxGripLicenseStatusExpired;
}

/*! @abstract The entitlement carries the end of the trial, at which the extension asks for the status again. */
- (nullable FxGripLicenseEntitlement *)entitlementForProduct:(NSString *)productID
{
	NSDate *latest = nil;
	NSDate *first = [self firstUseOfProduct:productID latest:&latest];
	return [[FxGripLicenseEntitlement alloc] initWithProductID:productID
												  providerName:self.providerName
														status:[self licenseStatusForProduct:productID]
														  kind:FxGripLicenseKindTrial
														 email:nil
													  issuedAt:first
													 expiresAt:[first dateByAddingTimeInterval:_days * kFxGripTrialDay]
												  updatesUntil:nil
													 willRenew:NO
												inBillingRetry:NO
												  activationID:nil
													 machineID:nil];
}

/*! @abstract The status changes with the date alone, so there is nothing to observe. */
- (void)startObservingProduct:(NSString *)productID handler:(FxGripLicenseStatusHandler)handler
{
}

- (void)stopObservingProduct:(NSString *)productID
{
}

@end
