//
//  FxGripOSC.metal
//  FxGrip
//
//  The flat-color pipeline FxGripOnScreenControl draws with. Vertices arrive in
//  viewport-centered pixel coordinates; the fragment color is a uniform.
//

#include <metal_stdlib>
#include "FxGripOSCShaderTypes.h"

using namespace metal;

struct FxGripOSCRasterizerData {
	float4 position [[position]];
};

vertex FxGripOSCRasterizerData fxGripOSCVertexShader(uint vertexID [[vertex_id]],
			constant FxGripOSCVertex *vertices [[buffer(FxGripOSCVertexInputIndexVertices)]],
			constant vector_uint2 *viewportSizePointer [[buffer(FxGripOSCVertexInputIndexViewportSize)]])
{
	FxGripOSCRasterizerData out;
	float2 pixelSpacePosition = vertices[vertexID].position;
	float2 viewportSize = float2(*viewportSizePointer);
	out.position = float4(0.0, 0.0, 0.0, 1.0);
	out.position.xy = pixelSpacePosition / (viewportSize / 2.0);
	return out;
}

fragment float4 fxGripOSCFragmentShader(FxGripOSCRasterizerData in [[stage_in]],
			constant vector_float4 *color [[buffer(FxGripOSCFragmentInputIndexColor)]])
{
	return *color;
}

struct FxGripOSCTexturedRasterizerData {
	float4 position [[position]];
	float2 texCoord;
};

vertex FxGripOSCTexturedRasterizerData fxGripOSCTexturedVertexShader(uint vertexID [[vertex_id]],
			constant FxGripOSCTexturedVertex *vertices [[buffer(FxGripOSCVertexInputIndexVertices)]],
			constant vector_uint2 *viewportSizePointer [[buffer(FxGripOSCVertexInputIndexViewportSize)]])
{
	FxGripOSCTexturedRasterizerData out;
	float2 pixelSpacePosition = vertices[vertexID].position;
	float2 viewportSize = float2(*viewportSizePointer);
	out.position = float4(0.0, 0.0, 0.0, 1.0);
	out.position.xy = pixelSpacePosition / (viewportSize / 2.0);
	out.texCoord = vertices[vertexID].texCoord;
	return out;
}

fragment float4 fxGripOSCTexturedFragmentShader(FxGripOSCTexturedRasterizerData in [[stage_in]],
			texture2d<float> colorTexture [[texture(FxGripOSCFragmentTextureIndexColor)]],
			constant vector_float4 *tint [[buffer(FxGripOSCFragmentInputIndexColor)]])
{
	constexpr sampler textureSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
	float4 sample = colorTexture.sample(textureSampler, in.texCoord);
	return sample * (*tint);
}

struct FxGripOSCStrokeRasterizerData {
	float4 position [[position]];
	uint segment [[flat]];
};

/*! Places one piece of a stroke as a quad that covers its width and the edge pixels around it. */
vertex FxGripOSCStrokeRasterizerData fxGripOSCStrokeVertexShader(uint vertexID [[vertex_id]],
			uint instanceID [[instance_id]],
			constant FxGripOSCStrokeSegment *segments [[buffer(FxGripOSCVertexInputIndexVertices)]],
			constant vector_uint2 *viewportSizePointer [[buffer(FxGripOSCVertexInputIndexViewportSize)]],
			constant FxGripOSCStrokeUniforms &stroke [[buffer(FxGripOSCVertexInputIndexStroke)]])
{
	FxGripOSCStrokeSegment segment = segments[instanceID];
	float2 along = normalize(segment.end - segment.start);
	float2 across = float2(-along.y, along.x);
	float reach = stroke.halfWidth + 1.0;
	float2 point = (vertexID & 1) ? segment.end + along * reach : segment.start - along * reach;
	point += (vertexID & 2) ? across * reach : -across * reach;

	FxGripOSCStrokeRasterizerData out;
	out.position = float4(point / (float2(*viewportSizePointer) / 2.0), 0.0, 1.0);
	out.segment = instanceID;
	return out;
}

/*! The part of a pixel one piece of a stroke covers. */
static float fxGripOSCStrokeCoverage(float2 point, FxGripOSCStrokeSegment segment, float halfWidth)
{
	float extent = length(segment.end - segment.start);
	float2 along = (segment.end - segment.start) / extent;
	float2 fromStart = point - segment.start;
	float position = dot(fromStart, along);
	float distance = abs(dot(fromStart, float2(-along.y, along.x)));
	if (position < 0.0 && segment.startCut == 0.0) {
		distance = length(fromStart);
	}
	if (position > extent && segment.endCut == 0.0) {
		distance = length(point - segment.end);
	}
	// The overlap of the pixel with the stroke, across it and, at a cut end, along it.
	float across = saturate(min(distance + 0.5, halfWidth) - max(distance - 0.5, -halfWidth));
	float first = segment.startCut != 0.0 ? max(position - 0.5, 0.0) : position - 0.5;
	float last = segment.endCut != 0.0 ? min(position + 0.5, extent) : position + 0.5;
	return across * saturate(last - first);
}

/*! Colors a pixel by the part of it the stroke covers. */
fragment float4 fxGripOSCStrokeFragmentShader(FxGripOSCStrokeRasterizerData in [[stage_in]],
			constant FxGripOSCStrokeSegment *segments [[buffer(FxGripOSCFragmentInputIndexSegments)]],
			constant vector_float4 *color [[buffer(FxGripOSCFragmentInputIndexColor)]],
			constant FxGripOSCStrokeUniforms &stroke [[buffer(FxGripOSCFragmentInputIndexStroke)]])
{
	FxGripOSCStrokeSegment segment = segments[in.segment];
	// The position is the same for every piece, so two pieces agree on which of them draws the pixel.
	float2 point = float2(in.position.x - stroke.viewportCenter.x, stroke.viewportCenter.y - in.position.y);
	float coverage = fxGripOSCStrokeCoverage(point, segment, stroke.halfWidth);
	if (coverage <= 0.0) {
		discard_fragment();
	}
	if (segment.previous != FxGripOSCStrokeNoSegment
		&& fxGripOSCStrokeCoverage(point, segments[segment.previous], stroke.halfWidth) >= coverage) {
		discard_fragment();
	}
	if (segment.next != FxGripOSCStrokeNoSegment
		&& fxGripOSCStrokeCoverage(point, segments[segment.next], stroke.halfWidth) > coverage) {
		discard_fragment();
	}
	return *color * float4(float3(stroke.premultiply != 0.0 ? coverage : 1.0), coverage);
}
