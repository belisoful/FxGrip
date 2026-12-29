// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
//
// Darkens the rows above and below the middle of the image. BandShadeKernelEmbedded.cpp is made from
// this file: slangc emits the Metal and C++ code, and bridge/tools/embed-kernel.py joins them.
import GripKernel;

/* FxGripShader
{
    colorSpace: { transfer: "linear", primaries: "host" },
    parameters: [
        { id: 1, type: "float", name: "Strength", key: "strength", default: 0.5, range: [0, 1] },
        { id: 2, type: "group", name: "Band", parameters: [
            { id: 3, type: "float", name: "Start", key: "start", default: 0.25, range: [0, 1] },
            { id: 4, type: "float", name: "Length", key: "ramp", default: 0.5, range: [0.01, 2] },
        ] },
    ],
}
*/

struct BandValues
{
    float strength;
    float start;
    float ramp;
};

ConstantBuffer<BandValues> values;
ConstantBuffer<GripTile> tile;
Texture2D<float4> source;
RWTexture2D<float4> destination;
SamplerState bilinear;

[shader("compute")]
[numthreads(8, 8, 1)]
void bandShade(uint3 position : SV_DispatchThreadID)
{
    if (!gripInsideTile(tile, position.xy))
    {
        return;
    }
    const float2 place = gripImagePixel(tile, position.xy);
    const float fromMiddle = abs(2.0 * gripImageCoord(tile, place).y - 1.0);
    const float shade = saturate((fromMiddle - values.start) / values.ramp);
    const float4 input = source.SampleLevel(bilinear, gripTexCoord(tile, 0, place), 0);
    destination[position.xy] = float4(input.rgb * (1.0 - values.strength * shade), input.a);
}
