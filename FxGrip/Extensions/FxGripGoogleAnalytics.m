/*!
	@file       FxGripGoogleAnalytics.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripGoogleAnalytics
	@abstract   Implements the telemetry extension that logs effect notifications to Google Analytics.
	@discussion Introduced in FxGrip 0.1.0. The capture path sorts the rules by priority on first use
	            after a change, evaluates each notification against them, and applies the idle latch
	            before logging. Firebase is invoked by name so the framework carries no link-time
	            dependency on it.
*/

#import "FxGripGoogleAnalytics.h"
#import <BEFoundation/NSPriorityNotificationCenter.h>
#import "FxGripTileableEffect+Notifications.h"
#import <BEFoundation/BEPredicateRule.h>
#import "FxGripTileableEffect+Extensions.h"
#import "FxGrip_ARC.h"

//@import FirebaseCore;
//@import FirebaseFirestore;
//@import FirebaseAuth;

@interface FxGripGoogleAnalytics ()
{
	// Cleared when a rule is added; the capture path re-sorts by priority only while set.
	BOOL _captureRulesSorted;
	NSMutableArray<id<FxGripTelemetrySink>> *_sinks;
}
@end

/*!
	@abstract	The extension that captures effect notifications and logs them as Google Analytics events.
	@discussion	Introduced in FxGrip 0.1.0. Rules are sorted by priority on demand, evaluated deny-by-default,
				and the accepted events pass through the idle latch before Firebase logs them.
*/
@implementation FxGripGoogleAnalytics

- (id)init
{
	self = [super init];
	if (self) {
		_captureEvents = NARC_RETAIN(NSMutableArray.new);
		_captureRulesSorted = YES;
		_lastEventDates = NARC_RETAIN(NSMutableDictionary.new);
		_sinks = NARC_RETAIN(NSMutableArray.new);
		_eventLatchInterval = 0.5;
		_measurementID = nil;
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_captureEvents);
	NARC_RELEASE(_lastEventDates);
	NARC_RELEASE(_sinks);

	SUPER_DEALLOC();
}

#pragma mark Sinks

- (NSArray<id<FxGripTelemetrySink>> *)sinks
{
	@synchronized (_sinks) {
		return [_sinks copy];
	}
}

- (void)addSink:(nonnull id<FxGripTelemetrySink>)sink
{
	@synchronized (_sinks) {
		if ([_sinks indexOfObjectIdenticalTo:sink] == NSNotFound) {
			[_sinks addObject:sink];
		}
	}
}

- (void)removeSink:(nonnull id<FxGripTelemetrySink>)sink
{
	@synchronized (_sinks) {
		[_sinks removeObjectIdenticalTo:sink];
	}
}

#pragma mark Capture rules


/*! @abstract Adds a name-matching capture rule at the default priority. */
- (NSPredicate*)addCaptureEvent:(nonnull NSNotificationName)name
{
	return [self addCaptureEvent:name priority:0];
}

/*!
	@method		addCaptureEvent:priority:
	@abstract	Adds a name-matching capture rule, reading the accept or deny outcome from the name.
	@discussion	Introduced in FxGrip 0.1.0. A leading "-" denies and a leading "+" accepts; the prefix
				is stripped before the name becomes the match pattern. A bare name accepts. */
- (NSPredicate*)addCaptureEvent:(nonnull NSNotificationName)name priority:(NSInteger)priority
{
	BOOL outcome = YES;
	BOOL strip = [name hasPrefix:@"+"];
	if ([name hasPrefix:@"-"]) {
		outcome = NO;
		strip = YES;
	}
	if (strip) {
		name = [name substringFromIndex:1];
	}
	return [self addCaptureEvent:name outcome:outcome priority:priority];
}

/*! @abstract Adds a name-matching capture rule with an explicit outcome at the default priority. */
- (NSPredicate*)addCaptureEvent:(nonnull NSNotificationName)name outcome:(BOOL)outcome
{
	return [self addCaptureEvent:name outcome:outcome priority:0];
}

/*!
	@method		addCaptureEvent:outcome:priority:
	@abstract	Adds a rule that matches the notification name with LIKE, at a given outcome and priority.
	@return		The created rule. */
- (BEPredicateRule *)addCaptureEvent:(nonnull NSNotificationName)name outcome:(BOOL)outcome priority:(NSInteger)priority
{
	BEPredicateRule *predicate = [BEPredicateRule ruleWithFormat:@"name LIKE %@", name];
	predicate.outcome = outcome;
	predicate.itemPriorityInteger = priority;
	[self addCapturePredicate:predicate];
	return predicate;
}

- (BEPredicateRule *)addCaptureRule:(nonnull NSString*)rule outcome:(NSInteger)outcome, ...
{
	va_list args;
	va_start(args, outcome);
	BEPredicateRule *predicate = [BEPredicateRule ruleWithFormat:rule arguments:args];
	va_end(args);
	predicate.outcome = outcome;
	[self addCapturePredicate:predicate];
	return predicate;
}
 
- (BEPredicateRule*)addCaptureRule:(nonnull NSString*)rule outcome:(BOOL)outcome priority:(NSInteger)priority, ...
{
	va_list args;
	va_start(args, priority);
	BEPredicateRule *predicate = [BEPredicateRule ruleWithFormat:rule arguments:args];
	va_end(args);
	predicate.outcome = outcome;
	predicate.itemPriorityInteger = priority;
	[self addCapturePredicate:predicate];
	return predicate;
}

/*! @abstract Appends a rule and marks the rule list for re-sorting before the next evaluation. */
- (void)addCapturePredicate:(nonnull NSPredicate*)predicate
{
	[_captureEvents addObject:predicate];
	_captureRulesSorted = NO;
}


- (BOOL)removeCaptureRule:(nonnull NSPredicate*)predicate
{
	BOOL hasElement = [_captureEvents containsObject:predicate];
	[_captureEvents removeObject:predicate];
	return hasElement;
}

- (nonnull NSArray*)captureRules
{
	return [_captureEvents copy];
}



/*!
	@method		extInit:
	@abstract	Installs the default capture rules and attaches the extension to the effect's notifier.
	@discussion	Introduced in FxGrip 0.1.0. Firebase is configured by name when the FIRApp class is present. */
// The dispatch table wires the init notification to extInit: (with the NSNotification
// argument); a zero-argument extInit is never invoked.
- (void)extInit:(nonnull NSNotification *)notification
{
	if (self.measurementID == nil && self.effect.effectBase.isGoogleAnalyticsInstalled) {
		self.measurementID = self.effect.effectBase.gaIdentifier;
	}

	[self addCaptureEvent:FxGripTileableEffectFinishInitialSetupName];
	[self addCaptureEvent:FxGripTileableEffectAddedToDocumentName];
	[self addCaptureEvent:FxGripTileableEffectRemovedFromDocumentName];
	
	[self addCaptureEvent:kFxGripGoogleAnalyticsSelfRemovePredicate priority:32000];
	[self addCaptureEvent:@"-FxGripNotify*" priority:32001];
	[self addCaptureEvent:@"-*" priority:32700];
	
	[self.effect.notifier addObserver:self selector:@selector(captureEvent:) name:nil object:self.effect];
	
	Class firApp = NSClassFromString(@"FIRApp");
	
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
	[firApp performSelector: NSSelectorFromString(@"configure")];
#pragma clang diagnostic pop
}


/*!
	@method		captureEvent:
	@abstract	Evaluates a posted notification against the capture rules and logs it when accepted.
	@discussion	Introduced in FxGrip 0.1.0. The rules sort by priority on first use after a change.
				The first matching rule decides the outcome, and the idle latch suppresses repeats
				before the event reaches the logger. Runs on the thread the host posts on. */
- (void)captureEvent:(NSNotification * _Nonnull)notification
{
	NSNotificationName name = notification.name;
	
	if (!name) {
		return;
	}
	
	if (!_captureRulesSorted) {
		[_captureEvents sortArrayUsingItemPriority];
		_captureRulesSorted = YES;
	}

	// Deny by default: an event is logged only when the first matching rule explicitly
	// accepts it. No match, or a match with any non-accept outcome, denies. This makes
	// the privacy default structural — omitting a catch-all reject rule can never
	// fail open into logging every event.
	BOOL shouldLog = NO;
	for (BEPredicateRule *predicate in _captureEvents) {
		if (![predicate evaluateWithObject:notification]) {
			continue;
		}
		shouldLog = (predicate.outcome == BEPredicateRuleAccept);
		break;
	}
	if (!shouldLog) {
		return;
	}

	NSNumber *parameterID = notification.userInfo[FxGripTileableEffectParameterChangedIDKey];
	if (![self shouldLogEventForKey:[self latchKeyForName:name parameterID:parameterID]]) {
		return;
	}

	// track aName with UUID, and plugin name.
	//if anObject is a Parameter, send int, float, bool, color, font, click help, menu item, point, RGB/A, String
	NSMutableDictionary *parameters = [NSMutableDictionary dictionary];
	parameters[@"Plugin UUID"] = self.effect.pluginUUID;
	parameters[@"Plugin Name"] = self.effect.pluginDisplayName;
	if (parameterID) {
		parameters[@"Parameter ID"] = parameterID;
	}
	[self logWithName:name parameters:parameters];
}


/*! @abstract The latch key for a notification, combining name and parameter ID so each control latches once. */
- (NSString*)latchKeyForName:(nonnull NSNotificationName)name parameterID:(nullable NSNumber*)parameterID
{
	if (parameterID) {
		// A control byte separates the two components so no name can collide with a name+ID key.
		return [NSString stringWithFormat:@"%@\x01%@", name, parameterID];
	}
	return name;
}

/*!
	@method		shouldLogEventForKey:
	@abstract	Answers whether a key's event may log now, applying the idle latch.
	@return		YES when the latch is disabled or the key has been idle for eventLatchInterval. */
// Leading-edge idle latch: the first event for a key logs; further events with the same key are
// suppressed until the key has been idle for eventLatchInterval. Each event refreshes the key's
// timestamp, so a continuous interaction stays latched for its whole duration and reopens only
// after the control settles. Runs on whatever thread the host posts the notification on.
- (BOOL)shouldLogEventForKey:(nonnull NSString*)key
{
	if (self.eventLatchInterval <= 0.0) {
		return YES;
	}
	@synchronized (_lastEventDates) {
		NSDate *now = NSDate.date;
		NSDate *last = _lastEventDates[key];
		BOOL idle = !last || [now timeIntervalSinceDate:last] >= self.eventLatchInterval;
		_lastEventDates[key] = now;
		return idle;
	}
}
 

/*!
	@method		logWithName:parameters:
	@abstract	Hands one event to the sinks, and to Firebase Analytics when a measurementID is set.
	@discussion	Introduced in FxGrip 0.1.0. The FIRAnalytics class is resolved by name, so the call is
				inert when Firebase is absent. */
- (void)logWithName:(NSString*_Nonnull)eventName parameters:(NSDictionary*)parameters
{
	for (id<FxGripTelemetrySink> sink in self.sinks) {
		[sink logEvent:eventName parameters:parameters.copy];
	}
	if (_measurementID) {
		Class firAnalytics = NSClassFromString(@"FIRAnalytics");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
		[firAnalytics performSelector: NSSelectorFromString(@"logEventWithName:parameters:") withObject:eventName.copy withObject:parameters.copy];
#pragma clang diagnostic pop
	}
	
}


@end




/*!
	@abstract	The effect-side accessors that resolve and install the Google Analytics extension.
	@discussion	Introduced in FxGrip 0.1.0. gaIdentifier reads the plugin property, and the loader
				installs the extension when isGoogleAnalyticsInstalled is YES.
*/
@implementation FxGripTileableEffect (GoogleAnalytics)

/*! @abstract YES when gaIdentifier names a usable, non-disabled identifier. */
- (BOOL)isGoogleAnalyticsInstalled
{
	NSString *identifier = self.gaIdentifier;
	if (!identifier || !identifier.length || [identifier hasPrefix:@"-"]) {
		return NO;
	}
	return YES;
}

/*! @abstract The Google Analytics identifier declared under the plugin's "googleanalytics" property. */
- (nullable NSString*)gaIdentifier
{
	return self.pluginProperties[kProPlugPlugInX_GoogleAnalyticsProperty];;
}

/*! @abstract The installed Google Analytics extension, or nil when none is installed. */
- (FxGripGoogleAnalytics*)googleAnalytics
{
	return [self extensionForClass:FxGripGoogleAnalytics.class];
}


/*! @abstract Creates the Google Analytics extension instance for the loader to install. */
- (nonnull FxGripGoogleAnalytics*)newGoogleAnalyticsExtension
{
	return [FxGripGoogleAnalytics.alloc init];
}

@end
