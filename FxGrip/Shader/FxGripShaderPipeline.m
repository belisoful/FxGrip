/*!
	@file       FxGripShaderPipeline.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripShaderPipeline
	@abstract   Implements the shader value snapshot, the reflected uniform layout, and the render pipeline.
	@discussion Introduced in FxGrip 0.1.0. The pipeline compiles the prelude and the source per device,
	            specializes the fragment function per constant signature, reflects the uniform struct,
	            and encodes the conversion, shader, and conversion-back passes into one command buffer.
	            The build cache, the converter, and the tile and value helpers are shared with the
	            kernel pipeline through FxGripShaderPipelineInternal.h.
*/

#import "FxGripShaderPipeline.h"
#import "FxGripShaderPipelineInternal.h"
#import "FxGripShaderTextureTable.h"
#import "FxGripShaderPasses.h"
#import "FxGripKernelLayout.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripColorGamut.h"
#import "FxGripRect.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"
#import <os/lock.h>
#import <simd/simd.h>

/*! The fragment function the prelude supplies for the primaries conversion passes. */
#define kFxGripShaderConvertFunctionName	@"fxGripShaderConvertFragment"

/*! The key under which FxGripShaderValues archives its components. */
#define kFxGripShaderValuesComponentsKey	@"components"

/*! The key under which FxGripShaderValues archives the components of its arrays. */
#define kFxGripShaderValuesArraysKey		@"arrays"

/*! The key under which FxGripShaderValues archives its bytes. */
#define kFxGripShaderValuesDataKey			@"data"

_Static_assert(offsetof(FxGripShaderTile, imageBounds) == kFxGripKernelTileLengthWithoutImageBounds, "FxGripShaderTile starts with the GripTile that preceded imageBounds");
_Static_assert(sizeof(FxGripShaderTile) == kFxGripKernelTileLength, "FxGripShaderTile matches the prelude and GripTile in GripKernel.slang");

/*! The conversion pass uniform; matches FxGripShaderConversion in the prelude. */
typedef struct {
	simd_float3x3 matrix;
	uint32_t gamma;
} FxGripShaderConversion;

static NSString * const FxGripShaderPrelude =
	@"#include <metal_stdlib>\n"
	@"using namespace metal;\n"
	@"\n"
	@"#define FXGRIP_SHADER_TEXTURE_MAP_LIMIT 16\n"
	@"#define FXGRIP_SHADER_TILE_ROWS_ASCEND 1u\n"
	@"\n"
	@"struct FxGripShaderVertexOut {\n"
	@"    float4 position [[position]];\n"
	@"    float2 texCoord;\n"
	@"    float2 imagePixel;\n"
	@"};\n"
	@"\n"
	@"struct FxGripShaderTextureMap {\n"
	@"    float4 u;\n"
	@"    float4 v;\n"
	@"};\n"
	@"\n"
	@"struct FxGripShaderTile {\n"
	@"    float4 destinationBounds;\n"
	@"    float2 pixelScale;\n"
	@"    uint textureCount;\n"
	@"    uint reserved;\n"
	@"    FxGripShaderTextureMap textures[FXGRIP_SHADER_TEXTURE_MAP_LIMIT];\n"
	@"    float4 imageBounds;\n"
	@"};\n"
	@"\n"
	@"struct FxGripShaderConversion {\n"
	@"    float3x3 matrix;\n"
	@"    uint gamma;\n"
	@"};\n"
	@"\n"
	@"[[maybe_unused]] static inline float2 fxGripShaderTexCoord(constant FxGripShaderTile &tile, uint index, float2 imagePixel)\n"
	@"{\n"
	@"    if (index >= FXGRIP_SHADER_TEXTURE_MAP_LIMIT) {\n"
	@"        return float2(0.0);\n"
	@"    }\n"
	@"    FxGripShaderTextureMap map = tile.textures[index];\n"
	@"    return float2(dot(map.u.xy, imagePixel) + map.u.z, dot(map.v.xy, imagePixel) + map.v.z);\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float2 fxGripShaderImageCoord(constant FxGripShaderTile &tile, float2 imagePixel)\n"
	@"{\n"
	@"    float4 b = tile.imageBounds;\n"
	@"    return (imagePixel - b.xy) / max(b.zw - b.xy, float2(1.0));\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float fxGripShaderRect(float2 imagePixel, float2 corner, float2 oppositeCorner)\n"
	@"{\n"
	@"    float2 low = max(imagePixel - 0.5, min(corner, oppositeCorner));\n"
	@"    float2 high = min(imagePixel + 0.5, max(corner, oppositeCorner));\n"
	@"    float2 overlap = max(high - low, float2(0.0));\n"
	@"    return overlap.x * overlap.y;\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float fxGripShaderEllipse(float2 imagePixel, float2 center, float2 radii)\n"
	@"{\n"
	@"    float2 r = max(radii, float2(1.0e-3));\n"
	@"    float2 unit = (imagePixel - center) / r;\n"
	@"    float reach = length(unit);\n"
	@"    float slope = length(unit / r);\n"
	@"    float distance = slope > 0.0 ? reach * (reach - 1.0) / slope : -min(r.x, r.y);\n"
	@"    return saturate(0.5 - distance) * saturate(2.0 * min(radii.x, radii.y));\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float fxGripShaderCircle(float2 imagePixel, float2 center, float radius)\n"
	@"{\n"
	@"    return fxGripShaderEllipse(imagePixel, center, float2(radius));\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float4 fxGripShaderStraight(float4 color)\n"
	@"{\n"
	@"    return color.a > 0.0 ? float4(color.rgb / color.a, color.a) : float4(0.0);\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float4 fxGripShaderPremultiplied(float4 color)\n"
	@"{\n"
	@"    return float4(color.rgb * color.a, color.a);\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float4 fxGripShaderCubicWeights(float t)\n"
	@"{\n"
	@"    float t2 = t * t;\n"
	@"    float t3 = t2 * t;\n"
	@"    return float4(-0.5 * t3 + t2 - 0.5 * t, 1.5 * t3 - 2.5 * t2 + 1.0, -1.5 * t3 + 2.0 * t2 + 0.5 * t, 0.5 * t3 - 0.5 * t2);\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float4 fxGripShaderSampleCubic(texture2d<float> source, float2 texCoord)\n"
	@"{\n"
	@"    constexpr sampler texels(filter::nearest, address::clamp_to_zero, coord::pixel);\n"
	@"    float2 place = texCoord * float2(source.get_width(), source.get_height()) - 0.5;\n"
	@"    float2 nearest = round(place);\n"
	@"    place = select(place, nearest, abs(place - nearest) < 1.0e-3);\n"
	@"    float2 base = floor(place);\n"
	@"    float4 wx = fxGripShaderCubicWeights(place.x - base.x);\n"
	@"    float4 wy = fxGripShaderCubicWeights(place.y - base.y);\n"
	@"    float4 sum = 0.0;\n"
	@"    for (int row = 0; row < 4; row++) {\n"
	@"        for (int column = 0; column < 4; column++) {\n"
	@"            sum += source.sample(texels, base + float2(column, row) - 0.5, level(0.0)) * wx[column] * wy[row];\n"
	@"        }\n"
	@"    }\n"
	@"    return sum;\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static inline float4 fxGripShaderLevels(float4 color, constant float4 *levels)\n"
	@"{\n"
	@"    for (int stage = 0; stage < 2; stage++) {\n"
	@"        constant float4 *l = levels + stage * 5;\n"
	@"        float4 level = saturate((color - l[0]) / max(l[2] - l[0], float4(1.0e-4)));\n"
	@"        color = mix(l[1], l[3], pow(level, 1.0 / max(l[4], float4(1.0e-4))));\n"
	@"    }\n"
	@"    return color;\n"
	@"}\n"
	@"\n"
	@"vertex FxGripShaderVertexOut fxGripShaderVertex(uint vertexID [[vertex_id]],\n"
	@"                                                constant FxGripShaderTile &tile [[buffer(0)]])\n"
	@"{\n"
	@"    float2 corner = float2(float(vertexID & 1u), float(vertexID >> 1u));\n"
	@"    float4 d = tile.destinationBounds;\n"
	@"    float2 rows = (tile.reserved & FXGRIP_SHADER_TILE_ROWS_ASCEND) != 0u ? d.yw : d.wy;\n"
	@"    float2 imagePixel = float2(mix(d.x, d.z, corner.x), mix(rows.x, rows.y, corner.y));\n"
	@"    FxGripShaderVertexOut out;\n"
	@"    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);\n"
	@"    out.imagePixel = imagePixel;\n"
	@"    out.texCoord = fxGripShaderTexCoord(tile, 0u, imagePixel);\n"
	@"    return out;\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static float3 fxGripShaderDecodeGamma(float3 v)\n"
	@"{\n"
	@"    float3 a = abs(v);\n"
	@"    return sign(v) * select(pow((a + 0.055) / 1.055, 2.4), a / 12.92, a <= 0.04045);\n"
	@"}\n"
	@"\n"
	@"[[maybe_unused]] static float3 fxGripShaderEncodeGamma(float3 v)\n"
	@"{\n"
	@"    float3 a = abs(v);\n"
	@"    return sign(v) * select(1.055 * pow(a, 1.0 / 2.4) - 0.055, a * 12.92, a <= 0.0031308);\n"
	@"}\n"
	@"\n"
	@"fragment float4 fxGripShaderConvertFragment(FxGripShaderVertexOut in [[stage_in]],\n"
	@"                                            texture2d<float, access::read> source [[texture(0)]],\n"
	@"                                            constant FxGripShaderConversion &conversion [[buffer(0)]])\n"
	@"{\n"
	@"    float4 color = source.read(uint2(in.position.xy));\n"
	@"    if (conversion.gamma == 0u) {\n"
	@"        return float4(conversion.matrix * color.rgb, color.a);\n"
	@"    }\n"
	@"    float3 rgb = color.a > 0.0 ? color.rgb / color.a : color.rgb;\n"
	@"    rgb = fxGripShaderEncodeGamma(conversion.matrix * fxGripShaderDecodeGamma(rgb));\n"
	@"    return float4(rgb * color.a, color.a);\n"
	@"}\n"
	@"\n"
	@"#line 1\n";

NSUInteger FxGripShaderComponentCountForType(FxParameterType type)
{
	switch (type) {
		case FxParameterType_Float:
		case FxParameterType_Percent:
		case FxParameterType_Angle:
		case FxParameterType_Int:
		case FxParameterType_Menu:
		case FxParameterType_Toggle:
		case FxParameterType_Switch:
			return 1;
		case FxParameterType_Point:
			return 2;
		case FxParameterType_RGB:
			return 3;
		case FxParameterType_RGBA:
			return 4;
		default:
			return 0;
	}
}

BOOL FxGripShaderScalarType(MTLDataType type, MTLDataType *scalar, NSUInteger *count)
{
	static const struct { MTLDataType first; MTLDataType scalar; } families[] = {
		{ MTLDataTypeFloat, MTLDataTypeFloat },
		{ MTLDataTypeHalf, MTLDataTypeHalf },
		{ MTLDataTypeInt, MTLDataTypeInt },
		{ MTLDataTypeUInt, MTLDataTypeUInt },
		{ MTLDataTypeShort, MTLDataTypeShort },
		{ MTLDataTypeUShort, MTLDataTypeUShort },
		{ MTLDataTypeChar, MTLDataTypeChar },
		{ MTLDataTypeUChar, MTLDataTypeUChar },
		{ MTLDataTypeBool, MTLDataTypeBool },
	};
	// Each family is four consecutive enumerators: the scalar, then its 2-, 3-, and 4-vectors.
	for (size_t index = 0; index < sizeof(families) / sizeof(families[0]); index++) {
		if (type >= families[index].first && type < families[index].first + 4) {
			*scalar = families[index].scalar;
			*count = (NSUInteger)(type - families[index].first) + 1;
			return YES;
		}
	}
	return NO;
}

static NSUInteger FxGripShaderScalarSize(MTLDataType scalar)
{
	switch (scalar) {
		case MTLDataTypeFloat:
		case MTLDataTypeInt:
		case MTLDataTypeUInt:
			return 4;
		case MTLDataTypeHalf:
		case MTLDataTypeShort:
		case MTLDataTypeUShort:
			return 2;
		default:
			return 1;
	}
}

static double FxGripShaderRoundedClamped(double value, double minimum, double maximum)
{
	if (isnan(value)) {
		return 0.0;
	}
	return fmin(fmax(round(value), minimum), maximum);
}

static void FxGripShaderWriteScalar(MTLDataType scalar, double value, uint8_t *destination)
{
	switch (scalar) {
		case MTLDataTypeFloat: {
			float stored = (float)value;
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeHalf: {
			__fp16 stored = (__fp16)value;
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeInt: {
			int32_t stored = (int32_t)FxGripShaderRoundedClamped(value, INT32_MIN, INT32_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeUInt: {
			uint32_t stored = (uint32_t)FxGripShaderRoundedClamped(value, 0, UINT32_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeShort: {
			int16_t stored = (int16_t)FxGripShaderRoundedClamped(value, INT16_MIN, INT16_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeUShort: {
			uint16_t stored = (uint16_t)FxGripShaderRoundedClamped(value, 0, UINT16_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeChar: {
			int8_t stored = (int8_t)FxGripShaderRoundedClamped(value, INT8_MIN, INT8_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		case MTLDataTypeUChar: {
			uint8_t stored = (uint8_t)FxGripShaderRoundedClamped(value, 0, UINT8_MAX);
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
		default: {
			uint8_t stored = (value != 0.0) ? 1 : 0;
			memcpy(destination, &stored, sizeof(stored));
			break;
		}
	}
}

void FxGripShaderWriteComponents(MTLDataType scalar, NSUInteger count, NSArray<NSNumber *> *components, uint8_t *destination)
{
	NSUInteger size = FxGripShaderScalarSize(scalar);
	NSUInteger written = MIN(count, components.count);
	for (NSUInteger index = 0; index < written; index++) {
		FxGripShaderWriteScalar(scalar, components[index].doubleValue, destination + index * size);
	}
}

void FxGripShaderWriteValue(FxGripShaderValues *values, NSString *key, MTLDataType scalar, NSUInteger count, NSUInteger arrayLength, NSUInteger stride, uint8_t *destination)
{
	if (arrayLength == 0) {
		FxGripShaderWriteComponents(scalar, count, [values componentsForKey:key], destination);
		return;
	}
	NSArray<NSNumber *> *components = [values arrayComponentsForKey:key];
	for (NSUInteger element = 0; element < arrayLength && element * count < components.count; element++) {
		NSRange range = NSMakeRange(element * count, MIN(count, components.count - element * count));
		FxGripShaderWriteComponents(scalar, count, [components subarrayWithRange:range], destination + element * stride);
	}
}

NSUInteger FxGripShaderBoundComponentCount(FxGripShaderMetadata *metadata, NSString *key)
{
	FxParameterType type = [metadata bindingTypeForKey:key];
	return type == FxParameterType_Histogram ? 4 : FxGripShaderComponentCountForType(type);
}

id<MTLBuffer> _Nullable FxGripShaderDataBuffer(FxGripShaderValues *values, NSString *key, NSUInteger minimumLength, id<MTLDevice> device)
{
	NSData *data = [values dataForKey:key];
	NSUInteger length = MAX(MAX(data.length, minimumLength), (NSUInteger)16);
	id<MTLBuffer> buffer = NARC_AUTORELEASE([device newBufferWithLength:length options:MTLResourceStorageModeShared]);
	if (buffer == nil) {
		return nil;
	}
	memset(buffer.contents, 0, length);
	[data getBytes:buffer.contents length:data.length];
	return buffer;
}

BOOL FxGripShaderFxColorPrimaries(FxGripShaderPrimaries primaries, FxColorPrimaries *colorPrimaries)
{
	switch (primaries) {
		case FxGripShaderPrimariesRec709:
			*colorPrimaries = kFxColorPrimaries_Rec709;
			return YES;
		case FxGripShaderPrimariesRec2020:
			*colorPrimaries = kFxColorPrimaries_Rec2020;
			return YES;
		default:
			return NO;
	}
}

static FxPoint2D FxGripShaderTransformPoint(FxMatrix44 *_Nullable matrix, FxPoint2D point)
{
	return matrix != nil ? [matrix transform2DPoint:point] : point;
}

/*! True when the pixel y of the tile increases downward: the host declares a top-left origin, and the pixel
	transform mirrors the image. Motion and Final Cut Pro deliver the image of an image well this way. */
BOOL FxGripShaderIsLeftHanded(FxImageTile *tile)
{
	FxMatrix44 *transform = tile.pixelTransform;
	if (tile.imageOrigin != kFxImageOrigin_TOP_LEFT || transform == nil) {
		return NO;
	}
	FxPoint2D origin = [transform transform2DPoint:(FxPoint2D){ 0.0, 0.0 }];
	FxPoint2D right = [transform transform2DPoint:(FxPoint2D){ 1.0, 0.0 }];
	FxPoint2D up = [transform transform2DPoint:(FxPoint2D){ 0.0, 1.0 }];
	return (right.x - origin.x) * (up.y - origin.y) - (right.y - origin.y) * (up.x - origin.x) < 0.0;
}

/*! True when row 0 of the tile's texture holds the lowest y of its pixel space. */
BOOL FxGripShaderRowsAscend(FxImageTile *tile)
{
	return tile.imageOrigin != kFxImageOrigin_TOP_LEFT || FxGripShaderIsLeftHanded(tile);
}

/*! The map between the host's pixel space of a destination and the shader's, where y always increases upward.
	A left-handed image is mirrored within its own bounds. The map is its own inverse. */
static CGAffineTransform FxGripShaderPixelMirror(FxImageTile *destinationImage)
{
	if (!FxGripShaderIsLeftHanded(destinationImage)) {
		return CGAffineTransformIdentity;
	}
	FxRect image = destinationImage.imagePixelBounds;
	return CGAffineTransformMake(1.0, 0.0, 0.0, -1.0, 0.0, (double)image.bottom + (double)image.top);
}

static simd_float4 FxGripShaderMirroredBounds(FxRect bounds, CGAffineTransform mirror)
{
	CGRect rect = CGRectApplyAffineTransform(CGRectMake(bounds.left, bounds.bottom, (double)bounds.right - bounds.left, (double)bounds.top - bounds.bottom), mirror);
	return simd_make_float4((float)CGRectGetMinX(rect), (float)CGRectGetMinY(rect), (float)CGRectGetMaxX(rect), (float)CGRectGetMaxY(rect));
}

/*! The map from destination pixels to the normalized coordinate of a texture covering bounds in its own pixel space.
	A destination pixel goes through destinationMirror to the host's pixel space, to image space through the
	destination's inverse pixel transform, then to the
	texture's pixel space through texturePixelTransform. placement leads from the texture's image space to where
	the output shows it, and one with no area maps every pixel outside. Three sample points give the affine map exactly.
	With rowsAscend, texture row 0 holds the lowest pixel y; otherwise it holds the highest. */
static FxGripShaderTextureMap FxGripShaderMakeTextureMap(CGAffineTransform destinationMirror,
														 FxMatrix44 *_Nullable destinationInverse,
														 FxMatrix44 *_Nullable texturePixelTransform,
														 CGAffineTransform placement,
														 FxRect bounds,
														 BOOL rowsAscend)
{
	if (placement.a * placement.d - placement.b * placement.c == 0.0) {
		simd_float4 outside = simd_make_float4(0.0f, 0.0f, -1.0f, 0.0f);
		return (FxGripShaderTextureMap){ outside, outside };
	}
	CGAffineTransform inversePlacement = CGAffineTransformInvert(placement);
	const FxPoint2D samples[3] = { { 0.0, 0.0 }, { 1.0, 0.0 }, { 0.0, 1.0 } };
	double width = MAX((double)(bounds.right - bounds.left), 1.0);
	double height = MAX((double)(bounds.top - bounds.bottom), 1.0);
	simd_double2 coordinates[3];
	for (int index = 0; index < 3; index++) {
		FxPoint2D image = CGPointApplyAffineTransform(
			FxGripShaderTransformPoint(destinationInverse, CGPointApplyAffineTransform(samples[index], destinationMirror)), inversePlacement);
		FxPoint2D pixel = FxGripShaderTransformPoint(texturePixelTransform, image);
		double row = rowsAscend ? pixel.y - bounds.bottom : bounds.top - pixel.y;
		coordinates[index] = simd_make_double2((pixel.x - bounds.left) / width, row / height);
	}
	FxGripShaderTextureMap map;
	map.u = simd_make_float4((float)(coordinates[1].x - coordinates[0].x), (float)(coordinates[2].x - coordinates[0].x), (float)coordinates[0].x, 0.0f);
	map.v = simd_make_float4((float)(coordinates[1].y - coordinates[0].y), (float)(coordinates[2].y - coordinates[0].y), (float)coordinates[0].y, 0.0f);
	return map;
}

simd_float2 FxGripShaderPixelScale(FxMatrix44 *_Nullable pixelTransform)
{
	FxPoint2D origin = FxGripShaderTransformPoint(pixelTransform, (FxPoint2D){ 0.0, 0.0 });
	FxPoint2D x = FxGripShaderTransformPoint(pixelTransform, (FxPoint2D){ 1.0, 0.0 });
	FxPoint2D y = FxGripShaderTransformPoint(pixelTransform, (FxPoint2D){ 0.0, 1.0 });
	return simd_make_float2((float)hypot(x.x - origin.x, x.y - origin.y), (float)hypot(y.x - origin.x, y.y - origin.y));
}

/*! A tile whose destination and every texture map cover the same texture-sized rectangle, for the conversion passes. */
static FxGripShaderTile FxGripShaderTextureTile(id<MTLTexture> texture)
{
	FxRect bounds = { 0, 0, (SInt32)texture.width, (SInt32)texture.height };
	FxGripShaderTile tile = { 0 };
	tile.destinationBounds = simd_make_float4(bounds.left, bounds.bottom, bounds.right, bounds.top);
	tile.imageBounds = tile.destinationBounds;
	tile.pixelScale = simd_make_float2(1.0f, 1.0f);
	tile.textureCount = 1;
	tile.textures[0] = FxGripShaderMakeTextureMap(CGAffineTransformIdentity, nil, nil, CGAffineTransformIdentity, bounds, NO);
	return tile;
}

FxGripShaderTile FxGripShaderMakeTile(FxGripShaderGeometry geometry,
									  NSDictionary<NSNumber *, FxImageTile *> *boundTiles,
									  NSUInteger textureCount,
									  simd_float2 pixelScale)
{
	FxImageTile *destinationImage = geometry.destinationImage;
	FxRect destinationBounds = destinationImage.tilePixelBounds;
	FxGripShaderTile tile = { 0 };
	CGAffineTransform mirror = FxGripShaderPixelMirror(destinationImage);
	tile.destinationBounds = FxGripShaderMirroredBounds(destinationBounds, mirror);
	tile.imageBounds = FxGripShaderMirroredBounds(destinationImage.imagePixelBounds, mirror);
	tile.pixelScale = pixelScale;
	tile.textureCount = (uint32_t)textureCount;
	BOOL rowsAscend = FxGripShaderRowsAscend(destinationImage);
	// The mirror reverses the row order in the shader's pixel space.
	tile.reserved = rowsAscend && CGAffineTransformIsIdentity(mirror) ? kFxGripShaderTileRowsAscend : 0;
	FxGripShaderTextureMap destinationMap = FxGripShaderMakeTextureMap(mirror, nil, nil, CGAffineTransformIdentity, destinationBounds, rowsAscend);
	for (NSUInteger index = 0; index < kFxGripShaderTextureMapLimit; index++) {
		FxImageTile *textureTile = boundTiles[@(index)];
		if (textureTile == nil) {
			tile.textures[index] = destinationMap;
			continue;
		}
		CGAffineTransform placement = CGAffineTransformIdentity;
		FxGripShaderPlacementOfTile(geometry, textureTile, &placement);
		tile.textures[index] = FxGripShaderMakeTextureMap(mirror, destinationImage.inversePixelTransform, textureTile.pixelTransform, placement,
														  textureTile.tilePixelBounds, FxGripShaderRowsAscend(textureTile));
	}
	return tile;
}

FxGripShaderTile FxGripShaderMakeRegionTile(FxImageTile *destinationImage, FxImageTile *regionTile, FxRect region)
{
	FxGripShaderGeometry geometry = { .destinationImage = destinationImage };
	FxGripShaderTile tile = FxGripShaderMakeTile(geometry, @{}, 1, FxGripShaderPixelScale(destinationImage.pixelTransform));
	tile.textures[0] = FxGripShaderMakeTextureMap(FxGripShaderPixelMirror(destinationImage), destinationImage.inversePixelTransform, regionTile.pixelTransform,
												  CGAffineTransformIdentity, region, FxGripShaderRowsAscend(regionTile));
	return tile;
}

CGRect FxGripShaderPixelRectForImageRect(CGRect rect, FxImageTile *destinationImage)
{
	CGAffineTransform mirror = FxGripShaderPixelMirror(destinationImage);
	CGRect pixels = CGRectNull;
	for (int corner = 0; corner < 4; corner++) {
		CGPoint point = CGPointMake((corner & 1) != 0 ? CGRectGetMaxX(rect) : CGRectGetMinX(rect), (corner & 2) != 0 ? CGRectGetMaxY(rect) : CGRectGetMinY(rect));
		point = CGPointApplyAffineTransform(FxGripShaderTransformPoint(destinationImage.pixelTransform, point), mirror);
		pixels = CGRectUnion(pixels, CGRectMake(point.x, point.y, 0.0, 0.0));
	}
	return pixels;
}

NSString *FxGripShaderBindingLabel(NSDictionary *record)
{
	NSNumber *parameterID = record[kFxParameterProperty_Id];
	if (record[kFxGripShaderProperty_Offset] != nil && parameterID == nil) {
		return [NSString stringWithFormat:@"frame \"%@\"", record[kFxGripShaderProperty_Key]];
	}
	if (parameterID == nil) {
		return [NSString stringWithFormat:@"value \"%@\"", record[kFxGripShaderProperty_Key]];
	}
	return [NSString stringWithFormat:@"parameter %d", parameterID.intValue];
}

NSString *FxGripShaderElementLabel(NSUInteger elements)
{
	return elements == 0 ? @"one value" : [NSString stringWithFormat:@"an array of %lu", (unsigned long)elements];
}

BOOL FxGripShaderBindsTexture(FxGripShaderMetadata *metadata, NSString *name)
{
	return [metadata frameForKey:name] != nil || [metadata bindingForKey:name] != nil || [metadata.textureKeys containsObject:name];
}

NSString *FxGripShaderTextureBindingProblem(FxGripShaderMetadata *metadata, NSString *name, NSUInteger arrayLength)
{
	NSDictionary *frame = [metadata frameForKey:name];
	NSDictionary *record = frame ?: [metadata bindingForKey:name];
	if (!FxGripShaderBindsTexture(metadata, name)) {
		return nil;
	}
	FxParameterType type = [metadata bindingTypeForKey:name];
	if (frame == nil && record != nil && type != FxParameterType_ImageRef && type != FxParameterType_Gradient) {
		return [NSString stringWithFormat:@"The texture \"%@\" names %@, whose type binds to no texture.", name, FxGripShaderBindingLabel(record)];
	}
	id offset = frame[kFxGripShaderProperty_Offset];
	NSUInteger elements = [offset isKindOfClass:NSString.class] ? [metadata elementCountForKey:offset] : 0;
	// Reflection reports a length of 1 for a texture that is no array.
	if (MAX(elements, (NSUInteger)1) != MAX(arrayLength, (NSUInteger)1)) {
		return [NSString stringWithFormat:@"The texture \"%@\" is %@ and %@ binds %@.", name, FxGripShaderElementLabel(arrayLength > 1 ? arrayLength : 0),
				record != nil ? FxGripShaderBindingLabel(record) : @"the metadata", FxGripShaderElementLabel(elements)];
	}
	return nil;
}

/*! Every record that may bind a shader symbol: the parameters, then the values. */
static NSArray<NSDictionary *> *FxGripShaderBindings(FxGripShaderMetadata *metadata)
{
	return [metadata.allParameters arrayByAddingObjectsFromArray:metadata.values];
}

NSArray<NSString *> *FxGripShaderConstantKeys(FxGripShaderMetadata *metadata)
{
	NSMutableArray<NSString *> *constantKeys = [NSMutableArray array];
	for (NSDictionary *record in FxGripShaderBindings(metadata)) {
		if ([record[kFxGripShaderProperty_Constant] boolValue]) {
			[constantKeys addObject:record[kFxGripShaderProperty_Key]];
		}
	}
	return [constantKeys sortedArrayUsingSelector:@selector(compare:)];
}

NSSet<NSString *> *FxGripShaderPixelUnitKeys(FxGripShaderMetadata *metadata)
{
	NSMutableSet<NSString *> *pixelUnitKeys = [NSMutableSet set];
	for (NSDictionary *record in FxGripShaderBindings(metadata)) {
		if ([record[kFxGripShaderProperty_PixelUnits] boolValue]) {
			[pixelUnitKeys addObject:record[kFxGripShaderProperty_Key]];
		}
	}
	return pixelUnitKeys;
}

NSString *FxGripShaderConstantSignature(NSArray<NSString *> *constantKeys, FxGripShaderValues *values)
{
	NSMutableArray<NSString *> *entries = [NSMutableArray arrayWithCapacity:constantKeys.count];
	for (NSString *key in constantKeys) {
		NSMutableArray<NSString *> *components = [NSMutableArray array];
		for (NSNumber *component in [values componentsForKey:key]) {
			[components addObject:[NSString stringWithFormat:@"%.17g", component.doubleValue]];
		}
		[entries addObject:[NSString stringWithFormat:@"%@=%@", key, [components componentsJoinedByString:@","]]];
	}
	return [entries componentsJoinedByString:@";"];
}

FxGripShaderValues *FxGripShaderValuesInPixels(FxGripShaderGeometry geometry, NSSet<NSString *> *pixelUnitKeys, float pixelScale)
{
	FxGripShaderValues *values = geometry.values;
	if (pixelUnitKeys.count == 0) {
		return values;
	}
	FxGripShaderValues *scaled = NARC_AUTORELEASE([values copy]);
	for (NSString *key in pixelUnitKeys) {
		if ([geometry.metadata bindingTypeForKey:key] == FxParameterType_Point) {
			CGPoint point = CGPointZero;
			if (FxGripShaderImagePoint(geometry, key, &point)) {
				point = FxGripShaderTransformPoint(geometry.destinationImage.pixelTransform, point);
				point = CGPointApplyAffineTransform(point, FxGripShaderPixelMirror(geometry.destinationImage));
				[scaled setComponents:@[@(point.x), @(point.y)] forKey:key];
			}
			continue;
		}
		NSMutableArray<NSNumber *> *components = [NSMutableArray array];
		for (NSNumber *component in [values componentsForKey:key]) {
			[components addObject:@(component.doubleValue * pixelScale)];
		}
		[scaled setComponents:components forKey:key];
	}
	return scaled;
}

id<MTLTexture> _Nullable FxGripShaderEmptyTexture(id<MTLDevice> device)
{
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
																						  width:1
																						 height:1
																					  mipmapped:NO];
	id<MTLTexture> texture = NARC_AUTORELEASE([device newTextureWithDescriptor:descriptor]);
	const uint8_t transparent[4] = { 0, 0, 0, 0 };
	[texture replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:transparent bytesPerRow:sizeof(transparent)];
	return texture;
}

id<MTLTexture> _Nullable FxGripShaderIntermediateTexture(id<MTLTexture> texture, MTLTextureUsage usage, id<MTLDevice> device)
{
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:texture.pixelFormat
																						  width:texture.width
																						 height:texture.height
																					  mipmapped:NO];
	descriptor.usage = usage;
	descriptor.storageMode = MTLStorageModePrivate;
	return NARC_AUTORELEASE([device newTextureWithDescriptor:descriptor]);
}

id<MTLRenderCommandEncoder> FxGripShaderRenderEncoder(id<MTLTexture> target, id<MTLCommandBuffer> commandBuffer)
{
	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = target;
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
	MTLViewport viewport = { 0.0, 0.0, (double)target.width, (double)target.height, 0.0, 1.0 };
	[encoder setViewport:viewport];
	return encoder;
}

NSError *FxGripShaderPipelineError(NSInteger code, NSString *reason, NSError *underlying)
{
	NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
	userInfo[NSLocalizedDescriptionKey] = reason;
	userInfo[NSLocalizedFailureReasonErrorKey] = reason;
	if (underlying != nil) {
		userInfo[NSUnderlyingErrorKey] = underlying;
	}
	return [NSError errorWithDomain:FxGripPlugErrorDomain code:code userInfo:userInfo];
}

BOOL FxGripShaderFail(NSError **error, NSInteger code, NSString *reason, NSError *underlying)
{
	if (error != NULL) {
		*error = FxGripShaderPipelineError(code, reason, underlying);
	}
	return NO;
}

#pragma mark - Values

/*!
	@abstract	The values of a shader's bound parameters at one render time, keyed by shader symbol.
	@discussion	Introduced in FxGrip 0.1.0. The components are stored as arrays of NSNumber.
*/
@implementation FxGripShaderValues
{
	NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *_components;
	NSMutableDictionary<NSString *, NSArray<NSNumber *> *> *_arrays;
	NSMutableDictionary<NSString *, id<MTLTexture>> *_textures;
	NSMutableDictionary<NSString *, NSData *> *_data;
}

+ (BOOL)supportsSecureCoding
{
	return YES;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_components = [NSMutableDictionary new];
		_arrays = [NSMutableDictionary new];
		_textures = [NSMutableDictionary new];
		_data = [NSMutableDictionary new];
	}
	return self;
}

- (nullable instancetype)initWithCoder:(NSCoder *)coder
{
	self = [self init];
	if (self == nil) {
		return nil;
	}
	[self readComponentsWithCoder:coder key:kFxGripShaderValuesComponentsKey block:^(NSArray<NSNumber *> *components, NSString *key) {
		[self setComponents:components forKey:key];
	}];
	[self readComponentsWithCoder:coder key:kFxGripShaderValuesArraysKey block:^(NSArray<NSNumber *> *components, NSString *key) {
		[self setArrayComponents:components forKey:key];
	}];
	NSSet<Class> *classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSData.class, nil];
	id data = [coder containsValueForKey:kFxGripShaderValuesDataKey] ? [coder decodeObjectOfClasses:classes forKey:kFxGripShaderValuesDataKey] : nil;
	for (id key in ([data isKindOfClass:NSDictionary.class] ? data : @{})) {
		if ([key isKindOfClass:NSString.class] && [data[key] isKindOfClass:NSData.class]) {
			[self setData:data[key] forKey:key];
		}
	}
	return self;
}

/*! Calls the block for each entry of an archived dictionary that is an array of numbers under a string. */
- (void)readComponentsWithCoder:(NSCoder *)coder key:(NSString *)archiveKey block:(void (^)(NSArray<NSNumber *> *components, NSString *key))block
{
	NSSet<Class> *classes = [NSSet setWithObjects:NSDictionary.class, NSString.class, NSArray.class, NSNumber.class, nil];
	id decoded = [coder containsValueForKey:archiveKey] ? [coder decodeObjectOfClasses:classes forKey:archiveKey] : nil;
	if (![decoded isKindOfClass:NSDictionary.class]) {
		return;
	}
	for (id key in decoded) {
		if ([key isKindOfClass:NSString.class] && [self isComponentArray:decoded[key]]) {
			block(decoded[key], key);
		}
	}
}

- (void)dealloc
{
	NARC_RELEASE(_components);
	NARC_RELEASE(_arrays);
	NARC_RELEASE(_textures);
	NARC_RELEASE(_data);
	SUPER_DEALLOC();
}

- (id)copyWithZone:(nullable NSZone *)zone
{
	FxGripShaderValues *copy = [[self.class allocWithZone:zone] init];
	[copy->_components addEntriesFromDictionary:_components];
	[copy->_arrays addEntriesFromDictionary:_arrays];
	[copy->_textures addEntriesFromDictionary:_textures];
	[copy->_data addEntriesFromDictionary:_data];
	return copy;
}

- (BOOL)isComponentArray:(id)components
{
	if (![components isKindOfClass:NSArray.class]) {
		return NO;
	}
	for (id component in (NSArray *)components) {
		if (![component isKindOfClass:NSNumber.class]) {
			return NO;
		}
	}
	return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder
{
	[coder encodeObject:_components forKey:kFxGripShaderValuesComponentsKey];
	if (_arrays.count > 0) {
		[coder encodeObject:_arrays forKey:kFxGripShaderValuesArraysKey];
	}
	if (_data.count > 0) {
		[coder encodeObject:_data forKey:kFxGripShaderValuesDataKey];
	}
}

- (NSArray<NSString *> *)keys
{
	return [[_components.allKeys arrayByAddingObjectsFromArray:_arrays.allKeys] sortedArrayUsingSelector:@selector(compare:)];
}

- (void)setComponents:(nullable NSArray<NSNumber *> *)components forKey:(NSString *)key
{
	if (components.count == 0) {
		[_components removeObjectForKey:key];
		return;
	}
	NSRange kept = NSMakeRange(0, MIN(components.count, (NSUInteger)4));
	_components[key] = [components subarrayWithRange:kept];
}

- (void)setDouble:(double)value forKey:(NSString *)key
{
	[self setComponents:@[@(value)] forKey:key];
}

- (nullable NSArray<NSNumber *> *)componentsForKey:(NSString *)key
{
	return _components[key];
}

- (void)setArrayComponents:(nullable NSArray<NSNumber *> *)components forKey:(NSString *)key
{
	_arrays[key] = components.count > 0 ? NARC_AUTORELEASE([components copy]) : nil;
}

- (nullable NSArray<NSNumber *> *)arrayComponentsForKey:(NSString *)key
{
	return _arrays[key];
}

- (void)setTexture:(nullable id<MTLTexture>)texture forKey:(NSString *)key
{
	_textures[key] = texture;
}

- (nullable id<MTLTexture>)textureForKey:(NSString *)key
{
	return _textures[key];
}

- (void)setData:(nullable NSData *)data forKey:(NSString *)key
{
	_data[key] = NARC_AUTORELEASE([data copy]);
}

- (nullable NSData *)dataForKey:(NSString *)key
{
	return _data[key];
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@>", self.class, _components];
}

@end

#pragma mark - Uniform member

/*! One reflected uniform struct member bound to a parameter key. */
@interface FxGripShaderUniformMember : NSObject
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) NSUInteger offset;
@property (nonatomic, assign) MTLDataType scalarType;
@property (nonatomic, assign) NSUInteger componentCount;
@property (nonatomic, assign) NSUInteger arrayLength;
@property (nonatomic, assign) NSUInteger arrayStride;
@end

@implementation FxGripShaderUniformMember

- (void)dealloc
{
	NARC_RELEASE(_key);
	SUPER_DEALLOC();
}

@end

#pragma mark - Build cache

/*! One cache entry under construction. Callers that ask for the same key wait on the group, outside the cache lock. */
@interface FxGripShaderPendingBuild : NSObject
@property (nonatomic, strong) dispatch_group_t group;
@property (nonatomic, strong, nullable) id result;
@end

@implementation FxGripShaderPendingBuild

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_group = dispatch_group_create();
		dispatch_group_enter(_group);
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_group);
	NARC_RELEASE(_result);
	SUPER_DEALLOC();
}

@end

/*!
	@abstract	A cache whose entries build outside its lock, with one build per key.
	@discussion	Introduced in FxGrip 0.1.0. One lock guards the entries and the table of pending builds.
*/
@implementation FxGripShaderBuildCache
{
	NSLock *_lock;
	NSUInteger _limit;
	NSMutableDictionary<NSString *, id> *_entries;
	NSMutableArray<NSString *> *_buildOrder;
	NSMutableDictionary<NSString *, FxGripShaderPendingBuild *> *_pendingBuilds;
}

- (instancetype)init
{
	return [self initWithLimit:0];
}

- (instancetype)initWithLimit:(NSUInteger)limit
{
	self = [super init];
	if (self != nil) {
		_lock = [NSLock new];
		_limit = limit;
		_entries = [NSMutableDictionary new];
		_buildOrder = [NSMutableArray new];
		_pendingBuilds = [NSMutableDictionary new];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_lock);
	NARC_RELEASE(_entries);
	NARC_RELEASE(_buildOrder);
	NARC_RELEASE(_pendingBuilds);
	SUPER_DEALLOC();
}

- (id)entryForKey:(NSString *)key build:(id (^)(void))build
{
	[_lock lock];
	id entry = _entries[key];
	FxGripShaderPendingBuild *pending = nil;
	BOOL builds = NO;
	if (entry == nil) {
		pending = _pendingBuilds[key];
		if (pending == nil) {
			pending = NARC_AUTORELEASE([FxGripShaderPendingBuild new]);
			_pendingBuilds[key] = pending;
			builds = YES;
		}
	}
	[_lock unlock];

	if (entry != nil) {
		return entry;
	}
	if (!builds) {
		dispatch_group_wait(pending.group, DISPATCH_TIME_FOREVER);
		return pending.result;
	}

	id result = build();
	pending.result = result;
	[_lock lock];
	_entries[key] = result;
	if (_limit > 0) {
		[_buildOrder addObject:key];
		while (_buildOrder.count > _limit) {
			[_entries removeObjectForKey:_buildOrder.firstObject];
			[_buildOrder removeObjectAtIndex:0];
		}
	}
	[_pendingBuilds removeObjectForKey:key];
	[_lock unlock];
	dispatch_group_leave(pending.group);
	return result;
}

@end

id _Nullable FxGripShaderEntryOrError(id entry, NSError **error)
{
	if ([entry isKindOfClass:NSError.class]) {
		if (error != NULL) {
			*error = entry;
		}
		return nil;
	}
	return entry;
}

#pragma mark - Converter

/*!
	@abstract	The primaries conversion passes, built from the prelude alone.
	@discussion	Introduced in FxGrip 0.1.0. The prelude compiles once per device and the conversion
				pipeline builds once per device and pixel format, through build caches.
*/
@implementation FxGripShaderConverter
{
	FxGripShaderBuildCache *_libraries;
	FxGripShaderBuildCache *_states;
}

+ (instancetype)sharedConverter
{
	static FxGripShaderConverter *converter = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		converter = [FxGripShaderConverter new];
	});
	return converter;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_libraries = [[FxGripShaderBuildCache alloc] initWithLimit:0];
		_states = [[FxGripShaderBuildCache alloc] initWithLimit:0];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_libraries);
	NARC_RELEASE(_states);
	SUPER_DEALLOC();
}

- (nullable id<MTLLibrary>)libraryForDevice:(id<MTLDevice>)device error:(NSError **)error
{
	NSString *key = [NSString stringWithFormat:@"library|%llu", device.registryID];
	id entry = [_libraries entryForKey:key build:^id {
		NSError *compileError = nil;
		id<MTLLibrary> library = [device newLibraryWithSource:FxGripShaderPrelude options:nil error:&compileError];
		if (library != nil) {
			return NARC_AUTORELEASE(library);
		}
		return FxGripShaderPipelineError(kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The shader prelude fails to compile: %@", compileError.localizedDescription], compileError);
	}];
	return FxGripShaderEntryOrError(entry, error);
}

- (nullable id<MTLRenderPipelineState>)stateForDevice:(id<MTLDevice>)device
										  pixelFormat:(MTLPixelFormat)pixelFormat
												error:(NSError **)error
{
	id<MTLLibrary> library = [self libraryForDevice:device error:error];
	if (library == nil) {
		return nil;
	}
	NSString *key = [NSString stringWithFormat:@"conversion|%llu|%lu", device.registryID, (unsigned long)pixelFormat];
	id entry = [_states entryForKey:key build:^id {
		MTLRenderPipelineDescriptor *descriptor = NARC_AUTORELEASE([MTLRenderPipelineDescriptor new]);
		descriptor.label = kFxGripShaderConvertFunctionName;
		descriptor.vertexFunction = NARC_AUTORELEASE([library newFunctionWithName:kFxGripShaderVertexFunctionName]);
		descriptor.fragmentFunction = NARC_AUTORELEASE([library newFunctionWithName:kFxGripShaderConvertFunctionName]);
		descriptor.colorAttachments[0].pixelFormat = pixelFormat;
		NSError *buildError = nil;
		id<MTLRenderPipelineState> state = NARC_AUTORELEASE([device newRenderPipelineStateWithDescriptor:descriptor error:&buildError]);
		if (state != nil) {
			return state;
		}
		return FxGripShaderPipelineError(kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The primaries conversion pipeline fails to build: %@", buildError.localizedDescription], buildError);
	}];
	return FxGripShaderEntryOrError(entry, error);
}

- (BOOL)encodeConversionFrom:(id<MTLTexture>)source
						  to:(id<MTLTexture>)destination
					  matrix:(simd_float3x3)matrix
					   gamma:(BOOL)gamma
			   commandBuffer:(id<MTLCommandBuffer>)commandBuffer
					   error:(NSError **)error
{
	id<MTLRenderPipelineState> state = [self stateForDevice:commandBuffer.device pixelFormat:destination.pixelFormat error:error];
	if (state == nil) {
		return NO;
	}
	FxGripShaderTile tile = FxGripShaderTextureTile(destination);
	FxGripShaderConversion conversion = { .matrix = matrix, .gamma = gamma ? 1u : 0u };

	id<MTLRenderCommandEncoder> encoder = FxGripShaderRenderEncoder(destination, commandBuffer);
	[encoder setRenderPipelineState:state];
	[encoder setVertexBytes:&tile length:sizeof(tile) atIndex:0];
	[encoder setFragmentTexture:source atIndex:0];
	[encoder setFragmentBytes:&conversion length:sizeof(conversion) atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	return YES;
}

@end

#pragma mark - Pipeline state

@interface FxGripShaderPipelineState ()
- (instancetype)initWithRenderPipelineState:(id<MTLRenderPipelineState>)renderPipelineState
						  constantSignature:(NSString *)constantSignature
							  uniformLength:(NSUInteger)uniformLength
							 uniformMembers:(NSArray<FxGripShaderUniformMember *> *)uniformMembers
							 textureIndexes:(NSDictionary<NSString *, NSNumber *> *)textureIndexes
							  textureCounts:(NSDictionary<NSString *, NSNumber *> *)textureCounts
							 bufferBindings:(NSDictionary<NSString *, id<MTLBufferBinding>> *)bufferBindings;

/*! Binds the bytes of each named buffer argument. */
- (void)bindBuffersOfValues:(FxGripShaderValues *)values encoder:(id<MTLRenderCommandEncoder>)encoder;
@end

/*!
	@abstract	One built render pipeline and the uniform and texture layout Metal reflection reports for it.
	@discussion	Introduced in FxGrip 0.1.0. The state is immutable once built.
*/
@implementation FxGripShaderPipelineState
{
	NSArray<FxGripShaderUniformMember *> *_uniformMembers;
	NSDictionary<NSString *, NSNumber *> *_bufferLengths;
}

- (instancetype)initWithRenderPipelineState:(id<MTLRenderPipelineState>)renderPipelineState
						  constantSignature:(NSString *)constantSignature
							  uniformLength:(NSUInteger)uniformLength
							 uniformMembers:(NSArray<FxGripShaderUniformMember *> *)uniformMembers
							 textureIndexes:(NSDictionary<NSString *, NSNumber *> *)textureIndexes
							  textureCounts:(NSDictionary<NSString *, NSNumber *> *)textureCounts
							 bufferBindings:(NSDictionary<NSString *, id<MTLBufferBinding>> *)bufferBindings
{
	self = [super init];
	if (self != nil) {
		_renderPipelineState = NARC_RETAIN(renderPipelineState);
		_constantSignature = [constantSignature copy];
		_uniformLength = uniformLength;
		_uniformMembers = [uniformMembers copy];
		_textureIndexes = [textureIndexes copy];
		_textureCounts = [textureCounts copy];
		NSMutableDictionary<NSString *, NSNumber *> *bufferIndexes = [NSMutableDictionary dictionary];
		NSMutableDictionary<NSString *, NSNumber *> *bufferLengths = [NSMutableDictionary dictionary];
		for (NSString *name in bufferBindings) {
			bufferIndexes[name] = @(bufferBindings[name].index);
			bufferLengths[name] = @(bufferBindings[name].bufferDataSize);
		}
		_bufferIndexes = [bufferIndexes copy];
		_bufferLengths = [bufferLengths copy];
		NSMutableDictionary<NSString *, NSNumber *> *offsets = [NSMutableDictionary dictionary];
		for (FxGripShaderUniformMember *member in uniformMembers) {
			offsets[member.key] = @(member.offset);
		}
		_uniformOffsets = [offsets copy];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_renderPipelineState);
	NARC_RELEASE(_constantSignature);
	NARC_RELEASE(_uniformMembers);
	NARC_RELEASE(_uniformOffsets);
	NARC_RELEASE(_textureIndexes);
	NARC_RELEASE(_textureCounts);
	NARC_RELEASE(_bufferIndexes);
	NARC_RELEASE(_bufferLengths);
	SUPER_DEALLOC();
}

- (void)bindBuffersOfValues:(FxGripShaderValues *)values encoder:(id<MTLRenderCommandEncoder>)encoder
{
	for (NSString *name in self.bufferIndexes) {
		id<MTLBuffer> buffer = FxGripShaderDataBuffer(values, name, _bufferLengths[name].unsignedIntegerValue, encoder.device);
		[encoder setFragmentBuffer:buffer offset:0 atIndex:self.bufferIndexes[name].unsignedIntegerValue];
	}
}

- (nullable NSData *)uniformDataForValues:(FxGripShaderValues *)values
{
	if (self.uniformLength == 0) {
		return nil;
	}
	NSMutableData *data = [NSMutableData dataWithLength:self.uniformLength];
	uint8_t *bytes = data.mutableBytes;
	for (FxGripShaderUniformMember *member in _uniformMembers) {
		FxGripShaderWriteValue(values, member.key, member.scalarType, member.componentCount, member.arrayLength, member.arrayStride, bytes + member.offset);
	}
	return data;
}

@end

#pragma mark - Pipeline

/*!
	@abstract	Compiles a shader source, caches its pipelines per constant set, and renders a tile.
	@discussion	Introduced in FxGrip 0.1.0. The library and state caches build outside their locks. A
				caller that asks for a key under construction waits for that build, and a caller
				that asks for any other key proceeds.
*/
@implementation FxGripShaderPipeline
{
	NSArray<NSString *> *_constantKeys;
	NSSet<NSString *> *_pixelUnitKeys;
	FxGripShaderBuildCache *_libraries;
	FxGripShaderBuildCache *_states;
}

+ (instancetype)sharedPipelineWithSource:(NSString *)source
								metadata:(FxGripShaderMetadata *)metadata
					fragmentFunctionName:(NSString *)fragmentFunctionName
{
	static NSMutableDictionary<NSArray<NSString *> *, FxGripShaderPipeline *> *pipelines = nil;
	static os_unfair_lock pipelinesLock = OS_UNFAIR_LOCK_INIT;
	NSArray<NSString *> *key = @[fragmentFunctionName, source];

	os_unfair_lock_lock(&pipelinesLock);
	if (pipelines == nil) {
		pipelines = [NSMutableDictionary new];
	}
	FxGripShaderPipeline *pipeline = pipelines[key];
	if (pipeline == nil) {
		pipeline = NARC_AUTORELEASE([[self alloc] initWithSource:source metadata:metadata fragmentFunctionName:fragmentFunctionName]);
		pipelines[key] = pipeline;
	}
	os_unfair_lock_unlock(&pipelinesLock);
	return pipeline;
}

+ (NSString *)preludeSource
{
	return FxGripShaderPrelude;
}

- (instancetype)initWithSource:(NSString *)source
					  metadata:(FxGripShaderMetadata *)metadata
		  fragmentFunctionName:(NSString *)fragmentFunctionName
{
	self = [super init];
	if (self != nil) {
		_source = [source copy];
		_metadata = NARC_RETAIN(metadata);
		_fragmentFunctionName = [fragmentFunctionName copy];
		_libraries = [[FxGripShaderBuildCache alloc] initWithLimit:0];
		_states = [[FxGripShaderBuildCache alloc] initWithLimit:kFxGripShaderPipelineStateCacheLimit];
		_constantKeys = [FxGripShaderConstantKeys(metadata) copy];
		_pixelUnitKeys = [FxGripShaderPixelUnitKeys(metadata) copy];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_source);
	NARC_RELEASE(_metadata);
	NARC_RELEASE(_fragmentFunctionName);
	NARC_RELEASE(_constantKeys);
	NARC_RELEASE(_pixelUnitKeys);
	NARC_RELEASE(_libraries);
	NARC_RELEASE(_states);
	SUPER_DEALLOC();
}

#pragma mark Constants

- (NSString *)constantSignatureForValues:(FxGripShaderValues *)values
{
	return FxGripShaderConstantSignature(_constantKeys, values);
}

- (nullable MTLFunctionConstantValues *)constantValuesForFunction:(id<MTLFunction>)function
														   values:(FxGripShaderValues *)values
															error:(NSError **)error
{
	MTLFunctionConstantValues *constantValues = NARC_AUTORELEASE([MTLFunctionConstantValues new]);
	NSDictionary<NSString *, MTLFunctionConstant *> *declared = function.functionConstantsDictionary;
	// Metal specializes a function with an unset required constant without an error, so the pipeline refuses it.
	for (NSString *name in declared) {
		if (declared[name].required && ![_constantKeys containsObject:name]) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The function constant \"%@\" is bound by no constant parameter or value.", name], nil);
			return nil;
		}
	}
	for (NSString *key in _constantKeys) {
		MTLFunctionConstant *constant = declared[key];
		NSArray<NSNumber *> *components = [values componentsForKey:key];
		if (constant == nil) {
			continue;
		}
		if (components == nil) {
			if (constant.required) {
				FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
					@"The function constant \"%@\" has no value.", key], nil);
				return nil;
			}
			continue;
		}
		NSDictionary *record = [self.metadata bindingForKey:key];
		MTLDataType scalar = MTLDataTypeNone;
		NSUInteger count = 0;
		if (!FxGripShaderScalarType(constant.type, &scalar, &count)) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The function constant \"%@\" has a type no parameter can set.", key], nil);
			return nil;
		}
		NSUInteger expected = FxGripShaderComponentCountForType([self.metadata bindingTypeForKey:key]);
		if (count != expected) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The function constant \"%@\" has %lu components and %@ binds %lu.",
				key, (unsigned long)count, FxGripShaderBindingLabel(record), (unsigned long)expected], nil);
			return nil;
		}
		uint8_t bytes[16] = { 0 };
		FxGripShaderWriteComponents(scalar, count, components, bytes);
		[constantValues setConstantValue:bytes type:constant.type withName:key];
	}
	return constantValues;
}

#pragma mark Library

- (NSString *)compiledSource
{
	return [FxGripShaderPrelude stringByAppendingString:self.source];
}

- (nullable id<MTLLibrary>)libraryForDevice:(id<MTLDevice>)device error:(NSError * _Nullable *)error
{
	NSString *key = [NSString stringWithFormat:@"library|%llu", device.registryID];
	id entry = [_libraries entryForKey:key build:^id {
		NSError *compileError = nil;
		id<MTLLibrary> library = [device newLibraryWithSource:[self compiledSource] options:nil error:&compileError];
		if (library != nil) {
			return NARC_AUTORELEASE(library);
		}
		return FxGripShaderPipelineError(kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The shader source fails to compile: %@", compileError.localizedDescription], compileError);
	}];
	return FxGripShaderEntryOrError(entry, error);
}

#pragma mark Pipeline states

- (nullable FxGripShaderPipelineState *)stateForDevice:(id<MTLDevice>)device
										   pixelFormat:(MTLPixelFormat)pixelFormat
												values:(FxGripShaderValues *)values
												 error:(NSError * _Nullable *)error
{
	NSString *signature = [self constantSignatureForValues:values];
	NSString *key = [NSString stringWithFormat:@"state|%llu|%lu|%@", device.registryID, (unsigned long)pixelFormat, signature];
	id entry = [_states entryForKey:key build:^id {
		NSError *failure = nil;
		FxGripShaderPipelineState *state = [self buildStateForDevice:device pixelFormat:pixelFormat values:values signature:signature error:&failure];
		return state ?: failure;
	}];
	return FxGripShaderEntryOrError(entry, error);
}

- (nullable FxGripShaderPipelineState *)buildStateForDevice:(id<MTLDevice>)device
												pixelFormat:(MTLPixelFormat)pixelFormat
													 values:(FxGripShaderValues *)values
												  signature:(NSString *)signature
													  error:(NSError **)error
{
	id<MTLLibrary> library = [self libraryForDevice:device error:error];
	if (library == nil) {
		return nil;
	}
	id<MTLFunction> fragment = [self fragmentFunctionInLibrary:library values:values error:error];
	if (fragment == nil) {
		return nil;
	}

	MTLRenderPipelineDescriptor *descriptor = NARC_AUTORELEASE([MTLRenderPipelineDescriptor new]);
	descriptor.label = self.fragmentFunctionName;
	descriptor.vertexFunction = NARC_AUTORELEASE([library newFunctionWithName:kFxGripShaderVertexFunctionName]);
	descriptor.fragmentFunction = fragment;
	descriptor.colorAttachments[0].pixelFormat = pixelFormat;

	NSError *buildError = nil;
	MTLAutoreleasedRenderPipelineReflection reflection = nil;
	id<MTLRenderPipelineState> renderPipelineState = NARC_AUTORELEASE([device newRenderPipelineStateWithDescriptor:descriptor
																										   options:MTLPipelineOptionBindingInfo
																										reflection:&reflection
																											 error:&buildError]);
	if (renderPipelineState == nil) {
		FxGripShaderFail(error, kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The shader pipeline fails to build: %@", buildError.localizedDescription], buildError);
		return nil;
	}
	NSUInteger uniformLength = 0;
	NSArray<FxGripShaderUniformMember *> *members = [self uniformMembersInReflection:reflection length:&uniformLength error:error];
	if (members == nil) {
		return nil;
	}
	NSDictionary<NSString *, NSNumber *> *textureCounts = nil;
	NSDictionary<NSString *, NSNumber *> *textureIndexes = [self textureIndexesInReflection:reflection counts:&textureCounts error:error];
	if (textureIndexes == nil) {
		return nil;
	}
	NSMutableDictionary<NSString *, id<MTLBufferBinding>> *bufferBindings = [NSMutableDictionary dictionary];
	for (id<MTLBinding> binding in reflection.fragmentBindings) {
		if (binding.type == MTLBindingTypeBuffer && [self.metadata.bufferKeys containsObject:binding.name]) {
			bufferBindings[binding.name] = (id<MTLBufferBinding>)binding;
		}
	}
	return NARC_AUTORELEASE([[FxGripShaderPipelineState alloc] initWithRenderPipelineState:renderPipelineState
																		 constantSignature:signature
																			 uniformLength:uniformLength
																			uniformMembers:members
																			textureIndexes:textureIndexes
																			 textureCounts:textureCounts
																			bufferBindings:bufferBindings]);
}

- (nullable id<MTLFunction>)fragmentFunctionInLibrary:(id<MTLLibrary>)library
											   values:(FxGripShaderValues *)values
												error:(NSError **)error
{
	id<MTLFunction> generic = NARC_AUTORELEASE([library newFunctionWithName:self.fragmentFunctionName]);
	if (generic == nil) {
		FxGripShaderFail(error, kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The shader source has no function named \"%@\".", self.fragmentFunctionName], nil);
		return nil;
	}
	if (generic.functionConstantsDictionary.count == 0) {
		return generic;
	}

	MTLFunctionConstantValues *constantValues = [self constantValuesForFunction:generic values:values error:error];
	if (constantValues == nil) {
		return nil;
	}
	NSError *specializeError = nil;
	id<MTLFunction> specialized = [library newFunctionWithName:self.fragmentFunctionName
												constantValues:constantValues
														 error:&specializeError];
	if (specialized == nil) {
		FxGripShaderFail(error, kFxGripError_ShaderCompileFailed, [NSString stringWithFormat:
			@"The function \"%@\" fails to specialize: %@", self.fragmentFunctionName, specializeError.localizedDescription], specializeError);
		return nil;
	}
	return NARC_AUTORELEASE(specialized);
}

/*! The bound members of the uniform struct at the uniform buffer index; an empty array when the fragment function reads none. */
- (nullable NSArray<FxGripShaderUniformMember *> *)uniformMembersInReflection:(MTLRenderPipelineReflection *)reflection
																	   length:(NSUInteger *)length
																		error:(NSError **)error
{
	*length = 0;
	for (id<MTLBinding> binding in reflection.fragmentBindings) {
		if (binding.type != MTLBindingTypeBuffer || binding.index != kFxGripShaderUniformBufferIndex) {
			continue;
		}
		id<MTLBufferBinding> bufferBinding = (id<MTLBufferBinding>)binding;
		if (bufferBinding.bufferDataType != MTLDataTypeStruct) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"Fragment buffer %d is not a struct.", kFxGripShaderUniformBufferIndex], nil);
			return nil;
		}
		*length = bufferBinding.bufferDataSize;
		return [self uniformMembersOfStruct:bufferBinding.bufferStructType error:error];
	}
	return @[];
}

- (nullable NSArray<FxGripShaderUniformMember *> *)uniformMembersOfStruct:(MTLStructType *)structType error:(NSError **)error
{
	NSMutableArray<FxGripShaderUniformMember *> *members = [NSMutableArray array];
	for (MTLStructMember *structMember in structType.members) {
		NSDictionary *record = [self.metadata bindingForKey:structMember.name];
		if (record == nil || [record[kFxGripShaderProperty_Constant] boolValue]) {
			continue;
		}
		NSUInteger expected = FxGripShaderBoundComponentCount(self.metadata, structMember.name);
		if (expected == 0) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"Parameter %d has a type that binds to no uniform member.", record.parameterID], nil);
			return nil;
		}
		MTLDataType scalar = MTLDataTypeNone;
		NSUInteger count = 0;
		NSUInteger elements = [self.metadata elementCountForKey:structMember.name];
		MTLArrayType *array = structMember.arrayType;
		if (elements != array.arrayLength) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The uniform member \"%@\" has %@ and %@ binds %@.", structMember.name, FxGripShaderElementLabel(array.arrayLength),
				FxGripShaderBindingLabel(record), FxGripShaderElementLabel(elements)], nil);
			return nil;
		}
		if (!FxGripShaderScalarType(elements > 0 ? array.elementType : structMember.dataType, &scalar, &count) || count != expected) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The uniform member \"%@\" needs a scalar or vector of %lu components for %@.",
				structMember.name, (unsigned long)expected, FxGripShaderBindingLabel(record)], nil);
			return nil;
		}
		FxGripShaderUniformMember *member = NARC_AUTORELEASE([FxGripShaderUniformMember new]);
		member.key = structMember.name;
		member.offset = structMember.offset;
		member.scalarType = scalar;
		member.componentCount = count;
		member.arrayLength = elements;
		member.arrayStride = array.stride;
		[members addObject:member];
	}
	return members;
}

/*! The texture index of each fragment texture argument named by the key of a frame, of an image or gradient
	parameter, or of a texture the effect makes, with the number of textures of each. */
- (nullable NSDictionary<NSString *, NSNumber *> *)textureIndexesInReflection:(MTLRenderPipelineReflection *)reflection
																	   counts:(NSDictionary<NSString *, NSNumber *> **)counts
																		error:(NSError **)error
{
	NSMutableDictionary<NSString *, NSNumber *> *indexes = [NSMutableDictionary dictionary];
	NSMutableDictionary<NSString *, NSNumber *> *lengths = [NSMutableDictionary dictionary];
	for (id<MTLBinding> binding in reflection.fragmentBindings) {
		if (binding.type != MTLBindingTypeTexture) {
			continue;
		}
		id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
		NSString *failure = FxGripShaderTextureBindingProblem(self.metadata, binding.name, texture.arrayLength);
		if (failure != nil) {
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, failure, nil);
			return nil;
		}
		if (!FxGripShaderBindsTexture(self.metadata, binding.name)) {
			continue;
		}
		if (texture.textureType != MTLTextureType2D) {
			NSDictionary *record = [self.metadata frameForKey:binding.name] ?: [self.metadata bindingForKey:binding.name];
			FxGripShaderFail(error, kFxGripError_ShaderBindingInvalid, [NSString stringWithFormat:
				@"The texture \"%@\" needs to be a texture2d for %@.", binding.name,
				record != nil ? FxGripShaderBindingLabel(record) : @"a texture the effect makes"], nil);
			return nil;
		}
		indexes[binding.name] = @(binding.index);
		lengths[binding.name] = @(MAX(texture.arrayLength, (NSUInteger)1));
	}
	*counts = lengths;
	return indexes;
}

#pragma mark Primaries conversion

/*! The pipeline that shows the first source image outside the draw areas. A pixel center that lands on a texel
	center reads that texel exactly. */
+ (FxGripShaderPipeline *)backgroundPipeline
{
	static FxGripShaderPipeline *pipeline = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *source =
			@"fragment float4 fxGripShaderBackground(FxGripShaderVertexOut in [[stage_in]], texture2d<float> source [[texture(0)]])\n"
			@"{\n"
			@"    constexpr sampler bilinear(filter::linear, address::clamp_to_zero, coord::pixel);\n"
			@"    float2 texel = in.texCoord * float2(source.get_width(), source.get_height());\n"
			@"    float2 center = floor(texel) + 0.5;\n"
			@"    return source.sample(bilinear, all(abs(texel - center) < 0.01) ? center : texel);\n"
			@"}\n";
		pipeline = [[self alloc] initWithSource:source
									   metadata:[FxGripShaderMetadata metadataWithSource:source error:NULL]
						   fragmentFunctionName:@"fxGripShaderBackground"];
	});
	return pipeline;
}

/*! The texels of the target the draw bounds cover; no width or no height when they cover none. */
static MTLScissorRect FxGripShaderDrawTexels(FxRect drawBounds, FxImageTile *destinationImage, id<MTLTexture> target)
{
	FxRect tile = destinationImage.tilePixelBounds;
	FxRect covered = FxGripRectIntersection(drawBounds, tile);
	NSUInteger column = (NSUInteger)(covered.left - tile.left);
	NSUInteger row = (NSUInteger)(FxGripShaderRowsAscend(destinationImage) ? covered.bottom - tile.bottom : tile.top - covered.top);
	if (FxGripRectIsEmpty(covered) || column >= target.width || row >= target.height) {
		return (MTLScissorRect){ 0, 0, 0, 0 };
	}
	return (MTLScissorRect){ column, row,
		MIN((NSUInteger)FxGripRectWidth(covered), target.width - column),
		MIN((NSUInteger)FxGripRectHeight(covered), target.height - row) };
}

- (BOOL)convertsFromHostPrimaries:(FxColorPrimaries)hostPrimaries
{
	FxColorPrimaries shaderPrimaries = kFxColorPrimaries_Rec709;
	if (!FxGripShaderFxColorPrimaries(self.metadata.primaries, &shaderPrimaries)) {
		return NO;
	}
	return shaderPrimaries != hostPrimaries;
}

#pragma mark Rendering

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(nullable NSArray<FxImageTile *> *)sourceImages
						values:(FxGripShaderValues *)values
				 hostPrimaries:(FxColorPrimaries)hostPrimaries
					 colorInfo:(FxImageColorInfo)colorInfo
						 error:(NSError * _Nullable *)error
{
	return [self renderDestinationImage:destinationImage
						   sourceImages:sourceImages
						  keyedTextures:nil
								 values:values
						  hostPrimaries:hostPrimaries
							  colorInfo:colorInfo
								  error:error];
}

- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(nullable NSArray<FxImageTile *> *)sourceImages
				 keyedTextures:(nullable NSDictionary<NSString *, id<MTLTexture>> *)keyedTextures
						values:(FxGripShaderValues *)values
				 hostPrimaries:(FxColorPrimaries)hostPrimaries
					 colorInfo:(FxImageColorInfo)colorInfo
						 error:(NSError * _Nullable *)error
{
	id<MTLDevice> device = [FxGripMTLDeviceCache metalDeviceFromID:destinationImage.deviceRegistryID];
	if (device == nil) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The destination tile's Metal device is unavailable.", nil);
	}
	id<MTLTexture> outputTexture = [destinationImage metalTextureForDevice:device];
	if (outputTexture == nil) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The destination tile has no Metal texture.", nil);
	}
	simd_float2 pixelScale = FxGripShaderPixelScale(destinationImage.pixelTransform);
	FxGripShaderGeometry geometry = { self.metadata, values, sourceImages, destinationImage };
	FxGripShaderValues *boundValues = FxGripShaderValuesInPixels(geometry, _pixelUnitKeys, pixelScale.x);
	FxGripShaderPipelineState *state = [self stateForDevice:device pixelFormat:outputTexture.pixelFormat values:boundValues error:error];
	if (state == nil) {
		return NO;
	}
	FxRect drawBounds = kFxRect_Empty;
	BOOL drawsInBounds = FxGripShaderDrawBounds(geometry, &drawBounds);
	FxGripShaderTextureTable *table = [FxGripShaderTextureTable tableWithGeometry:geometry keyedTextures:keyedTextures device:device error:error];
	if (table == nil) {
		return NO;
	}
	for (NSUInteger index = 0; index < sourceImages.count; index++) {
		[table bindSourceAtPosition:index toIndex:index];
	}
	for (NSString *key in state.textureIndexes) {
		[table bindKey:key toIndex:state.textureIndexes[key].unsignedIntegerValue count:state.textureCounts[key].unsignedIntegerValue];
	}

	BOOL masks = FxGripShaderMaskApplies(geometry);
	id<MTLTexture> maskedTexture = outputTexture;
	if (masks) {
		outputTexture = FxGripShaderIntermediateTexture(outputTexture, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, device);
		if (outputTexture == nil) {
			return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The texture of the unmasked result fails to allocate.", nil);
		}
	}

	id<MTLTexture> backgroundTexture = nil;
	FxGripShaderPipelineState *backgroundState = nil;
	if (drawsInBounds && sourceImages.firstObject.parameterID == 0 && [table sourceTextureAtPosition:0] != nil) {
		backgroundTexture = [table sourceTextureAtPosition:0];
		backgroundState = [FxGripShaderPipeline.backgroundPipeline stateForDevice:device pixelFormat:outputTexture.pixelFormat
																		   values:NARC_AUTORELEASE([FxGripShaderValues new]) error:error];
		if (backgroundState == nil) {
			return NO;
		}
	}

	FxGripMTLCommandQueue *commandQueue = [FxGripMTLDeviceCache scopedCommandQueueForImageTile:destinationImage];
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	if (commandBuffer == nil) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"No Metal command queue is available for the destination tile.", nil);
	}
	commandBuffer.label = self.fragmentFunctionName;

	BOOL converts = [self convertsFromHostPrimaries:hostPrimaries];
	BOOL gamma = (colorInfo == kFxImageColorInfo_RGB_GAMMA_VIDEO);
	FxColorPrimaries shaderPrimaries = hostPrimaries;
	FxGripShaderFxColorPrimaries(self.metadata.primaries, &shaderPrimaries);

	FxGripShaderConverter *converter = FxGripShaderConverter.sharedConverter;
	id<MTLTexture> target = outputTexture;
	if (converts) {
		simd_float3x3 toShader = FxGripGamutConversionMatrix(hostPrimaries, shaderPrimaries);
		if (![table convertTexturesWithMatrix:toShader gamma:gamma commandBuffer:commandBuffer error:error]) {
			return NO;
		}
		if (backgroundTexture != nil) {
			backgroundTexture = [table convertedTexture:backgroundTexture matrix:toShader gamma:gamma commandBuffer:commandBuffer error:error];
			if (backgroundTexture == nil) {
				return NO;
			}
		}
		target = FxGripShaderIntermediateTexture(outputTexture, MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, device);
		if (target == nil) {
			return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, @"The primaries conversion texture fails to allocate.", nil);
		}
	}

	FxGripShaderTile tile = FxGripShaderMakeTile(geometry, table.tiles, table.textureCount, pixelScale);

	id<MTLRenderCommandEncoder> encoder = FxGripShaderRenderEncoder(target, commandBuffer);
	if (backgroundTexture != nil) {
		FxGripShaderTile backgroundTile = FxGripShaderMakeTile(geometry, @{ @0: sourceImages.firstObject }, 1, pixelScale);
		[encoder setRenderPipelineState:backgroundState.renderPipelineState];
		[encoder setVertexBytes:&backgroundTile length:sizeof(backgroundTile) atIndex:0];
		[encoder setFragmentTexture:backgroundTexture atIndex:0];
		[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	}
	BOOL draws = YES;
	if (drawsInBounds) {
		MTLScissorRect texels = FxGripShaderDrawTexels(drawBounds, destinationImage, target);
		draws = texels.width > 0 && texels.height > 0;
		if (draws) {
			[encoder setScissorRect:texels];
		}
	}
	[encoder setRenderPipelineState:state.renderPipelineState];
	[encoder setVertexBytes:&tile length:sizeof(tile) atIndex:0];
	[encoder setFragmentBytes:&tile length:sizeof(tile) atIndex:kFxGripShaderTileBufferIndex];
	for (NSNumber *index in table.textures) {
		[encoder setFragmentTexture:table.textures[index] atIndex:index.unsignedIntegerValue];
	}
	[state bindBuffersOfValues:boundValues encoder:encoder];
	NSData *uniforms = [state uniformDataForValues:boundValues];
	if (uniforms.length > kFxGripShaderInlineUniformLimit) {
		id<MTLBuffer> buffer = NARC_AUTORELEASE([device newBufferWithBytes:uniforms.bytes length:uniforms.length options:MTLResourceStorageModeShared]);
		[encoder setFragmentBuffer:buffer offset:0 atIndex:kFxGripShaderUniformBufferIndex];
	} else if (uniforms != nil) {
		[encoder setFragmentBytes:uniforms.bytes length:uniforms.length atIndex:kFxGripShaderUniformBufferIndex];
	}
	if (draws) {
		[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	}
	[encoder endEncoding];

	if (converts) {
		simd_float3x3 toHost = FxGripGamutConversionMatrix(shaderPrimaries, hostPrimaries);
		if (![converter encodeConversionFrom:target to:outputTexture matrix:toHost gamma:gamma commandBuffer:commandBuffer error:error]) {
			return NO;
		}
	}

	if (masks && !FxGripShaderEncodeMask(geometry, outputTexture, maskedTexture, commandBuffer, error)) {
		return NO;
	}

	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	if (commandBuffer.status == MTLCommandBufferStatusError) {
		return FxGripShaderFail(error, kFxGripError_ShaderRenderFailed, [NSString stringWithFormat:
			@"The shader command buffer fails: %@", commandBuffer.error.localizedDescription], commandBuffer.error);
	}
	return YES;
}

@end
