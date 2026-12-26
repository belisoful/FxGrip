# Shader Effects

Declare a shader's controls and color space in a comment inside the shader source, and render it with the values bound.

## Overview

A shader carries its own parameter metadata in a block comment. ``FxGripShaderMetadata`` scans
the source, validates the metadata, and produces the parameter configuration records the rest of
FxGrip consumes. ``FxGripShaderEffect`` appends those records to the effect's parameters and adopts
the declared color space. The metadata uses the same parameter configuration vocabulary a
registration record uses, so every parameter type FxGrip creates is available to a shader.

``FxGripShaderEffect`` also renders the shader. It encodes the bound parameter values into the
plugin state, and ``FxGripShaderPipeline`` compiles the source, sets the function constants,
packs the uniform struct, converts the primaries, and draws each tile. The subclass finds a
parameter by its key through ``FxGripShaderEffect/shaderParameterForKey:``.

The same metadata block declares the parameters of a Slang compute kernel. ``FxGripKernelEffect``
renders a kernel written against the GripKernel module in place of a fragment function, with the
bindings read from the reflection JSON `slangc` emits (see <doc:Kernels>).

A subclass names its shader file:

```objc
@implementation MyBlurEffect

- (NSString *)shaderResourceName
{
    return @"Blur";
}

@end
```

The effect reads `Blur.metal` from the bundle that holds the subclass. Xcode compiles a `.metal` file
into a Metal library by default, so set the file's type to Plain Text in the File inspector and add it
to Copy Bundle Resources. A subclass that builds its shader text overrides
``FxGripShaderEffect/shaderSource`` instead.

A generator subclasses ``FxGripShaderGenerator`` in place of ``FxGripShaderEffect``. The output then
covers the destination image, and only the image parameters supply source pixels.

### The metadata block

A metadata block is a block comment whose opener starts a line and is followed by the word
`FxGripShader`. The block ends at the comment close, which is where the Metal compiler ends it.
The body is JSON5, so it accepts trailing commas and `//` comments.

```metal
/* FxGripShader
{
    colorSpace: { transfer: "linear", primaries: "rec709" },
    parameters: [
        { id: 1, type: "float", name: "Radius", key: "radius", pixelUnits: true,
          default: 8, minimum: 0, maximum: 100 },
        { id: 2, type: "integer", name: "Taps", key: "TAPS", constant: true,
          default: 9, minimum: 1, maximum: 33 },
        { id: 10, type: "group", name: "Tint", parameters: [
            { id: 11, type: "rgb", name: "Color", key: "tint",
              default: { red: 1, green: 1, blue: 1 } },
        ] },
    ],
}
*/

constant int TAPS [[function_constant(0)]];

struct BlurUniforms {
    float  radius;
    float3 tint;
};

fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],
                                     texture2d<float> source [[texture(0)]],
                                     constant BlurUniforms &uniforms [[buffer(0)]])
{
    constexpr sampler bilinear(filter::linear, address::clamp_to_edge);
    float2 reach = float2(uniforms.radius / float(source.get_width()), 0.0);
    float4 sum = 0.0;
    for (int tap = 0; tap < TAPS; tap++) {
        float position = TAPS > 1 ? float(tap) / float(TAPS - 1) * 2.0 - 1.0 : 0.0;
        sum += source.sample(bilinear, in.texCoord + reach * position);
    }
    float4 color = sum / float(TAPS);
    return float4(color.rgb * uniforms.tint, color.a);
}
```

A source may hold several blocks. Their `parameters`, `values`, `frames`, `placements`, and
`drawAreas` arrays concatenate in source order, and any other top-level key may appear in one block only. Top-level keys the scanner does not recognize
pass through in ``FxGripShaderMetadata/properties``.

### Parameter records

Each record is a parameter configuration dictionary. The scanner adds four keys to the
vocabulary:

- `key` → the C identifier of the shader symbol the value binds to.
- `constant` → binds the value as a Metal function constant, by the name in `key`.
- `allowContinuousConstant` → permits a continuous type as a function constant.
- `pixelUnits` → converts the value to destination pixels for the render. A float or integer is a
  length in image-space units. A point becomes the pixel it names, in the space of `imagePixel`. It
  requires `key`.

The `id` is the parameter's identity in saved projects, and `key` is its binding to the shader.
Renaming a shader symbol changes `key` and leaves saved values intact. IDs run from 1 through
``kFxGripShaderParameterIdMaximum``. FxGrip and the host reserve the IDs above it.

### Values the plug-in computes

A shader can need a number that no control holds, such as a color computed from a custom
parameter. The `values` array declares it without a parameter:

```metal
/* FxGripShader
{
    parameters: [
        { id: 1, type: "angle", name: "Hue", key: "hue" },
    ],
    values: [
        { key: "tint", type: "rgb" },
        { key: "STEPS", type: "integer", constant: true },
    ],
}
*/
```

A value has a `key` and a `type`, and takes `constant`, `allowContinuousConstant`, and `pixelUnits`
as a parameter record does. The type is one that holds numbers: `float`, `percent`, `angle`,
`integer`, `menu`, `toggle`, `switch`, `point`, `rgb`, or `rgba`. The host creates no parameter for
it, so it has no `id`, no control, and nothing in the saved document. The effect sets it in
``FxGripShaderEffect/shaderValuesAtTime:``:

```objc
- (FxGripShaderValues *)shaderValuesAtTime:(CMTime)renderTime
{
    FxGripShaderValues *values = [super shaderValuesAtTime:renderTime];
    [values setComponents:[self tintAtTime:renderTime] forKey:@"tint"];
    [values setDouble:4 forKey:@"STEPS"];
    return values;
}
```

A value binds to the shader the way a parameter with the same `key` does. A uniform member whose
value is not set stays zero, and a required constant whose value is not set refuses the pipeline.
The kernel path binds values the same way.

### Frames at other times

A temporal effect reads the source clip at times other than the render time. The `frames` array
declares each of those frames, and the effect requests them from the host:

```metal
/* FxGripShader
{
    parameters: [
        { id: 1, type: "integer", name: "Width", key: "width", default: 1, minimum: 1, maximum: 100 },
    ],
    frames: [
        { key: "previous", offset: -1, offsetParameter: "width" },
        { key: "next", offset: 1, offsetParameter: "width" },
    ],
}
*/

fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],
                                     texture2d<float> source [[texture(0)]],
                                     texture2d<float> previous [[texture(1)]],
                                     texture2d<float> next [[texture(2)]],
                                     constant FxGripShaderTile &tile [[buffer(1)]])
{
    constexpr sampler bilinear(filter::linear, address::clamp_to_zero);
    return (source.sample(bilinear, in.texCoord)
            + previous.sample(bilinear, fxGripShaderTexCoord(tile, 1, in.imagePixel))
            + next.sample(bilinear, fxGripShaderTexCoord(tile, 2, in.imagePixel))) / 3.0;
}
```

A frame has these keys, and any other key fails the scan:

- `key` → the C identifier of the texture argument the frame binds to.
- `offset` → the number of frames from the render time, a nonzero integer. A negative offset is
  earlier.
- `offsetParameter` → the `key` of an integer parameter or value the offset is multiplied by. With
  `offset: -1` and a Width of 3, `previous` is the frame three frames earlier. It is optional.

The source images arrive in this order: the current frame, each declared frame in metadata order,
then the image parameters. A frame outside the clip arrives with no image and reads as transparent
black. The effect encodes the clip's frame duration under ``kFxGripShaderFrameDurationCoderKey``,
because the host answers no timing question while it schedules the inputs. A host that reports no
frame duration fails the plug-in state with ``kFxGripError_ShaderRenderFailed``.

A subclass that implements `scheduleInputs:pluginCoder:atTime:error:` replaces these requests, so it
starts its list with ``FxGripShaderEffect/shaderInputRequestsWithPluginCoder:atTime:``. A generator
has no source clip, and an ``FxGripShaderGenerator`` whose shader declares frames refuses parameter
creation. A kernel declares frames the same way, and each binds the `Texture2D` its key names.

### Placing an image

A picture-in-picture effect shows an image parameter's image at a point and a scale. The `placements`
array declares it, and the effect computes the bounds, the source tiles, and the coordinates:

```metal
/* FxGripShader
{
    parameters: [
        { id: 1, type: "imageref", name: "Image", key: "overlay" },
        { id: 2, type: "point", name: "Location", key: "location", x: 0.33, y: 0.66 },
        { id: 3, type: "percent", name: "Scale", key: "scale", default: 0.25, minimum: 0, maximum: 1 },
    ],
    placements: [
        { image: "overlay", position: "location", scale: "scale" },
    ],
}
*/

fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],
                                     texture2d<float> source [[texture(0)]],
                                     texture2d<float> overlay [[texture(1)]],
                                     constant FxGripShaderTile &tile [[buffer(1)]])
{
    constexpr sampler bilinear(filter::linear, address::clamp_to_zero);
    float4 over = overlay.sample(bilinear, fxGripShaderTexCoord(tile, 1, in.imagePixel));
    return over + source.sample(bilinear, in.texCoord) * (1.0 - over.a);
}
```

A placement has these keys, and any other key fails the scan:

- `image` → the `key` of the image parameter. An image has one placement.
- `position` → the `key` of a point parameter or value, the center of the image. A point is a fraction
  of the source clip's image, or of the frame in a generator.
- `scale` → the `key` of a float or percent parameter or value, 1 for the image's own size. It is
  optional. A scale of 0 or less hides the image.

`fxGripShaderTexCoord` returns the coordinate in the placed image, below 0 or above 1 where the output
does not show it, so a sampler that clamps to zero draws nothing there. The output grows to hold the
placed image, and each output tile loads the region of the image it shows. A kernel reads the same
coordinate from `gripTexCoord`.

### Draw areas

A shader that draws a shape runs for every pixel of the frame, though most of them show the source. The
`drawAreas` array declares where the shape is:

```metal
/* FxGripShader
{
    parameters: [
        { id: 1, type: "point", name: "Lower Left", key: "lowerLeft", pixelUnits: true, x: 0.25, y: 0.25 },
        { id: 2, type: "point", name: "Upper Right", key: "upperRight", pixelUnits: true, x: 0.75, y: 0.75 },
    ],
    drawAreas: [
        { corners: ["lowerLeft", "upperRight"] },
    ],
}
*/

struct BoxUniforms {
    float2 lowerLeft;
    float2 upperRight;
};

fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],
                                     texture2d<float> source [[texture(0)]],
                                     constant BoxUniforms &box [[buffer(0)]])
{
    constexpr sampler bilinear(filter::linear, address::clamp_to_zero);
    float coverage = fxGripShaderRect(in.imagePixel, box.lowerLeft, box.upperRight);
    return mix(source.sample(bilinear, in.texCoord), float4(1.0, 0.5, 0.0, 1.0), coverage);
}
```

An area has one of these forms, and any other key fails the scan:

- `corners` → the keys of two point parameters or values, at opposite corners in either order.
- `center` and `radius` → the key of a point parameter or value, and the key of a float or integer
  that holds a length in image-space units.

The areas have these effects:

- The output → grows to hold every area.
- The fragment function → runs inside the smallest rectangle that holds every area. Outside it, an
  effect shows its first source image and a generator is transparent.
- A kernel → grows its output the same way, and runs for the whole tile.

### Custom parameter types

`type` names any type FxGrip defines, or a parameter class of your own. Register the class before
the effect's metadata is first read, in the initializer, and use its `+parameterTypeString`:

```objc
- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
    self = [super initWithAPIManager:apiManager];
    if (self != nil) {
        [self registerParameterType:MyHueSaturationParameter.class];
    }
    return self;
}
```

```metal
{ id: 1, type: "huesaturation", name: "Color", flags: ["customui"] },
```

The scan replaces the name with the class's type number. A name that no registered class answers
fails the scan with the block's line, so a misspelled type does not create a parameter.
``FxGripShaderMetadata/metadataWithSource:typeResolver:error:`` scans a source with names an effect
does not register.

### The fragment function

The pipeline compiles the source with a prelude in front of it. The prelude includes
`metal_stdlib`, declares `FxGripShaderVertexOut` and `FxGripShaderTile`, and supplies the
`fxGripShaderTexCoord` and `fxGripShaderImageCoord` functions, the shape functions (see "Shapes"),
and the vertex function. A `#line` directive at its end restores the source's own line numbers, so
a compiler error names the line in the shader file. The effect renders the fragment function named
``kFxGripShaderFragmentFunctionName``, and a subclass names another through
``FxGripShaderEffect/shaderFragmentFunctionName``.

The fragment function receives these bindings:

- `[[stage_in]]` `FxGripShaderVertexOut` → `position`, the destination pixel; `texCoord`, the
  normalized coordinate of that pixel in texture 0; `imagePixel`, the pixel's center in the
  destination's pixel space, the space of its `tilePixelBounds`, with y increasing upward.
- `[[texture(n)]]` → source image n. An empty source, whose tile has no surface, binds
  transparent black.
- A texture argument named by an image or gradient parameter's `key` → that parameter's image
  (see "Images and gradients").
- `[[buffer(0)]]` → the uniform struct.
- `[[buffer(1)]]` `FxGripShaderTile` → the destination bounds, the image bounds, the pixel scale,
  and the coordinate maps (see "Coordinates and pixel transforms").
- A function constant named by a constant parameter's `key` → that parameter's value.

### Coordinates and pixel transforms

A source can cover different bounds than the destination, and an image parameter can arrive at
another resolution. `fxGripShaderTexCoord(tile, n, in.imagePixel)` returns the normalized
coordinate in texture n of the current destination pixel. The pipeline builds the map for each
texture index below ``kFxGripShaderTextureMapLimit`` from the tiles' pixel transforms. A
destination pixel goes to image space through the destination's inverse pixel transform, then
to the texture's pixel space through its tile's pixel transform. `texCoord` is the same map for
texture 0. A texture with no tile, such as a gradient or an empty image, maps the destination
tile onto 0 through 1.

The host can render an image in tiles, so a shader that draws a pattern or a shape places it in the
whole image. `tile.imageBounds` holds the left, bottom, right, and top of the full destination image,
in the same pixel space as `in.imagePixel` and `tile.destinationBounds`.
`fxGripShaderImageCoord(tile, in.imagePixel)` returns the pixel's position in that image, from 0
through 1 along x and y with y increasing upward:

```metal
float2 position = fxGripShaderImageCoord(tile, in.imagePixel);
float2 size = tile.imageBounds.zw - tile.imageBounds.xy;
```

The host renders fewer pixels per image-space unit at a reduced resolution. `tile.pixelScale`
holds the destination's pixels per image-space unit along x and y; render code outside a shader reads
the tile's `pixelScale`, see <doc:TilingAndGeometry>. A float or integer that sets
`pixelUnits` has its value multiplied by `tile.pixelScale.x` before the pipeline sets the
constants and packs the uniforms, so a radius declared in full-resolution pixels covers the same
part of the image at every resolution. A shader that scales x and y separately reads
`tile.pixelScale` itself.

A tile's `imageOrigin` declares the row order of its texture: `kFxImageOrigin_BOTTOM_LEFT` stores
the bottom row first, and `kFxImageOrigin_TOP_LEFT` stores the top row first. `imagePixel` and each
coordinate map follow the origin of their own tile, so y increases upward in both cases and a
source lines up with a destination of the other origin. `position` counts texture rows. A shader
places its shapes with `imagePixel` and samples with `fxGripShaderTexCoord`.

An image with a top-left origin usually has a pixel transform that mirrors y, so the host's own pixel
coordinates increase downward. Motion and Final Cut Pro deliver the image of an image parameter this way.
Their other images have a bottom-left origin, although the FxPlug headers describe the images of Final Cut
Pro as top-left. For a destination with a mirrored transform, `imagePixel`,
`tile.destinationBounds`, `tile.imageBounds`, and a point with `pixelUnits` are mirrored within the
image, and y increases upward there too. Code that converts its own point with `pixelTransform` gets the
host's coordinate instead, so let a point parameter set `pixelUnits`.

### Shapes

Three prelude functions draw antialiased shapes. Each returns the part of the current pixel the shape
covers, from 0 outside through 1 inside, and takes positions and lengths in destination pixels:

- `fxGripShaderRect(in.imagePixel, corner, oppositeCorner)` → an upright rectangle between two
  opposite corners, in either order. An edge between two pixels stays sharp, and an edge inside a
  pixel covers its share of that pixel.
- `fxGripShaderCircle(in.imagePixel, center, radius)` → a circle whose edge blends across one pixel.
- `fxGripShaderEllipse(in.imagePixel, center, radii)` → an ellipse with a radius along x and y.
  Multiply an image-space radius by `tile.pixelScale` for a circle that stays round when the
  destination's horizontal and vertical scales differ.

A radius of 0 or less covers nothing. `mix` blends a color over the source by the coverage:

```metal
float4 color = source.sample(bilinear, in.texCoord);
float coverage = fxGripShaderCircle(in.imagePixel, center, uniforms.radius);
return mix(color, float4(1.0, 0.5, 0.0, 1.0), coverage);
```

The coverage of a point depends on `imagePixel` alone, so a shape that crosses two render tiles meets
at the seam.

### Images and gradients

A texture argument whose name matches the `key` of an image or gradient parameter binds that
parameter's image at the argument's reflected index, and replaces the source image at that
index. ``FxGripShaderPipelineState/textureIndexes`` reports the bound indexes. The argument must
be a `texture2d`.

- An image parameter → the source tile whose `parameterID` matches. The effect schedules an
  image parameter's tile with the effect clip, so its tile is among the source images.
- A gradient parameter → a texture one pixel tall with a sample per column, decoded from the
  plugin state the gradient parameter encodes itself into. Read it with
  `ramp.sample(sampler, float2(t, 0.5))` or `ramp.read(uint2(column, 0))`.
- A parameter that supplies no image, such as an empty image well → a transparent black texture.

### The uniform struct

The layout of the uniform struct comes from Metal reflection. The pipeline builds each render
pipeline with binding reflection and reads the struct at fragment buffer
``kFxGripShaderUniformBufferIndex``. Each member whose name matches the `key` of a non-constant
parameter receives that parameter's value at the member's reflected offset. The compiler's own
alignment applies, so a `float3` member occupies 16 bytes and a `packed_float3` member 12. The
order of the members is independent of the order of the records. A member with no matching
parameter stays zero, and a parameter with no matching member is unused.

A member bound by key must be a scalar or vector whose component count matches the parameter,
as ``FxGripShaderComponentCountForType`` reports. The scalar type converts the value:

- `float` or `half` → the value.
- An integer type → the value rounded to the nearest integer and clamped to the type's range.
- `bool` → `true` for any nonzero value.

### Function constants

A function constant compiles into the pipeline, so each distinct value builds a separate
pipeline. The pipeline sets each constant parameter's value in the `MTLFunctionConstantValues`
it specializes the fragment function with, converted to the constant's declared type. It caches
one pipeline per device, destination pixel format, and constant signature, and keeps
``kFxGripShaderPipelineStateCacheLimit`` of them. ``FxGripShaderPipeline/constantSignatureForValues:``
reports the signature that keys the cache. Every instance of an effect that renders the same
source shares one pipeline, so each device compiles the source once per process. A compile runs
outside the cache lock. A render that needs a pipeline under construction waits for that compile,
and a render that needs any other pipeline proceeds.

A discrete type (integer, toggle, menu, switch) has few values and is allowed as a constant. A
continuous type (float, percent, angle, rgb, rgba, point) produces a new value on every slider
drag, so the scanner refuses it as a constant unless the record sets `allowContinuousConstant`.
A type with no scalar value, such as a gradient or an image, is never a constant.

A required function constant must have a value. A required constant that no constant parameter
binds, or whose parameter has no value, refuses the pipeline. A constant the shader reads only
through `is_function_constant_defined` stays undefined when its parameter has no value.

### Values in the plugin state

The render thread cannot use the retrieval API, so the effect reads the parameters during
`pluginState:atTime:quality:error:` (see <doc:PluginState>).
``FxGripShaderEffect/shaderValuesAtTime:`` collects the value of every keyed parameter into an
``FxGripShaderValues`` snapshot, and the effect encodes it under ``kFxGripShaderValuesCoderKey``
with the host's working primaries and the processing color info. The render decodes the snapshot
and hands it to the pipeline. A parameter the host has not created contributes no value. A
subclass overrides ``FxGripShaderEffect/shaderValuesAtTime:`` to adjust or add values (see "Values
the plug-in computes").

### Color space

`colorSpace` declares the space the shader expects:

- `transfer` → `"linear"` or `"gamma"`. ``FxGripShaderEffect`` writes it to
  `desiredProcessingColorInfo`. The default is `"linear"`.
- `primaries` → `"host"`, `"rec709"`, or `"rec2020"`. `"host"` accepts the host's primaries
  unconverted and is the default. ``FxGripShaderMetadata/primaries`` reports the declared value.

When the declared primaries differ from the host's working primaries, the pipeline converts. A
conversion pass converts each source texture into the declared primaries, the fragment function
renders into an intermediate texture, and a final pass converts the result back into the
destination. Every bound texture converts, keyed images and gradients included. A gamma-encoded
image is unpremultiplied, decoded with the sRGB transfer, converted, encoded, and premultiplied
again. Equal primaries render with no conversion pass.

### Failures

A failed scan returns nil with ``kFxGripError_ShaderMetadataMalformed`` for a block that does not
parse, or ``kFxGripError_ShaderMetadataInvalid`` for a value that fails validation. The error's
``FxGripShaderMetadataErrorLineKey`` holds the source line of the failing block.
``FxGripShaderEffect`` keeps the error in ``FxGripShaderEffect/shaderMetadataError`` and refuses
parameter creation with it. A ``FxGripShaderEffect/shaderResourceName`` whose file is missing or is
not UTF-8 text gives the same property ``kFxGripError_ShaderCompileFailed`` with the file's name. An
effect with no source and no resource name passes its first source image through.

A render fails with one of these errors:

- ``kFxGripError_ShaderCompileFailed`` → the source fails to compile, the fragment function is
  missing, or the pipeline fails to build. The compiler's error is under `NSUnderlyingErrorKey`.
- ``kFxGripError_ShaderBindingInvalid`` → a uniform member, texture argument, or function
  constant does not match the parameter bound to it, or a required constant has no value.
- ``kFxGripError_ShaderRenderFailed`` → the tile has no device or texture, no command queue is
  available, or the command buffer fails.

The pipeline caches a compile or binding failure with the library or pipeline it belongs to, so
a broken shader reports the same error on every render without compiling again.

## Topics

### Scanning

- ``FxGripShaderMetadata``
- ``FxGripShaderTypeResolver``
- ``FxGripShaderPrimaries``
- ``FxGripShaderMetadataErrorLineKey``
- ``kFxGripShaderBlockSentinel``
- ``kFxGripShaderMetadataVersion``
- ``kFxGripShaderParameterIdMaximum``

### The effect

- ``FxGripShaderEffect``
- ``FxGripShaderGenerator``

### The pipeline

- ``FxGripShaderPipeline``
- ``FxGripShaderPipelineState``
- ``FxGripShaderValues``
- ``FxGripShaderComponentCountForType``
- ``kFxGripShaderFragmentFunctionName``
- ``kFxGripShaderVertexFunctionName``
- ``kFxGripShaderUniformBufferIndex``
- ``kFxGripShaderTileBufferIndex``
- ``kFxGripShaderTextureMapLimit``
- ``kFxGripShaderPipelineStateCacheLimit``

### Plugin-state keys

- ``kFxGripShaderValuesCoderKey``
- ``kFxGripShaderHostPrimariesCoderKey``
- ``kFxGripShaderColorInfoCoderKey``
- ``kFxGripShaderFrameDurationCoderKey``

### Metadata keys

- ``kFxGripShaderProperty_Version``
- ``kFxGripShaderProperty_Parameters``
- ``kFxGripShaderProperty_Values``
- ``kFxGripShaderProperty_Frames``
- ``kFxGripShaderProperty_Offset``
- ``kFxGripShaderProperty_OffsetParameter``
- ``kFxGripShaderProperty_Placements``
- ``kFxGripShaderProperty_Image``
- ``kFxGripShaderProperty_Position``
- ``kFxGripShaderProperty_Scale``
- ``kFxGripShaderProperty_DrawAreas``
- ``kFxGripShaderProperty_Corners``
- ``kFxGripShaderProperty_Center``
- ``kFxGripShaderProperty_Radius``
- ``kFxGripShaderProperty_ColorSpace``
- ``kFxGripShaderProperty_Transfer``
- ``kFxGripShaderProperty_Primaries``
- ``kFxGripShaderProperty_Key``
- ``kFxGripShaderProperty_Constant``
- ``kFxGripShaderProperty_AllowContinuousConstant``
- ``kFxGripShaderProperty_PixelUnits``

### Color-space values

- ``kFxGripShaderTransfer_Linear``
- ``kFxGripShaderTransfer_Gamma``
- ``kFxGripShaderPrimaries_Host``
- ``kFxGripShaderPrimaries_Rec709``
- ``kFxGripShaderPrimaries_Rec2020``
