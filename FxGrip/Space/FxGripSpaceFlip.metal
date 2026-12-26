//
//  FxGripSpaceFlip.metal
//  FxGrip
//
//  Draws a texture upside down, for FxGripSpaceEffect. A 3D engine draws the top row first, and
//  a host tile stores the bottom row first.
//

#include <metal_stdlib>

using namespace metal;

vertex float4 fxGripSpaceFlipVertexShader(uint vertexID [[vertex_id]])
{
	// One triangle that covers the whole target.
	float2 corner = float2((vertexID << 1) & 2, vertexID & 2);
	return float4(corner * 2.0 - 1.0, 0.0, 1.0);
}

fragment float4 fxGripSpaceFlipFragmentShader(float4 position [[position]],
			texture2d<float, access::read> source [[texture(0)]])
{
	uint2 pixel = uint2(position.xy);
	return source.read(uint2(pixel.x, source.get_height() - 1 - pixel.y));
}
