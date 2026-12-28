# Text and Watermark Images

Turn font, size, and color parameters into text placed on a render tile, rasterize an
attributed string into a Metal texture, and composite a configured text watermark.

## Overview

``FxGripTextImage`` styles and measures text and draws it into a Metal texture. ``FxGripWatermark`` renders a
declarative ``FxGripWatermarkConfiguration`` onto a render tile in one of four layouts.
Both depend only on the base FxGrip tile and the Metal layer, with no dependency on
FxGrip's extension, notification, or licensing subsystems, so a plug-in that drives its
own licensing or activation logic reuses them directly. <doc:Licensing> renders them by
license status, from a configuration declared in the plug-in's registration record.

## Text from parameters

An effect that draws text reads its font, size, and color parameters while it encodes its
state, and draws while it renders. `attributedStringWithText:fontName:fontSize:color:tightLines:`
takes the values the parameters return. The system font replaces a font that is not installed.
The string supports secure coding, so the plug-in coder carries it.

```objc
- (BOOL)pluginCoder:(NSCoder *)coder atTime:(CMTime)renderTime
            quality:(FxQuality)quality error:(NSError **)error
{
    NSAttributedString *text =
        [FxGripTextImage attributedStringWithText:@"Scene 4"
                                         fontName:[(FxGripFontMenuParameter *)self[kFont] valueAtTime:renderTime]
                                         fontSize:[(FxGripFloatParameter *)self[kSize] valueAtTime:renderTime]
                                            color:[(FxGripColorParameter *)self[kColor] valueAtTime:renderTime]
                                       tightLines:YES];
    [coder encodeObject:text forKey:@"text"];
    return YES;
}
```

The render places the text and draws it over the finished picture:

```objc
NSAttributedString *text = [coder decodeObjectOfClass:NSAttributedString.class forKey:@"text"];
CGRect rect = [destinationImage fxg_pixelRectForAttributedString:text
                                                 centeredAtPoint:CGPointMake(0.5, 0.1)];
BOOL ok = [destinationImage fxg_drawAttributedString:text
                                         inPixelRect:rect
                                           colorInfo:self.desiredProcessingColorInfo
                                               error:&error];
```

`fxg_pixelRectForAttributedString:centeredAtPoint:` takes a point parameter's value and applies
the tile's `pixelScale`, so the text covers the same part of the picture in a proxy, a full
resolution, and an enlarged render. `fxg_drawAttributedString:inPixelRect:colorInfo:error:`
blends on the GPU, so the picture under the text keeps its own depth and its values above 1.
The text blends in the encoding `colorInfo` names. `sizeOfAttributedString:` gives the text's
size alone.

## Rasterizing text

Every ``FxGripTextImage`` method is a class method that allocates and returns an
independent object. The primary rasterizer draws an attributed string into a
premultiplied RGBA8 sRGB bitmap and uploads it to a new `MTLTexture` sized to the text
plus padding. Row 0 of the texture is the bottom of the text, so a texture coordinate of 0
reads the bottom. The pixel size is read from the returned texture's `width` and `height`.

```objc
NSDictionary *attributes = @{
    NSFontAttributeName:            [NSFont systemFontOfSize:24],
    NSForegroundColorAttributeName: NSColor.whiteColor,
};
NSAttributedString *string =
    [[NSAttributedString alloc] initWithString:@"Preview" attributes:attributes];

id<MTLTexture> texture = [FxGripTextImage textureForAttributedString:string
                                                             padding:4
                                                              device:device];
```

The method returns nil when the text is empty, the device is nil, a side with its padding is
longer than `kFxGripMaxTextureSide` (16,384 pixels), or texture allocation fails. `textureForAttributedString:padding:options:device:` adds two options:

- `FxGripTextImageTopFirst` → row 0 is the top of the text.
- `FxGripTextImageLinear` → an RGBA16Float texture with linear values, for a shader that renders
  in linear light.

Two convenience methods draw a plain string: `textureForText:font:color:device:`
uses a four-pixel padding, and `textureForText:fontSize:color:device:` draws in Helvetica
and takes color as a `simd_float4` read as sRGB. An on-screen control draws text through its
own `textureForText:fontSize:color:device:`, which puts the top row first.

## Watermark configuration

``FxGripWatermarkConfiguration`` carries the text, typography, and layout.

| Property | Default | Notes |
| --- | --- | --- |
| `text` | — | An empty string renders nothing. |
| `fontName` | Helvetica | An unrecognized name falls back to the system font. |
| `fontSize` | 48 | Font size; one point is one image-space unit. |
| `color` | white | Text color. |
| `angleDegrees` | — | Rotation for the Single and Banner styles. |
| `opacity` | 0.5 | Composite opacity, 0…1. |
| `blur` | — | Shadow blur radius in image-space units; applies only when `shadowColor` is set. |
| `shadowColor` | nil | nil draws no shadow. |
| `style` | DiagonalTiled | The layout. |
| `tileSpacing` | 80 × 80 | Gap between repeats for DiagonalTiled, in image-space units. |
| `corner` | BottomRight | Anchor for the Corner style. |
| `inset` | 24 | Edge inset for the Corner style, in image-space units. |

An image-space unit is one pixel when the host renders at full resolution and half a pixel at half
resolution. The watermark multiplies `fontSize`, `blur`, `tileSpacing`, and `inset` by the larger
axis of the tile's `pixelScale`, so it covers the same part of the picture while a host plays at
reduced resolution, while it is paused, and in an export. In a Motion template that Final Cut Pro
enlarges to a bigger project, the watermark is enlarged with the picture. One factor for both axes
keeps the proportions of the letters.

Three factory methods seed a configuration: `configurationWithText:` uses every default,
`trialConfigurationWithText:` builds the diagonally tiled semi-transparent trial look, and
`centeredConfigurationWithText:` builds a single centered watermark at 50% opacity.

## Watermark styles

``FxGripWatermarkStyle`` chooses how the text covers the frame:

- `FxGripWatermarkStyleSingle` → one placement centered on the frame, rotated by
  `angleDegrees`.
- `FxGripWatermarkStyleDiagonalTiled` → the text repeated across the frame on a grid,
  fixed at 45 degrees.
- `FxGripWatermarkStyleBanner` → one placement scaled to span the frame width, centered
  vertically, rotated by `angleDegrees`.
- `FxGripWatermarkStyleCorner` → one placement pinned to a ``FxGripWatermarkCorner`` with
  an inset, no rotation.

## Rendering a watermark

Build a watermark from a configuration and composite it onto the destination tile.
`renderOntoImageTile:colorInfo:error:` returns YES with no change when the text is empty, and NO
with an error set when the tile has no backing device or the Metal work fails.

```objc
FxGripWatermarkConfiguration *config =
    [FxGripWatermarkConfiguration trialConfigurationWithText:@"UNLICENSED"];
config.style = FxGripWatermarkStyleDiagonalTiled;

FxGripWatermark *watermark = [FxGripWatermark watermarkWithConfiguration:config];

NSError *error = nil;
BOOL ok = [watermark renderOntoImageTile:destinationImage
                               colorInfo:self.desiredProcessingColorInfo
                                   error:&error];
```

`watermarkImageForSize:scale:device:` builds the watermark as a Core Image cropped to a frame of
the given pixel size, so the generated image is inspected without a render tile. The scale is the
frame's pixels per image-space unit. `watermarkImageForSize:device:` takes a scale of 1. The image
is opaque; the configuration's opacity applies when the image is composited.

## Drawing onto a tile

The compositing path lives on the `FxImageTile` `FxGripText` category.
`fxg_compositeCIImage:opacity:error:` blends a Core Image positioned in the texture's pixel
space over the tile's output texture. `fxg_drawText:attributes:atPixelPoint:error:` rasterizes
text and composites it at native resolution. The watermark draws through
`fxg_compositeCIImage:opacity:error:`.

Each of the three has a form with `colorInfo:`. An effect passes its `desiredProcessingColorInfo`
there, and a color then looks the same in linear light and in video gamma. The host names a
gamma-encoded `colorSpace` for a linear tile too, so the form without `colorInfo:` is for an effect
that renders in video gamma.

The GPU blends the overlay into the output texture. The picture beside the overlay keeps its
exact values, so a high dynamic range picture stays one. Core Image converts the overlay's colors
to the tile's `colorSpace`, and the blend happens in that space. A tile with no RGB color space
takes sRGB values.

`fxg_drawAttributedString:inPixelRect:colorInfo:error:` scales text to a rectangle of the image,
so it keeps its place and size at each render resolution. See <doc:TilingAndGeometry> for the
tile category and its coordinate helpers.

## Topics

### Text

- ``FxGripTextImage``
- ``FxGripTextImageOptions``

### Watermark

- ``FxGripWatermark``
- ``FxGripWatermarkConfiguration``
- ``FxGripWatermarkStyle``
- ``FxGripWatermarkCorner``

### Related

- <doc:ImageBuffer>
