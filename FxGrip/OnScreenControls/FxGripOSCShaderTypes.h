/*!
	@file       FxGripOSCShaderTypes.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripOSCShaderTypes
	@abstract   Shared vertex, buffer-index, and texture-index types for the FxGrip OSC Metal pipeline.
	@discussion Introduced in FxGrip 0.1.0. The types are compiled by both the Objective-C draw kit and
	            the Metal shaders, so the two agree on buffer layout. The vertex structs carry
	            viewport-centered pixel positions; the index enums name the argument-table slots the
	            vertex and fragment shaders read.
*/

#ifndef FxGripOSCShaderTypes_h
#define FxGripOSCShaderTypes_h

#include <simd/simd.h>

/*!
	@enum       FxGripOSCVertexInputIndex
	@abstract   Vertex-shader buffer indices for the FxGrip OSC pipeline.
*/
typedef enum FxGripOSCVertexInputIndex {
	FxGripOSCVertexInputIndexVertices		= 0,
	FxGripOSCVertexInputIndexViewportSize	= 1,
	FxGripOSCVertexInputIndexStroke			= 2,
} FxGripOSCVertexInputIndex;

/*!
	@enum       FxGripOSCFragmentInputIndex
	@abstract   Fragment-shader buffer indices for the FxGrip OSC pipeline.
*/
typedef enum FxGripOSCFragmentInputIndex {
	FxGripOSCFragmentInputIndexColor		= 0,
	FxGripOSCFragmentInputIndexStroke		= 1,
	FxGripOSCFragmentInputIndexSegments		= 2,
} FxGripOSCFragmentInputIndex;

/*!
	@enum       FxGripOSCFragmentTextureIndex
	@abstract   Fragment-shader texture indices for the FxGrip OSC textured pipeline.
*/
typedef enum FxGripOSCFragmentTextureIndex {
	FxGripOSCFragmentTextureIndexColor		= 0,
} FxGripOSCFragmentTextureIndex;

/*!
	@struct     FxGripOSCVertex
	@abstract   One on-screen-control vertex, in viewport-centered pixel coordinates.
	@discussion The origin sits at the viewport center; y grows upward. The vertex
				shader divides by half the viewport size to reach clip space.
*/
typedef struct FxGripOSCVertex {
	vector_float2	position;
} FxGripOSCVertex;

/*!
	@struct     FxGripOSCTexturedVertex
	@abstract   One textured on-screen-control vertex.
	@discussion position is in the same viewport-centered pixel space as
				FxGripOSCVertex; texCoord samples the fragment texture, with (0, 0)
				at the texture's top-left and (1, 1) at its bottom-right.
*/
typedef struct FxGripOSCTexturedVertex {
	vector_float2	position;
	vector_float2	texCoord;
} FxGripOSCTexturedVertex;

/*! The index of a stroke segment that no other one follows or precedes. */
#define FxGripOSCStrokeNoSegment 0xFFFFFFFFu

/*!
	@struct     FxGripOSCStrokeSegment
	@abstract   One straight piece of an antialiased stroke, drawn as one instance of a quad.
	@discussion start and end are in the viewport-centered pixel space of FxGripOSCVertex. previous and
				next are the indices of the pieces that meet this one at a corner, or
				FxGripOSCStrokeNoSegment. A pixel two such pieces reach is drawn by the one that covers
				more of it, so a translucent stroke has even corners. A cut value of 1 ends the stroke
				straight at that end; 0 rounds it, which fills the corner.
*/
typedef struct FxGripOSCStrokeSegment {
	vector_float2	start;
	vector_float2	end;
	float			startCut;
	float			endCut;
	unsigned int	previous;
	unsigned int	next;
} FxGripOSCStrokeSegment;

/*!
	@struct     FxGripOSCStrokeUniforms
	@abstract   The values all pieces of an antialiased stroke share.
	@discussion viewportCenter is the pixel position of the center of the viewport in the render
				target, y down. halfWidth is half the width of the stroke in pixels. With a
				premultiply of 1 the coverage of a pixel multiplies the color and the alpha, with 0
				the alpha only.
*/
typedef struct FxGripOSCStrokeUniforms {
	vector_float2	viewportCenter;
	float			halfWidth;
	float			premultiply;
} FxGripOSCStrokeUniforms;

#endif /* FxGripOSCShaderTypes_h */
