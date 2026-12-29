import GripKernel;

/* FxGripShader
{
    parameters: [
        { id: 1, type: "float", name: "Echoes", key: "echoes" },
    ],
    values: [
        { key: "MODE", type: "integer", constant: true },
        { key: "offsets", type: "float", count: 3 },
        { key: "cells", type: "rgb", count: 4 },
        { key: "levels", type: "rgba", count: 10 },
        { key: "hasClip", type: "toggle", image: "source" },
        { key: "clipBounds", type: "rgba", image: "source" },
    ],
    frames: [ { key: "trail", offset: "offsets" } ],
    textures: [ "curves" ],
    buffers: [ "points" ],
    sampler: { address: "clampToZero" },
}
*/

struct ResourceValues
{
    float3 cells[4];
    float offsets[3];
    float4 levels[10];
    float4 clipBounds;
    int hasClip;
};

ConstantBuffer<ResourceValues> values;
ConstantBuffer<GripTile> tile;
StructuredBuffer<float2> points;
Texture2D<float4> source;
Texture2D<float4> trail[3];
Texture2D<float4> curves;
RWTexture2D<float4> destination;
SamplerState bilinear;

[SpecializationConstant] const int MODE = 0;

// Writes one of the bound resources into every destination texel, selected by MODE.
[shader("compute")]
[numthreads(8, 8, 1)]
void fxGripKernel(uint3 tid : SV_DispatchThreadID)
{
    if (!gripInsideTile(tile, tid.xy))
    {
        return;
    }
    float2 imagePixel = gripImagePixel(tile, tid.xy);
    float4 result;
    switch (MODE)
    {
    case 1:
        result = float4(trail[0].Load(int3(0, 0, 0)).r, trail[1].Load(int3(0, 0, 0)).r, trail[2].Load(int3(0, 0, 0)).r, values.offsets[2]);
        break;
    case 2:
        result = float4(curves.Load(int3(0, 0, 0)).rg, points[1]);
        break;
    case 3:
        result = source.SampleLevel(bilinear, float2(-1.0, 0.5), 0);
        break;
    case 4:
        result = gripSampleCubic(source, gripTexCoord(tile, 0, imagePixel));
        break;
    case 5:
        result = gripLevels(source.Load(int3(int2(tid.xy), 0)), values.levels);
        break;
    case 6:
        result = values.clipBounds * float(values.hasClip);
        break;
    case 7:
    {
        float4 straight = gripStraight(source.Load(int3(int2(tid.xy), 0)));
        result = float4(straight.rg, gripPremultiplied(straight).ba);
        break;
    }
    default:
        result = float4(values.cells[tid.x % 4], 1.0);
        break;
    }
    destination[tid.xy] = result;
}
