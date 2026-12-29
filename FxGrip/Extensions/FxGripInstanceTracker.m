/*!
	@file       FxGripInstanceTracker.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripInstanceTracker
	@abstract   Implements the per-UUID registry of live plugin instances.
	@discussion Introduced in FxGrip 0.1.0. A process-wide dictionary maps a plugin UUID to an array of
	            non-retaining pointer values. Registry mutations are synchronized. Each extension
	            captures its effect's identity when added, so the dealloc sweep can remove the entry
	            after the weak effect reference and the teardown notification are gone.
*/

#import "FxGripInstanceTracker.h"
#import "FxGripTileableEffect.h"
#import "FxGripTileableEffect+Extensions.h"
#import "FxGripTileableEffect+Timing.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripOOBParameterAccess.h"
#import "FxGrip_ARC.h"

/*! One registered effect. The reference reads nil from the moment the effect starts to go, and the
	address names it for the removal after that. */
@interface FxGripTrackedInstance : NSObject
{
	@public
	__weak FxGripTileableEffect *effect;
	void *pointer;
}
@end

@implementation FxGripTrackedInstance
@end

static NSMutableDictionary<NSString*, NSMutableArray<FxGripTrackedInstance*>*>    *gEffectInstances  = nil;

/*! The position of an effect in its bucket, or NSNotFound. Callers hold the lock of the registry. */
static NSUInteger FxGripInstanceTrackerIndex(NSArray<FxGripTrackedInstance*> *bucket, void *pointer)
{
	return [bucket indexOfObjectPassingTest:^BOOL(FxGripTrackedInstance *instance, NSUInteger index, BOOL *stop) {
		return instance->pointer == pointer;
	}];
}

/*! The live effects of a UUID, in the order they were added. The host is asked about them after the
	lock is released. */
static NSArray<FxGripTileableEffect*> *FxGripInstanceTrackerLive(NSString *uuid)
{
	NSMutableArray<FxGripTileableEffect*> *live = [NSMutableArray array];
	if (uuid == nil) {
		return live;
	}
	@synchronized (gEffectInstances) {
		for (FxGripTrackedInstance *instance in gEffectInstances[uuid]) {
			FxGripTileableEffect *effect = instance->effect;
			if (effect != nil) {
				[live addObject:effect];
			}
		}
	}
	return live;
}



/*!
	@abstract	The extension that maintains the per-UUID registry of live plugin instances.
	@discussion	Introduced in FxGrip 0.1.0. The registry holds weak references and answers
				sibling and timeline-neighbor queries.
*/
@implementation FxGripInstanceTracker
{
	// Identity captured when the effect is added, so the registry entry can be removed
	// in dealloc: self.effect is weak and reads nil by then, and the teardown
	// notification never arrives (the center's object filter is nil mid-dealloc).
	NSString *_trackedInstanceUUID;
	void *_trackedInstancePointer;
}

static dispatch_once_t gInstanceTrackerOnce = 0;

- (nonnull instancetype)init
{
	self = [super init];
	if (self) {
		dispatch_once(&gInstanceTrackerOnce, ^{
			gEffectInstances = [NSMutableDictionary.alloc init];
		});
	}
	return self;
}

/*! Removes an effect pointer from the registry under its UUID, pruning an emptied
	bucket. Idempotent, so the dealloc sweep and an explicit removal never conflict. */
static void FxGripInstanceTrackerRemove(NSString *uuid, void *pointer)
{
	if (uuid == nil || pointer == NULL) {
		return;
	}
	@synchronized (gEffectInstances) {
		NSMutableArray<FxGripTrackedInstance*> *bucket = gEffectInstances[uuid];
		if (bucket == nil) {
			return;
		}
		NSUInteger index = FxGripInstanceTrackerIndex(bucket, pointer);
		if (index != NSNotFound) {
			[bucket removeObjectAtIndex:index];
		}
		if (bucket.count == 0) {
			[gEffectInstances removeObjectForKey:uuid];
		}
	}
}

- (void)dealloc
{
	FxGripInstanceTrackerRemove(_trackedInstanceUUID, _trackedInstancePointer);
	NARC_RELEASE(_trackedInstanceUUID);
	SUPER_DEALLOC();
}


#pragma mark -
#pragma mark Instance Tracking and Management

/*!
	@method		instances
	@abstract	The live sibling instances of this effect's plugin UUID.
	@discussion	Introduced in FxGrip 0.1.0. Do not retain the result. It links every plugin instance
				and would form a retain cycle. */
// Do NOT keep this array. It is for temporary purposes only because it links all the plugin instances
//	and would cause circular references in garbage collection.
- (NSArray<id<FxGripTileableEffect>> *)instances
{
	return [FxGripInstanceTrackerLive(self.effect.pluginUUID) copy];
}

/*!
	@method		extAddedToDocument:
	@abstract	Registers the effect under its plugin UUID and captures its identity for dealloc.
	@discussion	Introduced in FxGrip 0.1.0. Returns when the effect is not an FxGripTileableEffect or
				its UUID is nil, because a nil key cannot address the registry. */
// Called in FxTileableEffect::init
- (void)extAddedToDocument:(nonnull NSNotification*)notification;
{
	id<FxGripTileableEffect> effect = notification.object;
	if (![effect isKindOfClass:FxGripTileableEffect.class]) {
		return;
	}
	// A nil UUID cannot key the registry; the setter below would raise on a nil key. The
	// instances getter guards the same case.
	if (effect.pluginUUID == nil) {
		return;
	}
	@synchronized (gEffectInstances) {
		if (!gEffectInstances[effect.pluginUUID]) {
			gEffectInstances[effect.pluginUUID] = [NSMutableArray.alloc init];
		}

		if (FxGripInstanceTrackerIndex(gEffectInstances[effect.pluginUUID], (__bridge void*)effect) == NSNotFound) {
			FxGripTrackedInstance *instance = [[FxGripTrackedInstance alloc] init];
			instance->effect = (FxGripTileableEffect *)effect;
			instance->pointer = (__bridge void*)effect;
			[gEffectInstances[effect.pluginUUID] addObject:instance];
		}
	}

	// Capture identity for the dealloc-time removal (self.effect is weak and the
	// teardown notification will not arrive).
	NARC_RELEASE(_trackedInstanceUUID);
	_trackedInstanceUUID = NARC_RETAIN([effect.pluginUUID copy]);
	_trackedInstancePointer = (__bridge void*)effect;
}

/*!
	@method		extRemovedFromDocument:
	@abstract	Removes the effect from the registry and clears the captured pointer.
	@discussion	Introduced in FxGrip 0.1.0. Returns when the effect is not an FxGripTileableEffect. */
- (void)extRemovedFromDocument:(nonnull NSNotification*)notification;
{
	FxGripTileableEffect *effect = notification.object;
	if (![effect isKindOfClass:FxGripTileableEffect.class]) {
		return;
	}
	FxGripInstanceTrackerRemove(effect.pluginUUID, (__bridge void*)effect);
	if ((__bridge void*)effect == _trackedInstancePointer) {
		_trackedInstancePointer = NULL;
	}
}


/*!
	@method		startTimeOfNextEffect:
	@abstract	The nearest later timeline start time among the effect's sibling instances.
	@param		effect	The effect whose neighbors are examined.
	@return		The next sibling's timeline start time, or kCMTimeInvalid when none is later. */
- (CMTime)startTimeOfNextEffect:(id<FxGripTileableEffect>)effect;
{
	CMTime  timelineEffectTime  = effect.effectStartTimeInTimeline;
	CMTime  startTime   = kCMTimeInvalid;

	CMTime  nextTimelineTime    = kCMTimePositiveInfinity;
	for (id<FxGripTileableEffect> plugin in FxGripInstanceTrackerLive(effect.pluginUUID))
	{
		if (plugin != effect)
		{
			FxGripOOBParameterAccess *__attribute__((unused)) accessor = [plugin startContext];

			CMTime  pluginTimelineTime  = plugin.effectStartTimeInTimeline;
			if (CMTimeCompare(timelineEffectTime, pluginTimelineTime) < 0) {
				if (CMTimeCompare(pluginTimelineTime, nextTimelineTime) < 0) {
					nextTimelineTime = pluginTimelineTime;
				}
			}
		}
	}

	if (CMTimeCompare(nextTimelineTime, kCMTimePositiveInfinity) != 0) {
		startTime = nextTimelineTime;
	}
	
	return startTime;
}

/*!
	@method		startTimeOfPreviousEffect:
	@abstract	The nearest earlier timeline start time among the effect's sibling instances.
	@param		effect	The effect whose neighbors are examined.
	@return		The previous sibling's timeline start time, or kCMTimeInvalid when none is earlier. */
- (CMTime)startTimeOfPreviousEffect:(id<FxGripTileableEffect>)effect;
{
	CMTime  timelineEffectTime  = effect.effectStartTimeInTimeline;
	CMTime  startTime   = kCMTimeInvalid;

	CMTime  prevTimelineTime    = kCMTimeNegativeInfinity;
	for (id<FxGripTileableEffect> plugin in FxGripInstanceTrackerLive(effect.pluginUUID))
	{
		if (plugin != effect)
		{
			FxGripOOBParameterAccess *__attribute__((unused)) accessor = [plugin startContext];

			CMTime  pluginTimelineTime  = plugin.effectStartTimeInTimeline;
			if (CMTimeCompare(timelineEffectTime, pluginTimelineTime) > 0) {
				if (CMTimeCompare(pluginTimelineTime, prevTimelineTime) > 0) {
					prevTimelineTime = pluginTimelineTime;
				}
			}
		}
	}
	if (CMTimeCompare(prevTimelineTime, kCMTimeNegativeInfinity) != 0) {
		startTime = prevTimelineTime;
	}
	
	return startTime;
}

@end




#pragma mark -
#pragma mark FxGripTileableEffect (InstanceTracker)

/*!
	@abstract	The effect-side accessors for the instance tracker extension.
	@discussion	Introduced in FxGrip 0.1.0. The accessors read the shared registry by the effect's
				plugin UUID.
*/
@implementation FxGripTileableEffect (InstanceTracker)

- (nullable FxGripInstanceTracker*)newFxInstanceTracker
{
	return [FxGripInstanceTracker.alloc init];
}

- (BOOL)isTrackingInstances
{
	return self.pluginProperties.pluginTrackInstances;
}

- (FxGripInstanceTracker*_Nullable)instanceTracker
{
	return [self extensionForClass:FxGripInstanceTracker.class];
}


- (nonnull NSArray<id<FxGripTileableEffect>>*)instances
{
	return self.instanceTracker.instances ?: @[];
}

- (NSUInteger)instanceCount
{
	return FxGripInstanceTrackerLive(self.pluginUUID).count;
}


- (nullable id<FxGripTileableEffect>)instanceAtIndex:(int)index
{
	NSArray<FxGripTileableEffect*> *live = FxGripInstanceTrackerLive(self.pluginUUID);
	return index >= 0 && (NSUInteger)index < live.count ? live[index] : nil;
}

@end
