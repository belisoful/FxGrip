/*!
	@file       FxGripPathGeometry.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPathGeometry
	@abstract   Implements FxVertex-to-cubic-Bezier conversion and cubic evaluation.
	@discussion Introduced in FxGrip 0.1.0. Each segment takes its shape from its start vertex's outgoing
	            side and its end vertex's incoming side, so mixed interpolation styles compose. The
	            closed case wraps the last segment back to the first vertex.
*/

#import "FxGripPathGeometry.h"
#import <simd/simd.h>

static CGPoint FxGripPathAdd(CGPoint a, CGPoint b)
{
	return CGPointMake(a.x + b.x, a.y + b.y);
}

static CGPoint FxGripPathSub(CGPoint a, CGPoint b)
{
	return CGPointMake(a.x - b.x, a.y - b.y);
}

static CGPoint FxGripPathScale(CGPoint a, double s)
{
	return CGPointMake(a.x * s, a.y * s);
}

NSUInteger FxGripPathSegmentCount(NSUInteger vertexCount, BOOL closed)
{
	if (vertexCount < 2) {
		return 0;
	}
	return closed ? vertexCount : vertexCount - 1;
}

/*! The outgoing and incoming control vectors (relative to location) for one vertex. */
static void FxGripPathVertexControls(const FxVertex *vertices,
									 NSUInteger count,
									 BOOL closed,
									 NSUInteger index,
									 CGPoint *outControl,
									 CGPoint *inControl)
{
	FxVertex vertex = vertices[index];
	switch (vertex.interpStyle) {
		case kFxPathStyle_Linear:
		case kFxPathStyle_Rectangle:
			*outControl = CGPointZero;
			*inControl = CGPointZero;
			break;
		case kFxPathStyle_XSpline: {
			CGPoint previous, next;
			if (closed) {
				previous = vertices[(index + count - 1) % count].location;
				next = vertices[(index + 1) % count].location;
			} else {
				previous = (index > 0) ? vertices[index - 1].location : vertex.location;
				next = (index + 1 < count) ? vertices[index + 1].location : vertex.location;
			}
			// Catmull-Rom tangent (a sixth of the neighbor span), tension scaled by the weight.
			CGPoint tangent = FxGripPathScale(FxGripPathSub(next, previous),
											  (1.0 / 6.0) * (1.0 + vertex.xSplineWeight));
			*outControl = tangent;
			*inControl = FxGripPathScale(tangent, -1.0);
			break;
		}
		case kFxPathStyle_Bezier:
		case kFxPathStyle_SuperEllipse:
		default:
			*outControl = vertex.outTangent;
			*inControl = vertex.inTangent;
			break;
	}
}

/*! @abstract Builds cubic segments from a vertex list, resolving each vertex's control vectors. */
NSUInteger FxGripPathCubicSegments(const FxVertex *vertices,
								   NSUInteger count,
								   BOOL closed,
								   FxGripCubicSegment *segments,
								   NSUInteger capacity)
{
	if (vertices == NULL || segments == NULL) {
		return 0;
	}
	NSUInteger segmentCount = FxGripPathSegmentCount(count, closed);
	NSUInteger written = MIN(segmentCount, capacity);
	for (NSUInteger index = 0; index < written; index++) {
		NSUInteger startIndex = index;
		NSUInteger endIndex = (index + 1) % count;
		CGPoint startOut = CGPointZero, startIn = CGPointZero;
		CGPoint endOut = CGPointZero, endIn = CGPointZero;
		FxGripPathVertexControls(vertices, count, closed, startIndex, &startOut, &startIn);
		FxGripPathVertexControls(vertices, count, closed, endIndex, &endOut, &endIn);
		FxGripCubicSegment segment;
		segment.p0 = vertices[startIndex].location;
		segment.p3 = vertices[endIndex].location;
		segment.c1 = FxGripPathAdd(vertices[startIndex].location, startOut);
		segment.c2 = FxGripPathAdd(vertices[endIndex].location, endIn);
		segments[index] = segment;
	}
	return written;
}

/*! @abstract Evaluates one cubic segment at parameter t in [0, 1]. */
CGPoint FxGripCubicSegmentPoint(FxGripCubicSegment segment, double t)
{
	double u = 1.0 - t;
	double b0 = u * u * u;
	double b1 = 3.0 * u * u * t;
	double b2 = 3.0 * u * t * t;
	double b3 = t * t * t;
	return CGPointMake(b0 * segment.p0.x + b1 * segment.c1.x + b2 * segment.c2.x + b3 * segment.p3.x,
					   b0 * segment.p0.y + b1 * segment.c1.y + b2 * segment.c2.y + b3 * segment.p3.y);
}

static int FxGripPathCompareCrossings(const void *left, const void *right)
{
	const double a = *(const double *)left, b = *(const double *)right;
	return a < b ? -1 : (a > b ? 1 : 0);
}

/*! @abstract Fills one row: the crossings tell the inside, and the edges in reach the distance. */
static void FxGripPathFillCoverageRow(const simd_double2 *outline, NSUInteger count, simd_double2 reach,
									  NSInteger left, double y, NSUInteger width, float *row)
{
	double *crossings = malloc(count * sizeof(double));
	NSUInteger *near = malloc(count * sizeof(NSUInteger));
	if (crossings == NULL || near == NULL) {
		free(crossings);
		free(near);
		return;
	}
	NSUInteger crossingCount = 0, nearCount = 0;
	for (NSUInteger index = 0; index < count; index++) {
		const simd_double2 a = outline[index], b = outline[(index + 1) % count];
		if ((a.y > y) != (b.y > y)) {
			crossings[crossingCount++] = a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x);
		}
		if (MIN(a.y, b.y) - reach.y < y && MAX(a.y, b.y) + reach.y > y) {
			near[nearCount++] = index;
		}
	}
	qsort(crossings, crossingCount, sizeof(double), FxGripPathCompareCrossings);

	NSUInteger passed = 0;
	for (NSUInteger column = 0; column < width; column++) {
		const simd_double2 at = simd_make_double2((double)left + column + 0.5, y);
		while (passed < crossingCount && crossings[passed] <= at.x) {
			passed++;
		}
		double nearest = 1;
		for (NSUInteger index = 0; index < nearCount; index++) {
			// In units of the reach, so that a feather may differ across and up.
			const simd_double2 a = (outline[near[index]] - at) / reach;
			const simd_double2 along = (outline[(near[index] + 1) % count] - at) / reach - a;
			const double length = simd_length_squared(along);
			const double t = length > 0 ? simd_clamp(-simd_dot(a, along) / length, 0.0, 1.0) : 0;
			nearest = MIN(nearest, simd_length(a + t * along));
		}
		row[column] = (float)((1 + ((passed & 1) ? nearest : -nearest)) / 2);
	}
	free(crossings);
	free(near);
}

void FxGripPathFillCoverage(const CGPoint *points, NSUInteger count, CGSize feather,
							NSInteger left, NSInteger bottom, NSUInteger width, NSUInteger height, float *coverage)
{
	if (coverage == NULL || width == 0 || height == 0) {
		return;
	}
	memset(coverage, 0, width * height * sizeof(float));
	if (points == NULL || count < 3) {
		return;
	}
	NSMutableData *outlineData = [NSMutableData dataWithLength:count * sizeof(simd_double2)];
	simd_double2 *outline = outlineData.mutableBytes;
	for (NSUInteger index = 0; index < count; index++) {
		outline[index] = simd_make_double2(points[index].x, points[index].y);
	}
	const simd_double2 reach = simd_make_double2(MAX(feather.width, 1.0), MAX(feather.height, 1.0)) / 2;
	dispatch_apply(height, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t row) {
		FxGripPathFillCoverageRow(outline, count, reach, left, (double)bottom + row + 0.5, width, coverage + row * width);
	});
}

/*!
	@abstract	Cubic-segment conversion for a stored path.
	@discussion	Introduced in FxGrip 0.1.0. The category reads the path's vertices into a temporary
				buffer and converts them with FxGripPathCubicSegments.
*/
@implementation FxGripPathData (Geometry)

- (NSData *)flattenedPointsWithSteps:(NSUInteger)steps
{
	const NSUInteger count = FxGripPathSegmentCount(self.vertexCount, self.closed);
	if (count == 0) {
		return [NSData data];
	}
	steps = MAX(steps, (NSUInteger)1);
	NSMutableData *segmentData = [NSMutableData dataWithLength:count * sizeof(FxGripCubicSegment)];
	FxGripCubicSegment *segments = segmentData.mutableBytes;
	[self copyCubicSegmentsToBuffer:segments capacity:count];
	NSMutableData *points = [NSMutableData data];
	for (NSUInteger index = 0; index < count; index++) {
		const FxGripCubicSegment segment = segments[index];
		const BOOL straight = CGPointEqualToPoint(segment.p0, segment.c1) && CGPointEqualToPoint(segment.c2, segment.p3);
		const NSUInteger lines = straight ? 1 : steps;
		for (NSUInteger line = 0; line < lines; line++) {
			const CGPoint point = FxGripCubicSegmentPoint(segment, (double)line / lines);
			[points appendBytes:&point length:sizeof(point)];
		}
	}
	if (!self.closed) {
		[points appendBytes:&segments[count - 1].p3 length:sizeof(CGPoint)];
	}
	return points;
}

/*! @abstract Converts the stored path's vertices to cubic segments, writing at most capacity. */
- (NSUInteger)copyCubicSegmentsToBuffer:(FxGripCubicSegment *)buffer capacity:(NSUInteger)capacity
{
	NSUInteger count = self.vertexCount;
	if (count == 0 || buffer == NULL) {
		return 0;
	}
	FxVertex *vertices = malloc(count * sizeof(FxVertex));
	if (vertices == NULL) {
		return 0;
	}
	[self copyVerticesToBuffer:vertices capacity:count];
	NSUInteger written = FxGripPathCubicSegments(vertices, count, self.closed, buffer, capacity);
	free(vertices);
	return written;
}

@end
