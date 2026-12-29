/*!
	@file       FxGripParticleEmitter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripParticleEmitter
	@abstract   Implements the seeded birth places on an emitter shape.
	@discussion Introduced in FxGrip 0.1.0. Each triangle has a weight: its area for a birth on the
	            surface, and the volume of the pyramid from the shape's center for a birth in the
	            volume. That fills a convex shape evenly.
*/

#import "FxGripParticleEmitter.h"
#import "FxGripParticleRand.h"
#import "FxGrip_ARC.h"

typedef struct {
	simd_float3 corners[3];
	simd_float3 normals[3];
} FxGripEmitterTriangle;

static float FxGripUnitRand(uint32_t particle, uint32_t seed, uint32_t channel)
{
	return 0.5f + 0.5f * FxGripParticleRand(particle, seed, channel);
}

@implementation FxGripParticleEmitter
{
	SCNParticleBirthLocation _location;
	NSData *_triangles;     // FxGripEmitterTriangle
	NSData *_weights;       // running sums, float
	simd_float3 _center;
}

/*! Reads a vector of a float source; zero for any other. */
static simd_float3 FxGripSourceVector(SCNGeometrySource *source, NSInteger index)
{
	simd_float3 vector = { 0.0f, 0.0f, 0.0f };
	if (source == nil || !source.floatComponents || source.bytesPerComponent != sizeof(float) || index >= source.vectorCount) {
		return vector;
	}
	const NSUInteger offset = source.dataOffset + index * source.dataStride;
	const NSUInteger length = MIN(source.componentsPerVector, 3) * sizeof(float);
	if (offset + length <= source.data.length) {
		memcpy(&vector, (const uint8_t *)source.data.bytes + offset, length);
	}
	return vector;
}

- (nullable instancetype)initWithShape:(SCNGeometry *)shape location:(SCNParticleBirthLocation)location
{
	self = [super init];
	if (self == nil) {
		return nil;
	}
	_shape = NARC_RETAIN(shape);
	_location = location;

	// A box or a sphere gives the triangles of its default size until its own size is through the transaction.
	[SCNTransaction flush];
	SCNGeometrySource *positions = [shape geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
	SCNGeometrySource *normals = [shape geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
	NSMutableData *triangles = [NSMutableData data];
	simd_float3 low = INFINITY, high = -INFINITY;
	for (SCNGeometryElement *element in shape.geometryElements) {
		const BOOL strip = element.primitiveType == SCNGeometryPrimitiveTypeTriangleStrip;
		if ((element.primitiveType != SCNGeometryPrimitiveTypeTriangles && !strip) || element.bytesPerIndex > (NSInteger)sizeof(uint32_t)) {
			continue;
		}
		const NSInteger width = element.bytesPerIndex, available = width > 0 ? element.data.length / width : 0;
		for (NSInteger primitive = 0; primitive < element.primitiveCount; primitive++) {
			FxGripEmitterTriangle triangle;
			const NSInteger first = strip ? primitive : primitive * 3;
			if (first + 3 > available) {
				break;
			}
			for (NSInteger corner = 0; corner < 3; corner++) {
				uint32_t index = 0;
				memcpy(&index, (const uint8_t *)element.data.bytes + (first + corner) * width, width);
				triangle.corners[corner] = FxGripSourceVector(positions, index);
				triangle.normals[corner] = FxGripSourceVector(normals, index);
				low = simd_min(low, triangle.corners[corner]);
				high = simd_max(high, triangle.corners[corner]);
			}
			[triangles appendBytes:&triangle length:sizeof(triangle)];
		}
	}

	const NSUInteger count = triangles.length / sizeof(FxGripEmitterTriangle);
	if (count == 0) {
		NARC_RELEASE_RAW(self);
		return nil;
	}
	_center = 0.5f * (low + high);

	NSMutableData *weights = [NSMutableData dataWithLength:count * sizeof(float)];
	if (![self fillWeights:weights ofTriangles:triangles byVolume:_location == SCNParticleBirthLocationVolume]) {
		// A flat shape has no volume.
		_location = SCNParticleBirthLocationSurface;
		[self fillWeights:weights ofTriangles:triangles byVolume:NO];
	}
	_triangles = [triangles copy];
	_weights = [weights copy];
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_shape);
	NARC_RELEASE(_triangles);
	NARC_RELEASE(_weights);
	SUPER_DEALLOC();
}

/*! Fills the running sums; NO when every triangle weighs nothing next to the shape's size. */
- (BOOL)fillWeights:(NSMutableData *)weights ofTriangles:(NSData *)triangles byVolume:(BOOL)byVolume
{
	const FxGripEmitterTriangle *triangle = triangles.bytes;
	float *weight = weights.mutableBytes;
	const NSUInteger count = weights.length / sizeof(float);
	double sum = 0.0, area = 0.0;
	for (NSUInteger i = 0; i < count; i++) {
		const simd_float3 normal = simd_cross(triangle[i].corners[1] - triangle[i].corners[0], triangle[i].corners[2] - triangle[i].corners[0]);
		area += simd_length(normal);
		sum += byVolume ? fabsf(simd_dot(normal, triangle[i].corners[0] - _center)) : simd_length(normal);
		weight[i] = (float)sum;
	}
	return byVolume ? sum > 1.0e-5 * pow(area, 1.5) : sum > 0.0;
}

- (void)getPoint:(simd_float3 *)point normal:(simd_float3 *)normal forParticle:(uint32_t)particle seed:(uint32_t)seed
{
	const FxGripEmitterTriangle *triangles = _triangles.bytes;
	const float *weights = _weights.bytes;
	const NSUInteger count = _weights.length / sizeof(float);
	const float pick = FxGripUnitRand(particle, seed, 13);
	const float a = FxGripUnitRand(particle, seed, 14), b = FxGripUnitRand(particle, seed, 15);

	if (_location == SCNParticleBirthLocationVertex) {
		const NSUInteger corner = MIN((NSUInteger)(pick * count * 3), count * 3 - 1);
		*point = triangles[corner / 3].corners[corner % 3];
		*normal = triangles[corner / 3].normals[corner % 3];
		return;
	}

	const float target = pick * weights[count - 1];
	NSUInteger low = 0, high = count - 1;
	while (low < high) {
		const NSUInteger middle = (low + high) / 2;
		if (weights[middle] < target) {
			low = middle + 1;
		} else {
			high = middle;
		}
	}

	const float root = sqrtf(a);
	const simd_float3 share = { 1.0f - root, root * (1.0f - b), root * b };
	const FxGripEmitterTriangle *triangle = &triangles[low];
	*point = share.x * triangle->corners[0] + share.y * triangle->corners[1] + share.z * triangle->corners[2];
	*normal = share.x * triangle->normals[0] + share.y * triangle->normals[1] + share.z * triangle->normals[2];
	if (_location == SCNParticleBirthLocationVolume) {
		*point = _center + cbrtf(FxGripUnitRand(particle, seed, 16)) * (*point - _center);
	}
}

@end
