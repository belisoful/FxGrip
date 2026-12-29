/*!
	@file       FxGripSceneKitPhysicsBackend.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripSceneKitPhysicsBackend
	@abstract   A space backend that advances SceneKit physics deterministically by fixed-step catch-up.
	@discussion Introduced in FxGrip 0.1.0. This file declares the physics backend, its fixed-step
	            parameters, and the simulation-mode enum that selects catch-up recompute or a memoized
	            session cache.
*/

#ifndef FxGripSceneKitPhysicsBackend_h
#define FxGripSceneKitPhysicsBackend_h

#import <FxGrip/FxGripSceneKitMetalBackend.h>
#import <FxGrip/FxGripPhysicsSimulationStore.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class      FxGripSceneKitPhysicsBackend
	@abstract   An `FxGripSceneKitMetalBackend` that advances SceneKit physics deterministically by
				fixed-step catch-up.
	@discussion Introduced in FxGrip 0.1.0. The host renders frames out of order and re-renders them,
				so a stateful simulation cannot step once per render. This backend instead simulates
				from `simulationStartTime` to the render time in fixed `timeStep` increments on the
				per-render scene's own physics world, so a given frame reproduces the same result in
				any order, with no stored state.

	The cost is one `updateAtTime:` call per step, so the whole simulation reruns for each
	frame unless `simulationMode` is the session cache. `SCNParticleSystem` has no seed; an
	`FxGripParticleSystem` in the scene repeats.

	The session cache stores the pose of each named body. A scene with particle systems, or
	with a dynamic body whose name is missing or shared, simulates for every frame in either
	mode. With the cache on, a frame shows the bodies at the step nearest its time.
	Without it, SceneKit moves them on to the time itself.

	A scene can state the start and the signature of its own simulation, see
	`SCNScene (FxGripSimulation)`. Those travel with the frame, so concurrent renders with
	different settings stay apart.
*/
@interface FxGripSceneKitPhysicsBackend : FxGripSceneKitMetalBackend

/*! The time, in seconds, the simulation starts from. Defaults to 0. A scene's
	`fxg_simulationStartTime` goes first. */
@property (nonatomic, assign) CFTimeInterval simulationStartTime;

/*! The fixed physics step, in seconds. Defaults to 1/60. A smaller step is more accurate and more
	costly; a fixed value keeps the result reproducible. Changing it clears the cache. */
@property (nonatomic, assign) CFTimeInterval timeStep;

/*! How simulated state is supplied. Defaults to `FxGripPhysicsSimulationModeRecompute`. */
@property (nonatomic, assign) FxGripPhysicsSimulationMode simulationMode;

/*! The store the session cache uses. Defaults to an in-memory `FxGripPhysicsMemoryStore`; the
	physics-bake extension swaps in an `FxGripFrameData`-backed store so the bake persists with the
	document. */
@property (nonatomic, strong) id<FxGripPhysicsSimulationStore> simulationStore;

/*! The count of physics steps taken, for tests and diagnostics. A cache hit adds none. */
@property (nonatomic, readonly) NSUInteger totalSimulationSteps;

/*!
	@method     resetSimulationCache
	@abstract   Clears the memoized trajectory.
	@discussion The session cache is keyed by step index and assumes a stable scene. A subclass or
				plugin calls this when the bodies, their initial conditions, or the world change, so a
				stale pose is not replayed. A scene with an `fxg_simulationSignature` needs no call:
				its steps are kept under the signature.
*/
- (void)resetSimulationCache;

@end

/*!
	@abstract	What a scene states about its own simulation.
	@discussion	Introduced in FxGrip 0.1.0. `FxGripSceneKitEffect` sets both from the effect's
				`simulationStartsAtInput`, `simulationPreroll` and `simulationSignatureFromCoder:layerSize:`.
*/
@interface SCNScene (FxGripSimulation)

/*! The time, in seconds, this scene's simulation starts from. Nil takes the backend's `simulationStartTime`.
	The session cache counts steps from here. */
@property (nonatomic, copy, nullable) NSNumber *fxg_simulationStartTime;

/*! A string that changes with every setting the simulation depends on. The session cache keeps each
	signature's steps apart. Nil shares the steps of every scene without one. */
@property (nonatomic, copy, nullable) NSString *fxg_simulationSignature;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripSceneKitPhysicsBackend_h */
