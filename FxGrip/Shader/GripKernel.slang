// GripKernel.slang
// Copyright © 2024 Belisoful All rights reserved.
//
// The kernel contract FxGrip and OfxGrip share. Introduced in FxGrip 0.1.0. A kernel imports this
// module, declares its globals, and defines one compute entry point. The framework binds the
// globals by role and name from the reflection JSON slangc emits, so the names in this module
// are part of the contract. GripTile has the layout of FxGrip's FxGripShaderTile, 560 bytes, and
// the framework fills both the same way. A kernel built before imageBounds joined the struct
// declares 544 bytes, and FxGrip still renders it.
//
// Build a kernel against this module with:
//   slangc -I <directory of this file> <kernel>.slang -target metal -entry <name> -stage compute
//          -line-directive-mode standard -reflection-json <kernel>.json -o <kernel>.metal
// FxGrip ships this file in FxGrip.framework/Resources, and Scripts/fxgrip-slang.sh runs the command.
module GripKernel;

/// The number of texture indexes a tile carries a coordinate map for.
public static const uint kGripTextureMapLimit = 16;

/// The flag in GripTile.reserved that says texel row 0 of the destination is its bottom row. Clear
/// → row 0 is the top row.
public static const uint kGripTileRowsAscend = 1;

/// An affine map from a destination pixel to a normalized coordinate in one texture.
/// u and v each hold the map's row as (x coefficient, y coefficient, constant, 0).
public struct GripTileMap
{
    public float4 u;
    public float4 v;
};

/// The destination tile.
/// - destinationBounds → the tile's bounds in destination pixel space as (left, bottom, right, top), y up.
/// - pixelScale → the destination's pixels per image-space unit along x and y; below 1 at a proxy resolution.
/// - textureCount → one more than the highest bound texture index.
/// - reserved → flags: kGripTileRowsAscend.
/// - textures → the coordinate map of each texture index below kGripTextureMapLimit.
/// - imageBounds → the bounds of the full destination image, in the space and order of destinationBounds.
public struct GripTile
{
    public float4 destinationBounds;
    public float2 pixelScale;
    public uint textureCount;
    public uint reserved;
    public GripTileMap textures[kGripTextureMapLimit];
    public float4 imageBounds;
};

/// The size of the destination tile in texels.
public uint2 gripTileSize(GripTile tile)
{
    float4 d = tile.destinationBounds;
    return uint2(uint(d.z - d.x), uint(d.w - d.y));
}

/// True when a texel lies inside the destination tile. The framework dispatches whole
/// threadgroups, so a kernel returns early when this is false.
public bool gripInsideTile(GripTile tile, uint2 texel)
{
    uint2 size = gripTileSize(tile);
    return texel.x < size.x && texel.y < size.y;
}

/// The center of a destination texel in destination pixel space, y up. This is the space of the
/// tile's destinationBounds and of the fragment path's imagePixel. Texel row 0 is the top row
/// unless the tile sets kGripTileRowsAscend.
public float2 gripImagePixel(GripTile tile, uint2 texel)
{
    float4 d = tile.destinationBounds;
    if ((tile.reserved & kGripTileRowsAscend) != 0)
    {
        return float2(d.x + float(texel.x) + 0.5, d.y + float(texel.y) + 0.5);
    }
    return float2(d.x + float(texel.x) + 0.5, d.w - float(texel.y) - 0.5);
}

/// The position of `imagePixel` in the full destination image, 0 through 1 along x and y, y up.
public float2 gripImageCoord(GripTile tile, float2 imagePixel)
{
    float4 b = tile.imageBounds;
    return (imagePixel - b.xy) / max(b.zw - b.xy, float2(1.0));
}

/// The part of the pixel at `imagePixel` a rectangle covers, 0 through 1. `corner` and
/// `oppositeCorner` are any two opposite corners in destination pixel space.
public float gripRect(float2 imagePixel, float2 corner, float2 oppositeCorner)
{
    float2 low = max(imagePixel - 0.5, min(corner, oppositeCorner));
    float2 high = min(imagePixel + 0.5, max(corner, oppositeCorner));
    float2 overlap = max(high - low, float2(0.0));
    return overlap.x * overlap.y;
}

/// The part of the pixel at `imagePixel` an ellipse covers, 0 through 1. `center` and `radii` are in
/// destination pixels. A radius of 0 or less covers nothing.
public float gripEllipse(float2 imagePixel, float2 center, float2 radii)
{
    float2 r = max(radii, float2(1.0e-3));
    float2 unit = (imagePixel - center) / r;
    float reach = length(unit);
    float slope = length(unit / r);
    float distance = slope > 0.0 ? reach * (reach - 1.0) / slope : -min(r.x, r.y);
    return saturate(0.5 - distance) * saturate(2.0 * min(radii.x, radii.y));
}

/// The part of the pixel at `imagePixel` a circle covers, 0 through 1.
public float gripCircle(float2 imagePixel, float2 center, float radius)
{
    return gripEllipse(imagePixel, center, float2(radius));
}

/// A premultiplied color divided by its alpha. A color with no alpha gives 0.
public float4 gripStraight(float4 color)
{
    return color.a > 0.0 ? float4(color.rgb / color.a, color.a) : float4(0.0);
}

/// A straight color multiplied by its alpha.
public float4 gripPremultiplied(float4 color)
{
    return float4(color.rgb * color.a, color.a);
}

/// The weights of the four texels of a Catmull-Rom curve, `t` of the way from the second to the third.
float4 cubicWeights(float t)
{
    float t2 = t * t;
    float t3 = t2 * t;
    return float4(-0.5 * t3 + t2 - 0.5 * t, 1.5 * t3 - 2.5 * t2 + 1.0, -1.5 * t3 + 2.0 * t2 + 0.5 * t, 0.5 * t3 - 0.5 * t2);
}

/// The texture at a normalized coordinate, read through 16 texels with Catmull-Rom weights. A texel
/// outside the texture is transparent black. The reach is 2 texels.
public float4 gripSampleCubic(Texture2D<float4> source, float2 texCoord)
{
    uint width;
    uint height;
    source.GetDimensions(width, height);
    float2 place = texCoord * float2(float(width), float(height)) - 0.5;
    float2 nearest = round(place);
    if (abs(place.x - nearest.x) < 1.0e-3)
    {
        place.x = nearest.x;
    }
    if (abs(place.y - nearest.y) < 1.0e-3)
    {
        place.y = nearest.y;
    }
    float2 start = floor(place);
    float4 wx = cubicWeights(place.x - start.x);
    float4 wy = cubicWeights(place.y - start.y);
    float4 sum = float4(0.0);
    for (int row = 0; row < 4; row++)
    {
        for (int column = 0; column < 4; column++)
        {
            int2 texel = int2(start) + int2(column - 1, row - 1);
            if (texel.x >= 0 && texel.y >= 0 && texel.x < int(width) && texel.y < int(height))
            {
                sum += source.Load(int3(texel, 0)) * wx[column] * wy[row];
            }
        }
    }
    return sum;
}

/// A color through the ten levels of a histogram parameter: black in, black out, white in, white out, and
/// gamma of each channel, then the same five that red, green, and blue share.
public float4 gripLevels(float4 color, float4 levels[10])
{
    for (int stage = 0; stage < 2; stage++)
    {
        int l = stage * 5;
        float4 level = saturate((color - levels[l]) / max(levels[l + 2] - levels[l], float4(1.0e-4)));
        color = lerp(levels[l + 1], levels[l + 3], pow(level, 1.0 / max(levels[l + 4], float4(1.0e-4))));
    }
    return color;
}

/// The normalized coordinate in texture `index` of the destination pixel at `imagePixel`.
/// `index` is the texture's binding index. An index at or past kGripTextureMapLimit maps to (0, 0).
public float2 gripTexCoord(GripTile tile, uint index, float2 imagePixel)
{
    if (index >= kGripTextureMapLimit)
    {
        return float2(0.0);
    }
    GripTileMap map = tile.textures[index];
    return float2(dot(map.u.xy, imagePixel) + map.u.z, dot(map.v.xy, imagePixel) + map.v.z);
}
