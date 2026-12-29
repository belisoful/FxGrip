/*!
	@file       FxGripPhysicsSimulationStore.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPhysicsSimulationStore
	@abstract   Implements the in-memory and FxGripFrameData-backed physics simulation stores.
	@discussion Introduced in FxGrip 0.1.0. The memory store guards a step dictionary with a lock and
	            discards steps when its signature changes. The frame-data store maps each step to a
	            record in an FxGripFrameData and keeps the signature under a reserved key, so the bake
	            persists with the document.
*/

#import "FxGripPhysicsSimulationStore.h"
#import "FxGripFrameData.h"
#import "FxGrip_ARC.h"

static NSString * const FxGripPhysicsStoreSignatureKey = @"__physicsSignature";

// A parameter drag gives each value a simulation of its own, so the store drops the oldest.
static const NSUInteger FxGripPhysicsStoreSimulationLimit = 4;

typedef NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSData *> *> FxGripPhysicsSteps;

@interface FxGripPhysicsMemoryStore ()
/*! Takes a simulation out of the store; nil when it holds none with the signature. */
- (nullable FxGripPhysicsSteps *)removeStepsForSignature:(NSString *)signature;
@end

#pragma mark - Memory store

/*!
	@abstract	A thread-safe in-memory step store; the session cache that does not persist.
	@discussion	Introduced in FxGrip 0.1.0. A lock guards the step dictionary and the stored signature.
*/
@implementation FxGripPhysicsMemoryStore
{
	NSLock *_lock;
	NSMutableDictionary<NSNumber *, NSDictionary<NSString *, NSData *> *> *_steps;
	NSString *_signature;
	NSMutableDictionary<NSString *, FxGripPhysicsSteps *> *_simulations;
	NSMutableArray<NSString *> *_recentSignatures; // the one used last at the end
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_lock = [[NSLock alloc] init];
		_steps = NARC_RETAIN([NSMutableDictionary dictionary]);
		_simulations = NARC_RETAIN([NSMutableDictionary dictionary]);
		_recentSignatures = NARC_RETAIN([NSMutableArray array]);
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_lock);
	NARC_RELEASE(_steps);
	NARC_RELEASE(_signature);
	NARC_RELEASE(_simulations);
	NARC_RELEASE(_recentSignatures);
	SUPER_DEALLOC();
}

/*! @abstract The stored body transforms at a step index, or nil on a miss. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex
{
	[_lock lock];
	NSDictionary<NSString *, NSData *> *transforms = _steps[@(stepIndex)];
	[_lock unlock];
	return transforms;
}

/*! @abstract Stores the body transforms at a step index; an empty map is ignored. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms forStep:(NSInteger)stepIndex
{
	if (transforms.count == 0) {
		return;
	}
	[_lock lock];
	_steps[@(stepIndex)] = [transforms copy];
	[_lock unlock];
}

/*! @abstract Removes every stored step. */
- (void)invalidate
{
	[_lock lock];
	[_steps removeAllObjects];
	[_simulations removeAllObjects];
	[_recentSignatures removeAllObjects];
	[_lock unlock];
}

/*! @abstract Clears the store when `signature` differs from the stored one, then records `signature`. */
- (void)invalidateIfSignatureChanged:(NSString *)signature
{
	[_lock lock];
	if (_signature == nil || ![_signature isEqualToString:signature]) {
		[_steps removeAllObjects];
		NARC_RELEASE(_signature);
		_signature = [signature copy];
	}
	[_lock unlock];
}

#pragma mark Several simulations

/*! Marks a simulation as the one used last. The caller holds the lock. */
- (void)touchSignature:(NSString *)signature
{
	if ([_recentSignatures.lastObject isEqualToString:signature]) {
		return;
	}
	[_recentSignatures removeObject:signature];
	[_recentSignatures addObject:signature];
}

/*! @abstract The stored transforms of one simulation at a step index, or nil on a miss. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex signature:(NSString *)signature
{
	[_lock lock];
	FxGripPhysicsSteps *steps = _simulations[signature];
	if (steps != nil) {
		[self touchSignature:signature];
	}
	NSDictionary<NSString *, NSData *> *transforms = NARC_RETAIN_AUTORELEASE(steps[@(stepIndex)]);
	[_lock unlock];
	return transforms;
}

/*! @abstract Stores the transforms of one simulation at a step index and drops the simulation unused the longest past the limit. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms
			  forStep:(NSInteger)stepIndex
			signature:(NSString *)signature
{
	if (transforms.count == 0) {
		return;
	}
	NSDictionary<NSString *, NSData *> *copied = NARC_AUTORELEASE([transforms copy]);
	[_lock lock];
	FxGripPhysicsSteps *steps = _simulations[signature];
	if (steps == nil) {
		steps = [NSMutableDictionary dictionary];
		_simulations[signature] = steps;
	}
	steps[@(stepIndex)] = copied;
	[self touchSignature:signature];
	while (_recentSignatures.count > FxGripPhysicsStoreSimulationLimit) {
		[_simulations removeObjectForKey:_recentSignatures.firstObject];
		[_recentSignatures removeObjectAtIndex:0];
	}
	[_lock unlock];
}

- (nullable FxGripPhysicsSteps *)removeStepsForSignature:(NSString *)signature
{
	[_lock lock];
	FxGripPhysicsSteps *steps = NARC_RETAIN_AUTORELEASE(_simulations[signature]);
	[_simulations removeObjectForKey:signature];
	[_recentSignatures removeObject:signature];
	[_lock unlock];
	return steps;
}

@end

#pragma mark - FrameData store

/*!
	@abstract	A step store backed by an FxGripFrameData, so the bake persists with the host document.
	@discussion	Introduced in FxGrip 0.1.0. Each step maps to a frame-data record; the signature lives
				under a reserved key. The steps of every other signature are in a memory store.
*/
@implementation FxGripPhysicsFrameDataStore
{
	// Held while the frame data changes from one simulation to another.
	NSLock *_lock;
	FxGripPhysicsMemoryStore *_others;
	NSString *_lastSignature;
}

- (instancetype)initWithFrameData:(FxGripFrameData *)frameData
{
	self = [super init];
	if (self != nil) {
		_frameData = NARC_RETAIN(frameData);
		_lock = [[NSLock alloc] init];
		_others = [[FxGripPhysicsMemoryStore alloc] init];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_frameData);
	NARC_RELEASE(_lock);
	NARC_RELEASE(_others);
	NARC_RELEASE(_lastSignature);
	SUPER_DEALLOC();
}

/*! @abstract The stored transforms at a step index, read from the matching frame-data record; nil on a miss or a non-dictionary record. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex
{
	NSObject<NSSecureCoding, NSCopying> *record = [_frameData recordAtIndex:stepIndex];
	return [record isKindOfClass:NSDictionary.class] ? (NSDictionary<NSString *, NSData *> *)record : nil;
}

/*! @abstract Stores the transforms as the frame-data record at a step index; an empty map is ignored. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms forStep:(NSInteger)stepIndex
{
	if (transforms.count == 0) {
		return;
	}
	[_frameData setRecord:[transforms copy] atIndex:stepIndex];
}

/*! @abstract Removes every stored step record from the frame data and every simulation in memory. */
- (void)invalidate
{
	[_others invalidate];
	[self removeRecords];
}

- (void)removeRecords
{
	for (NSNumber *index in [_frameData.frameIndexes copy]) {
		[_frameData removeRecordAtIndex:index.integerValue];
	}
}

/*! @abstract Clears the records when `signature` differs from the stored one, then records `signature`. */
- (void)invalidateIfSignatureChanged:(NSString *)signature
{
	NSString *stored = [_frameData objectForKey:FxGripPhysicsStoreSignatureKey];
	if (stored != nil && [stored isEqualToString:signature]) {
		return;
	}
	[self invalidate];
	[_frameData setObject:signature forKey:FxGripPhysicsStoreSignatureKey];
}

#pragma mark Several simulations

/*! Notes the signature used last and answers whether the frame data holds its simulation. The caller holds the lock. */
- (BOOL)frameDataHoldsSignature:(NSString *)signature
{
	if (![_lastSignature isEqualToString:signature]) {
		NARC_RELEASE(_lastSignature);
		_lastSignature = [signature copy];
	}
	NSString *stored = [_frameData objectForKey:FxGripPhysicsStoreSignatureKey];
	return [stored isKindOfClass:NSString.class] && [stored isEqualToString:signature];
}

/*! @abstract The stored transforms of one simulation at a step index, from the frame data or from memory. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex signature:(NSString *)signature
{
	[_lock lock];
	NSDictionary<NSString *, NSData *> *transforms = [self frameDataHoldsSignature:signature]
		? [self transformsForStep:stepIndex]
		: [_others transformsForStep:stepIndex signature:signature];
	[_lock unlock];
	return transforms;
}

/*! @abstract Stores the transforms of one simulation at a step index, in the frame data when it holds that simulation. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms
			  forStep:(NSInteger)stepIndex
			signature:(NSString *)signature
{
	[_lock lock];
	if ([self frameDataHoldsSignature:signature]) {
		[self setTransforms:transforms forStep:stepIndex];
	} else {
		[_others setTransforms:transforms forStep:stepIndex signature:signature];
	}
	[_lock unlock];
}

- (void)keepLastSimulation
{
	[_lock lock];
	NSString *signature = NARC_RETAIN_AUTORELEASE(_lastSignature);
	if (signature != nil && ![self frameDataHoldsSignature:signature]) {
		[self removeRecords];
		[_frameData setObject:signature forKey:FxGripPhysicsStoreSignatureKey];
		FxGripPhysicsSteps *steps = [_others removeStepsForSignature:signature];
		for (NSNumber *step in steps) {
			[self setTransforms:steps[step] forStep:step.integerValue];
		}
	}
	[_lock unlock];
}

@end
