/*!
	@file       FxGripPhysicsBake.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPhysicsBake
	@abstract   The extension that owns the frames of a deterministic physics simulation.
	@discussion Introduced in FxGrip 0.1.0. This file declares the custom-parameter extension that stores
	            per-frame body transforms and the effect-side category that loads and reads it. The
	            bake backs the physics backend's simulation store, so the simulation fills lazily as
	            frames render.
*/

#ifndef FxGripPhysicsBake_h
#define FxGripPhysicsBake_h

#import <FxGrip/FxGripCustomExtension.h>
#import <FxGrip/FxGripFrameData.h>
#import <FxGrip/FxGripTileableEffect.h>

/*!
	@class      FxGripPhysicsBake
	@abstract   The extension that owns a physics simulation's per-frame body transforms.
	@discussion Introduced in FxGrip 0.1.0. Registers the hidden Physics Bake custom parameter
				(`kFxParameterId_PhysicsBake`) whose value is an `FxGripFrameData`, loads it from the
				document when the effect is added, and hands an `FxGripFrameData`-backed store to the
				effect's `installPhysicsSimulationStore:`. The catch-up simulation then fills the
				store lazily as frames render. The framework does not write the parameter: an effect
				that keeps its bake with the document writes physicsBakeData. The records are small
				(a body transform per dynamic body per frame), so they stay inline in the parameter
				with no media-folder spill.

	The host does not announce a save, so the frames reach the project when the effect calls
	`savePhysicsBake`: from a push button, or when an analysis ends.

	The extension names no render engine. Each 3D Space engine implements
	`installPhysicsSimulationStore:` for its own backend, so the same bake serves the
	SceneKit engine and the RealityKit one. An engine whose backend does not simulate
	refuses the store, which leaves the bake inert.

	A space effect opts in with `physicsBakeEnabled`. Without it, a physics backend uses its
	default in-memory session cache.
*/
@interface FxGripPhysicsBake : FxGripCustomExtension

/*! The per-frame bake store; created on demand, never nil once accessed. */
@property (readonly, nonatomic, nonnull) FxGripFrameData *frameData;

/*! Writes the simulation used last to the parameter; NO when the host refuses the write. */
- (BOOL)save;

@end


/*!
	@abstract	The effect-side accessors that read and create the physics-bake extension.
	@discussion	Introduced in FxGrip 0.1.0. The accessors resolve the loaded extension and its frame data;
				a space effect creates the extension in loadExtensions.
*/
@interface FxGripTileableEffect (PhysicsBake)

/*! The frame data of the loaded FxGripPhysicsBake extension; nil when it is not loaded. */
@property (readonly, nullable, nonatomic) FxGripFrameData *physicsBakeData;

/*! YES when the FxGripPhysicsBake extension is loaded. */
@property (readonly, nonatomic) BOOL hasPhysicsBake;

/*!
	@method		savePhysicsBake
	@abstract	Writes the simulated frames to the hidden parameter, which the project saves.
	@return		YES when the host takes the value; NO without the extension or when the host refuses.
	@discussion	Introduced in FxGrip 0.1.0. Call it where a parameter can be written: in
				parameterClicked: for a push button, in parameterChanged:, or at the end of an analysis.
				Inside a custom view, open an out-of-band context first. The parameter gets the steps
				simulated so far. With a simulation signature it gets those of the signature used last,
				in place of the ones it held. The write is one undoable change. */
- (BOOL)savePhysicsBake;

/*!
	@method		newPhysicsBakeExtension
	@abstract	Creates the physics-bake extension instance for loadExtensions to install.
	@return		A new extension instance.
	@discussion	Introduced in FxGrip 0.1.0. A subclass overrides this to supply a custom subclass. */
- (nonnull FxGripPhysicsBake *)newPhysicsBakeExtension;

@end

#endif /* FxGripPhysicsBake_h */
