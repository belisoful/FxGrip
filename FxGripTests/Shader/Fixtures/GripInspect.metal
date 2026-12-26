#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

#line 46 "GripInspect.slang"
constant int fc_MODE_0 [[function_constant(0)]];
constant int MODE_0 = is_function_constant_defined(fc_MODE_0) ? fc_MODE_0 : int(0);
constant float fc_FILL_0 [[function_constant(2)]];
constant float FILL_0 = is_function_constant_defined(fc_FILL_0) ? fc_FILL_0 : 0.0f;

#line 86 "/private/tmp/claude-501/s/262526311703/scratchpad/fx/FxGrip/Shader/GripKernel.slang"
float gripRect_0(float2 imagePixel_0, float2 corner_0, float2 oppositeCorner_0)
{

#line 86
    float2 _S1 = float2(0.5f) ;



    float2 overlap_0 = max(min(imagePixel_0 + _S1, max(corner_0, oppositeCorner_0)) - max(imagePixel_0 - _S1, min(corner_0, oppositeCorner_0)), float2(0.0f) );
    return overlap_0.x * overlap_0.y;
}



float gripEllipse_0(float2 imagePixel_1, float2 center_0, float2 radii_0)
{
    float2 r_0 = max(radii_0, float2(0.00100000004749745f) );
    float2 unit_0 = (imagePixel_1 - center_0) / r_0;
    float reach_0 = length(unit_0);
    float slope_0 = length(unit_0 / r_0);

#line 101
    float distance_0;
    if(slope_0 > 0.0f)
    {

#line 102
        distance_0 = reach_0 * (reach_0 - 1.0f) / slope_0;

#line 102
    }
    else
    {

#line 102
        distance_0 = - min(r_0.x, r_0.y);

#line 102
    }
    return saturate(0.5f - distance_0) * saturate(2.0f * min(radii_0.x, radii_0.y));
}


float gripCircle_0(float2 imagePixel_2, float2 center_1, float radius_0)
{
    return gripEllipse_0(imagePixel_2, center_1, float2(radius_0) );
}


#line 47 "GripInspect.slang"
constant int fc_TAPS_0 [[function_constant(1)]];
constant int TAPS_0 = is_function_constant_defined(fc_TAPS_0) ? fc_TAPS_0 : int(1);

#line 26 "/private/tmp/claude-501/s/262526311703/scratchpad/fx/FxGrip/Shader/GripKernel.slang"
struct GripTileMap_0
{
    float4 u_0;
    float4 v_0;
};


#line 39
struct GripTile_0
{
    float4 destinationBounds_0;
    float2 pixelScale_0;
    uint textureCount_0;
    uint reserved_0;
    array<GripTileMap_0, int(16)> textures_0;
    float4 imageBounds_0;
};


#line 24 "GripInspect.slang"
struct InspectValues_0
{
    float radius_1;
    float gain_0;
    float2 center_2;
    bool invert_0;
    uint count_0;
    half level_0;
    short small_0;
    uchar byte_0;
    float unbound_0;
};


#line 43
struct KernelContext_0
{
    GripTile_0 constant* tile_0;
    texture2d<float, access::sample> first_0;
    sampler bilinear_0;
    texture2d<float, access::sample> second_0;
    InspectValues_0 constant* values_0;
    texture2d<float, access::sample> mask_0;
    texture2d<float, access::sample> ramp_0;
    texture2d<float, access::read_write> destination_0;
};


#line 2839 "core.meta.slang"
uint2 gripTileSize_0(KernelContext_0 thread* kernelContext_0)
{

#line 53 "/private/tmp/claude-501/s/262526311703/scratchpad/fx/FxGrip/Shader/GripKernel.slang"
    return uint2(uint(kernelContext_0->tile_0->destinationBounds_0.z - kernelContext_0->tile_0->destinationBounds_0.x), uint(kernelContext_0->tile_0->destinationBounds_0.w - kernelContext_0->tile_0->destinationBounds_0.y));
}


#line 53
bool gripInsideTile_0(uint2 _S2, KernelContext_0 thread* kernelContext_1)
{

#line 53
    uint2 _S3 = gripTileSize_0(kernelContext_1);

#line 53
    bool _S4;

#line 61
    if((_S2.x) < (_S3.x))
    {

#line 61
        _S4 = (_S2.y) < (_S3.y);

#line 61
    }
    else
    {

#line 61
        _S4 = false;

#line 61
    }

#line 61
    return _S4;
}


#line 61
float2 gripImagePixel_0(uint2 _S5, KernelContext_0 thread* kernelContext_2)
{

#line 61
    float4 d_0 = kernelContext_2->tile_0->destinationBounds_0;

#line 70
    if(((kernelContext_2->tile_0->reserved_0) & 1U) != 0U)
    {
        return float2(d_0.x + float(_S5.x) + 0.5f, d_0.y + float(_S5.y) + 0.5f);
    }
    return float2(d_0.x + float(_S5.x) + 0.5f, d_0.w - float(_S5.y) - 0.5f);
}


#line 74
float2 gripTexCoord_0(uint _S6, float2 _S7, KernelContext_0 thread* kernelContext_3)
{

#line 116
    if(_S6 >= 16U)
    {
        return float2(0.0f) ;
    }

    return float2(dot(kernelContext_3->tile_0->textures_0[_S6].u_0.xy, _S7) + kernelContext_3->tile_0->textures_0[_S6].u_0.z, dot(kernelContext_3->tile_0->textures_0[_S6].v_0.xy, _S7) + kernelContext_3->tile_0->textures_0[_S6].v_0.z);
}


#line 121
float2 gripImageCoord_0(float2 _S8, KernelContext_0 thread* kernelContext_4)
{

#line 81
    float2 _S9 = kernelContext_4->tile_0->imageBounds_0.xy;

#line 81
    return (_S8 - _S9) / max(kernelContext_4->tile_0->imageBounds_0.zw - _S9, float2(1.0f) );
}


#line 54 "GripInspect.slang"
[[kernel]] void fxGripKernel(uint3 tid_0 [[thread_position_in_grid]], GripTile_0 constant* tile_1 [[buffer(1)]], texture2d<float, access::sample> first_1 [[texture(0)]], sampler bilinear_1 [[sampler(0)]], texture2d<float, access::sample> second_1 [[texture(1)]], InspectValues_0 constant* values_1 [[buffer(0)]], texture2d<float, access::sample> mask_1 [[texture(3)]], texture2d<float, access::sample> ramp_1 [[texture(2)]], texture2d<float, access::read_write> destination_1 [[texture(4)]])
{

#line 54
    thread KernelContext_0 kernelContext_5;

#line 54
    (&kernelContext_5)->tile_0 = tile_1;

#line 54
    (&kernelContext_5)->first_0 = first_1;

#line 54
    (&kernelContext_5)->bilinear_0 = bilinear_1;

#line 54
    (&kernelContext_5)->second_0 = second_1;

#line 54
    (&kernelContext_5)->values_0 = values_1;

#line 54
    (&kernelContext_5)->mask_0 = mask_1;

#line 54
    (&kernelContext_5)->ramp_0 = ramp_1;

#line 54
    (&kernelContext_5)->destination_0 = destination_1;

    uint2 _S10 = tid_0.xy;

#line 56
    bool _S11 = gripInsideTile_0(_S10, &kernelContext_5);

#line 56
    if(!_S11)
    {
        return;
    }

#line 58
    float2 _S12 = gripImagePixel_0(_S10, &kernelContext_5);

#line 58
    float4 result_0;



    switch(MODE_0)
    {
    case int(1):
        {

#line 62
            result_0 = float4(_S12, (&kernelContext_5)->tile_0->pixelScale_0);



            break;
        }
    case int(2):
        {

#line 66
            float2 _S13 = gripTexCoord_0(0U, _S12, &kernelContext_5);

#line 66
            float2 _S14 = gripTexCoord_0(1U, _S12, &kernelContext_5);

#line 66
            result_0 = float4(_S13, _S14);


            break;
        }
    case int(3):
        {

#line 69
            float2 _S15 = gripTexCoord_0(0U, _S12, &kernelContext_5);

            float4 _S16 = (((&kernelContext_5)->first_0).sample(((&kernelContext_5)->bilinear_0), (_S15), level((0.0f))));

#line 71
            float2 _S17 = gripTexCoord_0(1U, _S12, &kernelContext_5);

#line 71
            result_0 = _S16 - (((&kernelContext_5)->second_0).sample(((&kernelContext_5)->bilinear_0), (_S17), level((0.0f))));

            break;
        }
    case int(4):
        {

#line 73
            result_0 = float4((&kernelContext_5)->values_0->center_2, float((&kernelContext_5)->values_0->invert_0), float((&kernelContext_5)->values_0->count_0));


            break;
        }
    case int(5):
        {

#line 76
            result_0 = float4(float((&kernelContext_5)->values_0->level_0), float((&kernelContext_5)->values_0->small_0), float((&kernelContext_5)->values_0->byte_0), (&kernelContext_5)->values_0->unbound_0);


            break;
        }
    case int(6):
        {

#line 79
            float2 _S18 = gripTexCoord_0(3U, _S12, &kernelContext_5);


            int3 _S19 = int3(int(2), int(0), int(0));

#line 82
            result_0 = float4((((&kernelContext_5)->mask_0).sample(((&kernelContext_5)->bilinear_0), (_S18), level((0.0f)))).xy, (((&kernelContext_5)->ramp_0).read(vec<uint,2>(((_S19)).xy), uint(((_S19)).z))).z, float((&kernelContext_5)->tile_0->textureCount_0));
            break;
        }
    case int(7):
        {

#line 83
            float2 _S20 = gripTexCoord_0(0U, _S12, &kernelContext_5);


            float4 color_0 = (((&kernelContext_5)->first_0).sample(((&kernelContext_5)->bilinear_0), (_S20), level((0.0f))));

#line 86
            result_0 = float4(color_0.x, 0.0f, 0.0f, color_0.w);

            break;
        }
    case int(8):
        {

#line 88
            result_0 = float4(FILL_0) ;



            break;
        }
    case int(9):
        {

#line 92
            float2 _S21 = gripImageCoord_0(_S12, &kernelContext_5);

#line 92
            result_0 = float4(_S21, (&kernelContext_5)->tile_0->imageBounds_0.zw - (&kernelContext_5)->tile_0->imageBounds_0.xy);


            break;
        }
    case int(10):
        {

#line 95
            result_0 = float4(gripRect_0(_S12, (&kernelContext_5)->values_0->center_2, float2((&kernelContext_5)->values_0->radius_1, (&kernelContext_5)->values_0->gain_0)), gripCircle_0(_S12, (&kernelContext_5)->values_0->center_2, (&kernelContext_5)->values_0->gain_0), gripEllipse_0(_S12, (&kernelContext_5)->values_0->center_2, float2((&kernelContext_5)->values_0->radius_1, (&kernelContext_5)->values_0->gain_0)), 1.0f);

#line 100
            break;
        }
    default:
        {

#line 100
            result_0 = float4((&kernelContext_5)->values_0->radius_1, (&kernelContext_5)->values_0->gain_0, float(TAPS_0), 1.0f);


            break;
        }
    }

#line 105
    (&kernelContext_5)->destination_0.write(result_0,_S10);
    return;
}

