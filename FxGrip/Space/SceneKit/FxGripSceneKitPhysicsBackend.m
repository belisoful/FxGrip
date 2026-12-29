/*!
	@file       FxGripSceneKitPhysicsBackend.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripSceneKitPhysicsBackend
	@abstract   Implements the fixed-step catch-up physics backend.
	@discussion Introduced in FxGrip 0.1.0. The simulation hook grid-aligns the render time to a step
	            index and simulates from the start to that index in fixed increments on the per-render
	            scene's physics world. In session-cache mode it replays a memoized step when present and
	            captures each computed step's body transforms otherwise. Changing the time step or start
	            time clears the cache.
*/

#import "FxGripSceneKitPhysicsBackend.h"
#import "FxGripParticleEmitter.h"
#import "FxGrip_ARC.h"
#import <objc/runtime.h>

static const CFTimeInterval FxGripDefaultPhysicsTimeStep = 1.0 / 60.0;

/*! The baseline of a simulation that starts at zero. SceneKit takes an update at zero as no baseline. */
static const CFTimeInterval FxGripPhysicsZeroBaseline = -1.0e-9;

/*! The step of the baseline update. SceneKit takes one whole step in it, also in a world with a speed of zero. */
static const CFTimeInterval FxGripPhysicsBaselineStep = 1.0e-9;

@implementation SCNScene (FxGripSimulation)

- (nullable NSNumber *)fxg_simulationStartTime
{
	return objc_getAssociatedObject(self, @selector(fxg_simulationStartTime));
}

- (void)setFxg_simulationStartTime:(nullable NSNumber *)startTime
{
	objc_setAssociatedObject(self, @selector(fxg_simulationStartTime), startTime, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

- (nullable NSString *)fxg_simulationSignature
{
	return objc_getAssociatedObject(self, @selector(fxg_simulationSignature));
}

- (void)setFxg_simulationSignature:(nullable NSString *)signature
{
	objc_setAssociatedObject(self, @selector(fxg_simulationSignature), signature, OBJC_ASSOCIATION_COPY_NONATOMIC);
}

@end

/*!
	@abstract	An FxGripSceneKitMetalBackend that advances SceneKit physics deterministically.
	@discussion	Introduced in FxGrip 0.1.0. A step counter, guarded by a lock, records the physics steps
				taken for tests and diagnostics.
*/
@implementation FxGripSceneKitPhysicsBackend
{
	NSLock *_counterLock;
	NSUInteger _totalSimulationSteps;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_simulationStartTime = 0.0;
		_timeStep = FxGripDefaultPhysicsTimeStep;
		_simulationMode = FxGripPhysicsSimulationModeRecompute;
		_counterLock = [[NSLock alloc] init];
		_simulationStore = [[FxGripPhysicsMemoryStore alloc] init];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_counterLock);
	NARC_RELEASE(_simulationStore);
	SUPER_DEALLOC();
}

- (NSString *)backendIdentifier
{
	return @"scenekit-metal-physics";
}

#pragma mark Cache invalidation

/*! @abstract Sets the fixed physics step and clears the cache when the value changes. */
- (void)setTimeStep:(CFTimeInterval)timeStep
{
	if (_timeStep != timeStep) {
		_timeStep = timeStep;
		[self resetSimulationCache];
	}
}

/*! @abstract Sets the simulation start time and clears the cache when the value changes. */
- (void)setSimulationStartTime:(CFTimeInterval)simulationStartTime
{
	if (_simulationStartTime != simulationStartTime) {
		_simulationStartTime = simulationStartTime;
		[self resetSimulationCache];
	}
}

/*! @abstract Sets the simulation store, substituting a new memory store when passed nil. */
- (void)setSimulationStore:(id<FxGripPhysicsSimulationStore>)simulationStore
{
	if (_simulationStore != simulationStore) {
		NARC_RELEASE(_simulationStore);
		_simulationStore = NARC_RETAIN(simulationStore ?: [[FxGripPhysicsMemoryStore alloc] init]);
	}
}

/*! @abstract Clears the memoized trajectory by invalidating the simulation store. */
- (void)resetSimulationCache
{
	[_simulationStore invalidate];
}

- (NSUInteger)totalSimulationSteps
{
	[_counterLock lock];
	NSUInteger count = _totalSimulationSteps;
	[_counterLock unlock];
	return count;
}

- (void)countOneStep
{
	[_counterLock lock];
	_totalSimulationSteps += 1;
	[_counterLock unlock];
}

#pragma mark Capture and replay

/*! @abstract Reads each named physics body's presentation transform into a name-to-NSData map. */
- (NSDictionary<NSString *, NSData *> *)captureTransformsFromScene:(SCNScene *)scene
{
	NSMutableDictionary<NSString *, NSData *> *transforms = [NSMutableDictionary dictionary];
	[scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
		if (node.physicsBody != nil && node.name.length > 0) {
			simd_float4x4 matrix = node.presentationNode.simdTransform;
			transforms[node.name] = [NSData dataWithBytes:&matrix length:sizeof(matrix)];
		}
	}];
	return transforms;
}

/*! @abstract Writes stored transforms back onto the matching named physics bodies in the scene. */
- (void)applyTransforms:(NSDictionary<NSString *, NSData *> *)transforms toScene:(SCNScene *)scene
{
	[scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
		if (node.physicsBody == nil || node.name.length == 0) {
			return;
		}
		NSData *stored = transforms[node.name];
		if (stored.length == sizeof(simd_float4x4)) {
			simd_float4x4 matrix;
			[stored getBytes:&matrix length:sizeof(matrix)];
			node.simdTransform = matrix;
		}
	}];
}

/*! @abstract The dynamic bodies of a scene, each with its node's name, or nil when a name is missing or used twice. */
- (nullable NSDictionary<NSString *, SCNPhysicsBody *> *)namedDynamicBodiesInScene:(SCNScene *)scene
{
	NSMutableDictionary<NSString *, SCNPhysicsBody *> *bodies = [NSMutableDictionary dictionary];
	__block BOOL named = YES;
	[scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
		if (node.physicsBody.type != SCNPhysicsBodyTypeDynamic || node.physicsBody == nil) {
			return;
		}
		if (node.name.length == 0 || bodies[node.name] != nil) {
			named = NO;
			*stop = YES;
			return;
		}
		bodies[node.name] = node.physicsBody;
	}];
	return named ? bodies : nil;
}

#pragma mark The step store

- (nullable NSDictionary<NSString *, NSData *> *)storedTransformsForStep:(NSInteger)stepIndex signature:(nullable NSString *)signature
{
	id<FxGripPhysicsSimulationStore> store = self.simulationStore;
	if (signature != nil && [store respondsToSelector:@selector(transformsForStep:signature:)]) {
		return [store transformsForStep:stepIndex signature:signature];
	}
	if (signature != nil) {
		[store invalidateIfSignatureChanged:signature];
	}
	return [store transformsForStep:stepIndex];
}

- (void)storeTransformsOfScene:(SCNScene *)scene forStep:(NSInteger)stepIndex signature:(nullable NSString *)signature
{
	id<FxGripPhysicsSimulationStore> store = self.simulationStore;
	NSDictionary<NSString *, NSData *> *transforms = [self captureTransformsFromScene:scene];
	if (signature != nil && [store respondsToSelector:@selector(setTransforms:forStep:signature:)]) {
		[store setTransforms:transforms forStep:stepIndex signature:signature];
	} else {
		[store setTransforms:transforms forStep:stepIndex];
	}
}

#pragma mark Simulation

/*!
	@method		renderScene:pointOfView:toTexture:atTime:error:
	@abstract	Draws the scene and gives its physics world back the speed and body types the draw changed.
	@discussion	Introduced in FxGrip 0.1.0. A frame whose steps are stored is drawn with the world at rest,
				see advanceSimulationForScene:renderer:toTime:. */
- (BOOL)renderScene:(SCNScene *)scene
		pointOfView:(nullable SCNNode *)pointOfView
		  toTexture:(id<MTLTexture>)texture
			 atTime:(CFTimeInterval)seconds
			  error:(NSError * _Nullable *)outError
{
	if (scene == nil || self.simulationMode != FxGripPhysicsSimulationModeSessionCache) {
		return [super renderScene:scene pointOfView:pointOfView toTexture:texture atTime:seconds error:outError];
	}
	const CGFloat speed = scene.physicsWorld.speed;
	NSArray<SCNPhysicsBody *> *bodies = [self namedDynamicBodiesInScene:scene].allValues;
	const BOOL rendered = [super renderScene:scene pointOfView:pointOfView toTexture:texture atTime:seconds error:outError];
	scene.physicsWorld.speed = speed;
	for (SCNPhysicsBody *body in bodies) {
		if (body.type != SCNPhysicsBodyTypeDynamic) {
			body.type = SCNPhysicsBodyTypeDynamic;
		}
	}
	return rendered;
}

/*!
	@method		advanceSimulationForScene:renderer:toTime:
	@abstract	Advances the scene's physics to the step nearest `seconds` by fixed-step catch-up.
	@discussion	Introduced in FxGrip 0.1.0. The target time grid-aligns to a step index. In session-cache
				mode a cached step replays without simulating. Otherwise the world simulates from the
				start, one updateAtTime: per step, particle systems reset first, and each step's
				transforms are captured when caching.

	The draw that follows would advance the world by the rest of the time to `seconds`. In
	session-cache mode the world stands still for it, so a simulated frame and a replayed one
	show the same step.

	A scene with particle systems, or with a dynamic body whose name is missing or not its
	own, simulates every time, because the store has no state for either. */
- (void)advanceSimulationForScene:(SCNScene *)scene
						renderer:(SCNRenderer *)renderer
						  toTime:(CFTimeInterval)seconds
{
	const CFTimeInterval step = self.timeStep > 0.0 ? self.timeStep : FxGripDefaultPhysicsTimeStep;
	NSNumber *sceneStart = scene.fxg_simulationStartTime;
	const CFTimeInterval start = sceneStart != nil ? sceneStart.doubleValue : self.simulationStartTime;

	// Grid-align the target so a rendered pose matches its cached step exactly.
	const NSInteger stepIndex = (NSInteger)lround(MAX(0.0, seconds - start) / step);

	NSMutableArray<SCNNode *> *emitters = [NSMutableArray array];
	[scene.rootNode enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
		if (node.particleSystems.count > 0) {
			[emitters addObject:node];
		}
	}];

	NSDictionary<NSString *, SCNPhysicsBody *> *bodies = nil;
	if (self.simulationMode == FxGripPhysicsSimulationModeSessionCache && emitters.count == 0) {
		bodies = [self namedDynamicBodiesInScene:scene];
	}
	const BOOL caching = bodies != nil;
	NSString *signature = scene.fxg_simulationSignature;
	if (signature != nil) {
		signature = [signature stringByAppendingFormat:@" %a", step];
	}

	if (caching) {
		NSDictionary<NSString *, NSData *> *cached = [self storedTransformsForStep:stepIndex signature:signature];
		if (cached != nil && [[NSSet setWithArray:bodies.allKeys] isSubsetOfSet:[NSSet setWithArray:cached.allKeys]]) {
			for (SCNPhysicsBody *body in bodies.allValues) {
				body.type = SCNPhysicsBodyTypeKinematic;
			}
			[self applyTransforms:cached toScene:scene];
			scene.physicsWorld.speed = 0.0;
			// The draw reads the presentation tree, which has the poses once the transaction is through.
			[SCNTransaction flush];
			return;
		}
	}

	// Reset particle systems so the catch-up re-emits from the start rather than continuing a
	// previous render's state.
	for (SCNNode *node in emitters) {
		for (SCNParticleSystem *system in node.particleSystems) {
			[system reset];
		}
	}

	// The first call establishes the baseline; each later call advances the world by one step. A pooled renderer
	// remembers the time of its last scene. The world stands still for the baseline, or SceneKit would fill the
	// time between the two with baseline steps.
	const CGFloat speed = scene.physicsWorld.speed;
	scene.physicsWorld.timeStep = FxGripPhysicsBaselineStep;
	scene.physicsWorld.speed = 0.0;
	[SCNTransaction flush];
	CFTimeInterval time = start;
	for (NSInteger k = 0; k <= stepIndex; k++) {
		[self prepareEmitters:emitters forStep:step];
		[renderer updateAtTime:k == 0 && start == 0.0 ? FxGripPhysicsZeroBaseline : time];
		[self countOneStep];
		if (caching) {
			[self storeTransformsOfScene:scene forStep:k signature:signature];
		}
		if (k == 0) {
			scene.physicsWorld.timeStep = step;
			scene.physicsWorld.speed = speed;
			[SCNTransaction flush];
		}
		time += step;
	}

	if (caching) {
		scene.physicsWorld.speed = 0.0;
	}
}

/*! @abstract Tells each deterministic particle system where its emitter is before a step. */
- (void)prepareEmitters:(NSArray<SCNNode *> *)emitters forStep:(CFTimeInterval)step
{
	for (SCNNode *node in emitters) {
		for (SCNParticleSystem *system in node.particleSystems) {
			if ([system isKindOfClass:FxGripParticleSystem.class]) {
				[(FxGripParticleSystem *)system prepareForStep:step emitterTransform:node.presentationNode.simdWorldTransform];
			}
		}
	}
}

@end
