#include <metal_stdlib>
#include <metal_math>
#include <metal_texture>
using namespace metal;

#line 41 "GripResources.slang"
constant int fc_MODE_0 [[function_constant(0)]];
constant int MODE_0 = is_function_constant_defined(fc_MODE_0) ? fc_MODE_0 : int(0);

#line 125 "GripKernel.slang"
float4 cubicWeights_0(float t_0)
{
    float t2_0 = t_0 * t_0;
    float t3_0 = t2_0 * t_0;
    float _S1 = 0.5f * t_0;

#line 129
    return float4(-0.5f * t3_0 + t2_0 - _S1, 1.5f * t3_0 - 2.5f * t2_0 + 1.0f, -1.5f * t3_0 + 2.0f * t2_0 + _S1, 0.5f * t3_0 - 0.5f * t2_0);
}



float4 gripSampleCubic_0(texture2d<float, access::sample> source_0, float2 texCoord_0)
{
    thread uint width_0;
    thread uint height_0;
    (*((&width_0)) = (source_0).get_width(0)),(*((&height_0)) = (source_0).get_height(0));
    float2 _S2 = texCoord_0 * float2(float(width_0), float(height_0)) - float2(0.5f) ;

#line 139
    thread float2 place_0 = _S2;
    float2 nearest_0 = round(_S2);
    float _S3 = nearest_0.x;

#line 141
    if((abs(_S2.x - _S3)) < 0.00100000004749745f)
    {
        place_0.x = _S3;

#line 141
    }



    float _S4 = nearest_0.y;

#line 145
    if((abs(place_0.y - _S4)) < 0.00100000004749745f)
    {
        place_0.y = _S4;

#line 145
    }



    float2 start_0 = floor(place_0);
    float4 _S5 = cubicWeights_0(place_0.x - start_0.x);
    float4 _S6 = cubicWeights_0(place_0.y - start_0.y);
    float4 _S7 = float4(0.0f) ;

#line 152
    int row_0 = int(0);

#line 152
    float4 sum_0 = _S7;
    for(;;)
    {

#line 153
        if(row_0 < int(4))
        {
        }
        else
        {

#line 153
            break;
        }

#line 153
        int column_0 = int(0);

#line 153
        float4 sum_1 = sum_0;

        for(;;)
        {

#line 155
            if(column_0 < int(4))
            {
            }
            else
            {

#line 155
                break;
            }
            int2 texel_0 = int2(start_0) + int2(column_0 - int(1), row_0 - int(1));
            int _S8 = texel_0.x;

#line 158
            bool _S9;

#line 158
            if(_S8 >= int(0))
            {

#line 158
                _S9 = (texel_0.y) >= int(0);

#line 158
            }
            else
            {

#line 158
                _S9 = false;

#line 158
            }

#line 158
            bool _S10;

#line 158
            if(_S9)
            {

#line 158
                _S10 = _S8 < int(width_0);

#line 158
            }
            else
            {

#line 158
                _S10 = false;

#line 158
            }

#line 158
            bool _S11;

#line 158
            if(_S10)
            {

#line 158
                _S11 = (texel_0.y) < int(height_0);

#line 158
            }
            else
            {

#line 158
                _S11 = false;

#line 158
            }

#line 158
            if(_S11)
            {
                int3 _S12 = int3(texel_0, int(0));

#line 160
                sum_1 = sum_1 + ((source_0).read(vec<uint,2>(((_S12)).xy), uint(((_S12)).z))) * float4(_S5[column_0])  * float4(_S6[row_0]) ;

#line 158
            }

#line 155
            column_0 = column_0 + int(1);

#line 155
        }

#line 153
        row_0 = row_0 + int(1);

#line 153
        sum_0 = sum_1;

#line 153
    }

#line 164
    return sum_0;
}


#line 113
float4 gripStraight_0(float4 color_0)
{
    float _S13 = color_0.w;

#line 115
    float4 _S14;

#line 115
    if(_S13 > 0.0f)
    {

#line 115
        _S14 = float4(color_0.xyz / float3(_S13) , _S13);

#line 115
    }
    else
    {

#line 115
        _S14 = float4(0.0f) ;

#line 115
    }

#line 115
    return _S14;
}


float4 gripPremultiplied_0(float4 color_1)
{
    float _S15 = color_1.w;

#line 121
    return float4(color_1.xyz * float3(_S15) , _S15);
}


#line 26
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


#line 23 "GripResources.slang"
struct ResourceValues_0
{
    array<float3, int(4)> cells_0;
    array<float, int(3)> offsets_0;
    array<float4, int(10)> levels_0;
    float4 clipBounds_0;
    int hasClip_0;
};


#line 38
struct KernelContext_0
{
    GripTile_0 constant* tile_0;
    array<texture2d<float, access::sample>, int(3)> trail_0;
    ResourceValues_0 constant* values_0;
    texture2d<float, access::sample> curves_0;
    packed_float2 device* points_0;
    texture2d<float, access::sample> source_1;
    sampler bilinear_0;
    texture2d<float, access::read_write> destination_0;
};


#line 2839 "core.meta.slang"
uint2 gripTileSize_0(KernelContext_0 thread* kernelContext_0)
{

#line 53 "GripKernel.slang"
    return uint2(uint(kernelContext_0->tile_0->destinationBounds_0.z - kernelContext_0->tile_0->destinationBounds_0.x), uint(kernelContext_0->tile_0->destinationBounds_0.w - kernelContext_0->tile_0->destinationBounds_0.y));
}


#line 53
bool gripInsideTile_0(uint2 _S16, KernelContext_0 thread* kernelContext_1)
{

#line 53
    uint2 _S17 = gripTileSize_0(kernelContext_1);

#line 53
    bool _S18;

#line 61
    if((_S16.x) < (_S17.x))
    {

#line 61
        _S18 = (_S16.y) < (_S17.y);

#line 61
    }
    else
    {

#line 61
        _S18 = false;

#line 61
    }

#line 61
    return _S18;
}


#line 61
float2 gripImagePixel_0(uint2 _S19, KernelContext_0 thread* kernelContext_2)
{

#line 61
    float4 d_0 = kernelContext_2->tile_0->destinationBounds_0;

#line 70
    if(((kernelContext_2->tile_0->reserved_0) & 1U) != 0U)
    {
        return float2(d_0.x + float(_S19.x) + 0.5f, d_0.y + float(_S19.y) + 0.5f);
    }
    return float2(d_0.x + float(_S19.x) + 0.5f, d_0.w - float(_S19.y) - 0.5f);
}


#line 74
float2 gripTexCoord_0(uint _S20, float2 _S21, KernelContext_0 thread* kernelContext_3)
{

#line 184
    if(_S20 >= 16U)
    {
        return float2(0.0f) ;
    }

    return float2(dot(kernelContext_3->tile_0->textures_0[_S20].u_0.xy, _S21) + kernelContext_3->tile_0->textures_0[_S20].u_0.z, dot(kernelContext_3->tile_0->textures_0[_S20].v_0.xy, _S21) + kernelContext_3->tile_0->textures_0[_S20].v_0.z);
}


#line 189
float4 gripLevels_0(float4 _S22, KernelContext_0 thread* kernelContext_4)
{

#line 189
    float4 _S23 = _S22;

#line 189
    int stage_0 = int(0);

#line 171
    for(;;)
    {

#line 171
        if(stage_0 < int(2))
        {
        }
        else
        {

#line 171
            break;
        }
        int l_0 = stage_0 * int(5);
        float4 _S24 = float4(0.00009999999747379f) ;
        float4 _S25 = mix(kernelContext_4->values_0->levels_0[l_0 + int(1)], kernelContext_4->values_0->levels_0[l_0 + int(3)], pow(saturate((_S23 - kernelContext_4->values_0->levels_0[l_0]) / max(kernelContext_4->values_0->levels_0[l_0 + int(2)] - kernelContext_4->values_0->levels_0[l_0], _S24)), float4(1.0f)  / max(kernelContext_4->values_0->levels_0[l_0 + int(4)], _S24)));

#line 171
        int _S26 = stage_0 + int(1);

#line 171
        _S23 = _S25;

#line 171
        stage_0 = _S26;

#line 171
    }

#line 177
    return _S23;
}


#line 46 "GripResources.slang"
[[kernel]] void fxGripKernel(uint3 tid_0 [[thread_position_in_grid]], GripTile_0 constant* tile_1 [[buffer(1)]], array<texture2d<float, access::sample>, int(3)> trail_1, ResourceValues_0 constant* values_1 [[buffer(0)]], texture2d<float, access::sample> curves_1 [[texture(4)]], packed_float2 device* points_1 [[buffer(2)]], texture2d<float, access::sample> source_2 [[texture(0)]], sampler bilinear_1 [[sampler(0)]], texture2d<float, access::read_write> destination_1 [[texture(5)]])
{

#line 46
    thread KernelContext_0 kernelContext_5;

#line 46
    (&kernelContext_5)->tile_0 = tile_1;

#line 46
    (&kernelContext_5)->trail_0 = trail_1;

#line 46
    (&kernelContext_5)->values_0 = values_1;

#line 46
    (&kernelContext_5)->curves_0 = curves_1;

#line 46
    (&kernelContext_5)->points_0 = points_1;

#line 46
    (&kernelContext_5)->source_1 = source_2;

#line 46
    (&kernelContext_5)->bilinear_0 = bilinear_1;

#line 46
    (&kernelContext_5)->destination_0 = destination_1;

    uint2 _S27 = tid_0.xy;

#line 48
    bool _S28 = gripInsideTile_0(_S27, &kernelContext_5);

#line 48
    if(!_S28)
    {
        return;
    }

#line 50
    float2 _S29 = gripImagePixel_0(_S27, &kernelContext_5);

#line 50
    float4 result_0;



    switch(MODE_0)
    {
    case int(1):
        {

#line 57
            int3 _S30 = int3(int(0), int(0), int(0));

#line 57
            result_0 = float4((((&kernelContext_5)->trail_0[int(0)]).read(vec<uint,2>(((_S30)).xy), uint(((_S30)).z))).x, (((&kernelContext_5)->trail_0[int(1)]).read(vec<uint,2>(((_S30)).xy), uint(((_S30)).z))).x, (((&kernelContext_5)->trail_0[int(2)]).read(vec<uint,2>(((_S30)).xy), uint(((_S30)).z))).x, (&kernelContext_5)->values_0->offsets_0[int(2)]);
            break;
        }
    case int(2):
        {

#line 60
            int3 _S31 = int3(int(0), int(0), int(0));

#line 60
            result_0 = float4((((&kernelContext_5)->curves_0).read(vec<uint,2>(((_S31)).xy), uint(((_S31)).z))).xy, float2(*((&kernelContext_5)->points_0+int(1))) );
            break;
        }
    case int(3):
        {

#line 61
            result_0 = (((&kernelContext_5)->source_1).sample(((&kernelContext_5)->bilinear_0), (float2(-1.0f, 0.5f)), level((0.0f))));


            break;
        }
    case int(4):
        {

#line 64
            float2 _S32 = gripTexCoord_0(0U, _S29, &kernelContext_5);

#line 64
            result_0 = gripSampleCubic_0((&kernelContext_5)->source_1, _S32);


            break;
        }
    case int(5):
        {

#line 69
            int3 _S33 = int3(int2(_S27), int(0));

#line 69
            float4 _S34 = gripLevels_0((((&kernelContext_5)->source_1).read(vec<uint,2>(((_S33)).xy), uint(((_S33)).z))), &kernelContext_5);

#line 69
            result_0 = _S34;
            break;
        }
    case int(6):
        {

#line 70
            result_0 = (&kernelContext_5)->values_0->clipBounds_0 * float4(float((&kernelContext_5)->values_0->hasClip_0)) ;


            break;
        }
    case int(7):
        {

#line 76
            int3 _S35 = int3(int2(_S27), int(0));

#line 76
            float4 straight_0 = gripStraight_0((((&kernelContext_5)->source_1).read(vec<uint,2>(((_S35)).xy), uint(((_S35)).z))));

#line 76
            result_0 = float4(straight_0.xy, gripPremultiplied_0(straight_0).zw);

            break;
        }
    default:
        {

#line 78
            result_0 = float4((&kernelContext_5)->values_0->cells_0[tid_0.x % 4U], 1.0f);



            break;
        }
    }

#line 84
    (&kernelContext_5)->destination_0.write(result_0,_S27);
    return;
}

