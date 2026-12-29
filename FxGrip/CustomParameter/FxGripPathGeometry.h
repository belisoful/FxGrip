/*!
	@file       FxGripPathGeometry.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPathGeometry
	@abstract   Converts an FxVertex path into cubic Bezier segments for evaluation and drawing.
	@discussion Introduced in FxGrip 0.1.0. The functions resolve each vertex's interpolation style into
	            control points and produce cubic Bezier segments. Linear and Rectangle vertices give
	            straight segments, Bezier and SuperEllipse vertices use their tangent vectors, and
	            XSpline vertices derive a Catmull-Rom tangent scaled by the spline weight. A category on
	            FxGripPathData converts a stored path directly.
*/

#ifndef FxGripPathGeometry_h
#define FxGripPathGeometry_h

#import <Foundation/Foundation.h>
#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGripPathData.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@struct     FxGripCubicSegment
	@abstract   One cubic Bézier segment between two path vertices.
	@discussion p0 and p3 lie on the path; c1 and c2 are the start and end control points. A
				straight segment has c1 == p0 and c2 == p3. All points are in the vertex list's
				own coordinate space.
*/
typedef struct FxGripCubicSegment {
	CGPoint p0;
	CGPoint c1;
	CGPoint c2;
	CGPoint p3;
} FxGripCubicSegment;

/*!
	@function   FxGripPathSegmentCount
	@abstract   The number of cubic segments a path produces.
	@discussion vertexCount when closed, vertexCount - 1 when open, 0 for fewer than two vertices.
*/
FOUNDATION_EXPORT NSUInteger FxGripPathSegmentCount(NSUInteger vertexCount, BOOL closed);

/*!
	@function   FxGripPathCubicSegments
	@abstract   Converts an FxVertex list into cubic Bézier segments, resolving each interpStyle.
	@discussion Linear and Rectangle vertices collapse their controls onto the endpoints, so the
				segment is straight. Bezier and SuperEllipse vertices use their inTangent and
				outTangent vectors. An XSpline vertex derives a Catmull-Rom tangent from its
				neighbors, its magnitude scaled by (1 + xSplineWeight); weight 0 reproduces the
				Catmull-Rom tangent. A segment's shape comes from its start vertex's outgoing side
				and its end vertex's incoming side, so mixed styles compose. Writes at most
				capacity segments and returns the number written.
*/
FOUNDATION_EXPORT NSUInteger FxGripPathCubicSegments(const FxVertex * _Nullable vertices,
													 NSUInteger count,
													 BOOL closed,
													 FxGripCubicSegment * _Nullable segments,
													 NSUInteger capacity);

/*! Evaluates one cubic segment at parameter t in [0, 1]. */
FOUNDATION_EXPORT CGPoint FxGripCubicSegmentPoint(FxGripCubicSegment segment, double t);

/*!
	@function   FxGripPathFillCoverage
	@abstract   How much a closed outline covers each pixel of a rectangle, with a soft edge.
	@param      points		The outline, in pixels. The last point joins the first.
	@param      count		The number of points. Fewer than three cover nothing.
	@param      feather		The width of the soft edge, in pixels, across and up. Values under 1 count
							as 1, which smooths the edge and no more.
	@param      left		The first pixel's column.
	@param      bottom		The first pixel's row.
	@param      width		The number of columns.
	@param      height		The number of rows.
	@param      coverage	Receives width values for each row, from 0 outside to 1 inside.
	@discussion Introduced in FxGrip 0.1.0. A pixel's value comes from its center. It is a half on the
				outline and goes to 0 and 1 over half the feather on each side. Where the outline
				crosses itself, the even-odd rule tells the inside. The rows are filled in parallel.
				A texture of the format `MTLPixelFormatR32Float` takes the values as they are.
*/
FOUNDATION_EXPORT void FxGripPathFillCoverage(const CGPoint * _Nullable points,
											  NSUInteger count,
											  CGSize feather,
											  NSInteger left,
											  NSInteger bottom,
											  NSUInteger width,
											  NSUInteger height,
											  float *coverage);

/*!
	@abstract   Cubic-segment conversion for a stored path.
*/
@interface FxGripPathData (Geometry)

/*!
	@method     flattenedPointsWithSteps:
	@abstract   The path as a line through points.
	@param      steps	The number of lines that stand for one curve. 16 is smooth at the size of a picture.
	@return     An array of CGPoint, in the path's own coordinates. Empty for fewer than two vertices.
	@discussion Introduced in FxGrip 0.1.0. A straight segment gives one line. A closed path does not
				repeat its first point, and an open one ends with its last vertex. Convert the points to
				pixels before FxGripPathFillCoverage().
*/
- (NSData *)flattenedPointsWithSteps:(NSUInteger)steps;

/*! Converts the path's vertices to cubic segments; writes at most capacity, returns the count. */
- (NSUInteger)copyCubicSegmentsToBuffer:(FxGripCubicSegment *)buffer capacity:(NSUInteger)capacity;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripPathGeometry_h */
