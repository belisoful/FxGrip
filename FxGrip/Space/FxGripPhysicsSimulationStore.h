/*!
	@file       FxGripPhysicsSimulationStore.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPhysicsSimulationStore
	@abstract   The per-step store seam for the deterministic physics simulation, with two backings.
	@discussion Introduced in FxGrip 0.1.0. This file declares the store protocol the physics backend
	            memoizes steps into, and two implementations: an in-memory session cache and an
	            FxGripFrameData-backed store that persists the bake with the document.
*/

#ifndef FxGripPhysicsSimulationStore_h
#define FxGripPhysicsSimulationStore_h

#import <Foundation/Foundation.h>

@class FxGripFrameData;

NS_ASSUME_NONNULL_BEGIN

/*! How the physics backend supplies each frame's simulated state. */
typedef NS_ENUM(NSInteger, FxGripPhysicsSimulationMode) {
	/*! Catch-up simulate from the start to the frame on every render. Deterministic, no storage. */
	FxGripPhysicsSimulationModeRecompute = 0,
	/*! Memoize each simulated step's body transforms and replay them on a later render of the same
		or an earlier step, so the simulation runs once per step for the session. */
	FxGripPhysicsSimulationModeSessionCache = 1,
};

/*!
	@protocol   FxGripPhysicsSimulationStore
	@abstract   A per-step store of physics-body transforms for the deterministic simulation.
	@discussion Introduced in FxGrip 0.1.0. The physics backend memoizes each simulated step's body
				transforms here, keyed by step index, and replays them instead of re-simulating. One
				record is a map of body node name to the 16-float `simd_float4x4` transform packed as
				`NSData`. The seam lets the same backend cache to memory for a session or to an
				`FxGripFrameData` that persists with the document.

	A signature captures the simulation's identity (bodies, gravity, time step, initial
	conditions). `invalidateIfSignatureChanged:` clears the store when it differs, so a
	changed scene never replays a stale pose.

	A store that also implements the two optional methods holds several simulations at once,
	each under its signature. The backend uses them for a frame that states a signature, so
	two renders with different settings keep their steps. For a store without them, the
	backend calls `invalidateIfSignatureChanged:`.
*/
@protocol FxGripPhysicsSimulationStore <NSObject>

/*! The stored body transforms at a step index, or nil on a miss. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex;

/*! Stores the body transforms at a step index. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms forStep:(NSInteger)stepIndex;

/*! Removes every stored step. */
- (void)invalidate;

/*! Clears the store when `signature` differs from the stored one, then records `signature`. */
- (void)invalidateIfSignatureChanged:(NSString *)signature;

@optional

/*! The body transforms at a step index of the simulation with a signature, or nil on a miss. */
- (nullable NSDictionary<NSString *, NSData *> *)transformsForStep:(NSInteger)stepIndex signature:(NSString *)signature;

/*! Stores the body transforms at a step index of the simulation with a signature. */
- (void)setTransforms:(NSDictionary<NSString *, NSData *> *)transforms
			  forStep:(NSInteger)stepIndex
			signature:(NSString *)signature;

@end

/*! A thread-safe in-memory store: the session cache that does not persist. It keeps the four simulations
	used last, besides the steps stored without a signature. */
@interface FxGripPhysicsMemoryStore : NSObject <FxGripPhysicsSimulationStore>
@end

/*! A store backed by an `FxGripFrameData`, so the bake persists with the host document. */
@interface FxGripPhysicsFrameDataStore : NSObject <FxGripPhysicsSimulationStore>
/*! A store that reads and writes steps through `frameData`. */
- (instancetype)initWithFrameData:(FxGripFrameData *)frameData;
/*! The backing frame data the store persists steps into. */
@property (nonatomic, readonly, strong) FxGripFrameData *frameData;

/*!
	@method     keepLastSimulation
	@abstract   Moves the simulation used last into the frame data, in place of the one there.
	@discussion Introduced in FxGrip 0.1.0. The frame data holds one simulation. The steps of a frame that
				states another signature stay in memory, so trying a setting does not change what the
				project holds. `savePhysicsBake` on the effect calls this before it writes the
				parameter. Steps stored without a signature are in the frame data already, and the call
				leaves them there when no signature was used.
*/
- (void)keepLastSimulation;
@end

NS_ASSUME_NONNULL_END

#endif /* FxGripPhysicsSimulationStore_h */
