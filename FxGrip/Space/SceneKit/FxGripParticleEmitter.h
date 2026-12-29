/*!
	@file       FxGripParticleEmitter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripParticleEmitter
	@abstract   Seeded birth places on an emitter shape, and the seam that gives a system its emitter.
	@discussion Introduced in FxGrip 0.1.0. A project header. SceneKit picks a particle's place in an
	            emitter shape and its random direction from a generator without a seed. This file
	            declares the seeded choice that replaces both.
*/

#ifndef FxGripParticleEmitter_h
#define FxGripParticleEmitter_h

#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "FxGripParticleSystem.h"

NS_ASSUME_NONNULL_BEGIN

/*! The triangles of an emitter shape, with seeded points on, in, or at the vertices of them. */
@interface FxGripParticleEmitter : NSObject

/*! The shape the triangles were read from. */
@property (nonatomic, readonly, strong) SCNGeometry *shape;

/*! Reads the triangles of a shape; nil when it has none. */
- (nullable instancetype)initWithShape:(SCNGeometry *)shape location:(SCNParticleBirthLocation)location;

/*! The birth place of a particle and the surface normal there, in the shape's space. */
- (void)getPoint:(simd_float3 *)point normal:(simd_float3 *)normal forParticle:(uint32_t)particle seed:(uint32_t)seed;

@end

/*! What the physics backend tells a system before each step. */
@interface FxGripParticleSystem (FxGripEmission)

/*!
	@method     prepareForStep:emitterTransform:
	@abstract   Gives the system the length of the coming step and the place of its emitter.
	@discussion Introduced in FxGrip 0.1.0. A system that has been told neither leaves the birth place and
				the random direction to SceneKit.
*/
- (void)prepareForStep:(CFTimeInterval)timeStep emitterTransform:(simd_float4x4)transform;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripParticleEmitter_h */
