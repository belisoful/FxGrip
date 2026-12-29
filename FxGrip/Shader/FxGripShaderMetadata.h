/*!
	@file       FxGripShaderMetadata.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-29
	@header     FxGripShaderMetadata
	@abstract   The scanner and validator for the parameter metadata a shader declares in its source.
	@discussion Introduced in FxGrip 0.1.0. A shader declares its controls and its color space in a
	            block comment that opens with the FxGripShader sentinel and holds JSON5. The scanner
	            finds every such block, parses it, validates it, and exposes the parameter
	            configuration records the effect's parameter factory consumes. The class needs no
	            host and no Metal device.
*/

#ifndef FxGripShaderMetadata_h
#define FxGripShaderMetadata_h

#import <Foundation/Foundation.h>
#import <FxPlug/FxTypes.h>
#import <FxGrip/FxGripTypes.h>

NS_ASSUME_NONNULL_BEGIN

/*! The word that marks a block comment as shader metadata. It follows the comment opener. */
#define kFxGripShaderBlockSentinel				@"FxGripShader"

/*! The highest metadata version this release reads. */
#define kFxGripShaderMetadataVersion			(1)

/*! The highest parameter ID a shader may declare. FxGrip and the host reserve the IDs above it. */
#define kFxGripShaderParameterIdMaximum			(9979)

/*! The top-level metadata key for the metadata version number. */
#define kFxGripShaderProperty_Version			@"version"
/*! The top-level metadata key for the array of parameter configuration records. */
#define kFxGripShaderProperty_Parameters		@"parameters"
/*! The top-level metadata key for the array of values the plug-in computes for the render, which are no parameters. */
#define kFxGripShaderProperty_Values			@"values"
/*! The top-level metadata key for the array of source frames the render needs at other times. */
#define kFxGripShaderProperty_Frames			@"frames"
/*! The top-level metadata key for the array of image parameters the output shows at a point and a scale. */
#define kFxGripShaderProperty_Placements		@"placements"
/*! The top-level metadata key for the array of areas that bound where the shader draws. */
#define kFxGripShaderProperty_DrawAreas			@"drawAreas"
/*! The top-level metadata key for the names of the textures the effect makes for the render. */
#define kFxGripShaderProperty_Textures			@"textures"
/*! The top-level metadata key for the names of the buffers the effect fills for the render. */
#define kFxGripShaderProperty_Buffers			@"buffers"
/*! The top-level metadata key for how far the shader reads beside each pixel, in image-space units. */
#define kFxGripShaderProperty_Margin			@"margin"
/*! The top-level metadata key for how far the shader reads beside each pixel, in pixels of the image at any resolution. */
#define kFxGripShaderProperty_MarginPixels		@"marginPixels"
/*! The top-level metadata key for the border the output adds around the image, in image-space units. */
#define kFxGripShaderProperty_Grow				@"grow"
/*! The top-level metadata key for the images the output covers. */
#define kFxGripShaderProperty_Output			@"output"
/*! The top-level metadata key that, with false, leaves the frame at the render time out of the requests. */
#define kFxGripShaderProperty_Current			@"current"
/*! The top-level metadata key for the mask and the mix that blend the result over the source. */
#define kFxGripShaderProperty_Mask				@"mask"
/*! The top-level metadata key for how a kernel's samplers read. */
#define kFxGripShaderProperty_Sampler			@"sampler"
/*! The top-level metadata key for the color space the shader expects. */
#define kFxGripShaderProperty_ColorSpace		@"colorSpace"
/*! The color-space key for the transfer function: "linear" or "gamma". */
#define kFxGripShaderProperty_Transfer			@"transfer"
/*! The color-space key for the primaries: "host", "rec709", or "rec2020". */
#define kFxGripShaderProperty_Primaries			@"primaries"

/*! The parameter key naming the shader symbol the parameter's value binds to. */
#define kFxGripShaderProperty_Key				@"key"
/*! The parameter key that binds the value as a Metal function constant. */
#define kFxGripShaderProperty_Constant			@"constant"
/*! The parameter key that permits a continuous parameter type as a function constant. */
#define kFxGripShaderProperty_AllowContinuousConstant	@"allowContinuousConstant"
/*! The parameter key that converts a float or integer length, or a point's position, to destination pixels for the render. */
#define kFxGripShaderProperty_PixelUnits		@"pixelUnits"

/*! The value key for the number of elements of an array. */
#define kFxGripShaderProperty_Count				@"count"
/*! The most elements a frame's array of textures holds. */
#define kFxGripShaderFrameElementLimit			(64)
/*! The elements a histogram parameter binds: five levels of each channel, then five that all channels share. */
#define kFxGripShaderHistogramElementCount		(10)
/*! The value key for the names of the parameters and values whose components fill it. */
#define kFxGripShaderProperty_From				@"from"
/*! The value key for the shutter whose samples fill the array, an object. */
#define kFxGripShaderProperty_Shutter			@"shutter"
/*! The shutter key for how long the shutter is open: the key of a float in frames or of an angle, or a number of frames. */
#define kFxGripShaderProperty_Length			@"length"
/*! The shutter key for the FxGripShutterPhase: the key of a menu or an integer, or a number. */
#define kFxGripShaderProperty_Phase				@"phase"
/*! The shutter key for the number of samples: the key of an integer, or a number. */
#define kFxGripShaderProperty_Samples			@"samples"

/*! The frame key for the signed number of frames from the render time: -1 is the previous frame and 1 is the next.
	A name in place of the number takes the offset from that parameter or value. */
#define kFxGripShaderProperty_Offset			@"offset"
/*! The frame key naming the integer parameter or value the offset is multiplied by. */
#define kFxGripShaderProperty_OffsetParameter	@"offsetParameter"

/*! The frame key for how an offset between two frames is rounded. */
#define kFxGripShaderProperty_Round				@"round"

/*! The key naming an image: the image parameter a placement shows, a frame comes from, a mask reads, or a value describes. */
#define kFxGripShaderProperty_Image				@"image"
/*! The placement key naming the point parameter or value that holds the center of the image. */
#define kFxGripShaderProperty_Position			@"position"
/*! The placement key naming the float or percent parameter or value that scales the image, or the point that holds a scale for x and y. */
#define kFxGripShaderProperty_Scale				@"scale"
/*! The placement key naming the point parameter or value that holds the place of the image that lies at the position, as a fraction of the image. */
#define kFxGripShaderProperty_Anchor			@"anchor"
/*! The placement key naming the point parameter or value that moves the image, in image-space units. */
#define kFxGripShaderProperty_Translation		@"translation"
/*! The placement key naming the angle parameter or value that turns the image counterclockwise. */
#define kFxGripShaderProperty_Rotation			@"rotation"
/*! The placement key naming the point parameter or value that holds the horizontal and the vertical skew. */
#define kFxGripShaderProperty_Skew				@"skew"
/*! The placement key that, with false, keeps the image from enlarging the output. */
#define kFxGripShaderProperty_Grows				@"grows"

/*! The mask key naming the toggle that applies the effect outside the mask. */
#define kFxGripShaderProperty_Invert			@"invert"
/*! The mask key naming the float or percent that blends the source, at 0, with the result, at 1. */
#define kFxGripShaderProperty_Mix				@"mix"

/*! The sampler key for what a kernel reads outside a texture. */
#define kFxGripShaderProperty_Address			@"address"

/*! The draw-area key for the names of two point parameters or values at opposite corners of a rectangle. */
#define kFxGripShaderProperty_Corners			@"corners"
/*! The draw-area key naming the point parameter or value at the center of a circle. */
#define kFxGripShaderProperty_Center			@"center"
/*! The draw-area key naming the float or integer parameter or value that holds a circle's radius in image-space units. */
#define kFxGripShaderProperty_Radius			@"radius"

/*! The image name of the effect's source clip, for a placement and for a value. An image parameter of this name takes precedence. */
#define kFxGripShaderImage_Source				@"source"

/*! The output value for an output that covers the source clip and no image parameter. */
#define kFxGripShaderOutput_Clip				@"clip"

/*! The round value for the nearest frame, the default. */
#define kFxGripShaderRound_Nearest				@"nearest"
/*! The round value for the frame before a fractional offset. */
#define kFxGripShaderRound_Down					@"down"
/*! The round value for the frame after a fractional offset. */
#define kFxGripShaderRound_Up					@"up"

/*! The address value that repeats the edge texel, the default. */
#define kFxGripShaderAddress_ClampToEdge		@"clampToEdge"
/*! The address value that reads transparent black. */
#define kFxGripShaderAddress_ClampToZero		@"clampToZero"
/*! The address value that repeats the texture. */
#define kFxGripShaderAddress_Repeat				@"repeat"

/*! The most elements an array value holds. */
#define kFxGripShaderElementLimit				(1024)

/*! The transfer value for linear-light processing. */
#define kFxGripShaderTransfer_Linear			@"linear"
/*! The transfer value for video-gamma processing. */
#define kFxGripShaderTransfer_Gamma				@"gamma"

/*! The primaries value for a shader that accepts the host's primaries. */
#define kFxGripShaderPrimaries_Host				@"host"
/*! The primaries value for a shader authored against Rec. 709 primaries. */
#define kFxGripShaderPrimaries_Rec709			@"rec709"
/*! The primaries value for a shader authored against Rec. 2020 primaries. */
#define kFxGripShaderPrimaries_Rec2020			@"rec2020"

/*! The error userInfo key holding the 1-based source line of the block that failed, as an NSNumber. */
FOUNDATION_EXPORT NSString * const FxGripShaderMetadataErrorLineKey;

/*!
	@enum		FxGripShaderPrimaries
	@abstract	The color primaries a shader expects its input and output in.
*/
typedef NS_ENUM(NSInteger, FxGripShaderPrimaries) {
	/*! The shader accepts the host's primaries unconverted. */
	FxGripShaderPrimariesHost = 0,
	/*! The shader expects Rec. 709 primaries. */
	FxGripShaderPrimariesRec709,
	/*! The shader expects Rec. 2020 primaries. */
	FxGripShaderPrimariesRec2020,
};

/*! Resolves a parameter type name FxGrip does not define to a parameter type; FxParameterType_None refuses it. */
typedef FxParameterType (^FxGripShaderTypeResolver)(NSString *typeName);

/*!
	@class		FxGripShaderMetadata
	@abstract	The parsed and validated metadata blocks of one shader source.
	@discussion	Introduced in FxGrip 0.1.0. A metadata block is a block comment whose opener starts a
				line and is followed by the sentinel word. The block ends at the comment close, the
				same place the Metal compiler ends it. The body is JSON5, so it accepts trailing
				commas and line comments. A parameter record uses the parameter configuration
				vocabulary the rest of FxGrip uses, so every parameter type FxGrip creates is available
				to a shader. A source may hold several blocks. Their parameter, value, frame,
				placement, draw-area, texture, and buffer arrays concatenate in source order. Any other top-level key
				may appear in one block only. Top-level keys the scanner does not recognize pass
				through in properties. Validation applies these rules:

	- `id` → required; an integer from 1 through kFxGripShaderParameterIdMaximum; unique.
	- `type` → required; a type name or number that resolves to a parameter type. The name of a custom
	  type resolves through the scan's type resolver.
	- `name` → required; a string.
	- `key` → optional; a C identifier naming the shader symbol; unique.
	- `constant` → optional boolean; requires `key`.
	- A discrete type (integer, toggle, menu, switch) → allowed as a constant.
	- A continuous type (float, percent, angle, rgb, rgba, point) → allowed as a constant only
	  with `allowContinuousConstant`, because each distinct value compiles a pipeline.
	- Any other type → never a constant.
	- `pixelUnits` → optional boolean; requires `key`; true only on a float, integer, or point type.
	- A group's nested parameters → an array whose children follow the same rules.
	- `values` → an array of objects, each a value the plug-in computes for the render. A value needs
	  a `key` no parameter or other value has and a `type` that binds to a uniform member. It takes
	  `constant`, `allowContinuousConstant`, and `pixelUnits` with the rules above. It needs no `id`
	  or `name`, because the host creates no parameter for it.
	- A value's `count` → optional; an integer from 1 through kFxGripShaderElementLimit that makes the
	  value an array. An array takes neither `constant` nor `pixelUnits`.
	- A value's `from` → optional; the keys of parameters or values that hold numbers, whose components
	  together number those of the value.
	- A value's `shutter` → optional; an object for a float with a `count` and no `from` or `image`. Its
	  `length` is the key of a float or an angle, `phase` that of a menu or an integer, `offset` that of a
	  float, and `samples` that of an integer. Each can be a number in place of a key, and all but `length`
	  are optional.
	- A value's `image` → optional; `source` or the key of an image parameter or frame. The type is
	  toggle or rgba, or float for a frame with a `round` of `down` or `up`, and the value takes no `from`.
	  A `count` requires a frame that takes its offsets from an array of the same `count`.
	- A `frames` offset that names an array value → at most kFxGripShaderFrameElementLimit elements.
	- `frames` → an array of objects, each a frame of the effect's source clip, or of an image
	  parameter, at another time. A frame needs a `key` no parameter, value, or other frame has, and an
	  `offset`: a nonzero 32-bit integer, or the key of a float or integer parameter or value. `image` is
	  optional, holds the key of an image parameter, and permits an offset of 0. `offsetParameter` is
	  optional beside an integer offset and holds the key of an integer parameter or value. `round` is
	  optional beside a key and holds `nearest`, `down`, or `up`. A frame has no other key.
	- `placements` → an array of objects, each with an `image` no other placement has, `source` or the
	  key of an image parameter, and the `position` key of a point parameter or value. `scale`, `anchor`,
	  `translation`, `rotation`, and `skew` are optional and hold the key of a parameter or value: a
	  float, percent, or point for the scale, an angle for the rotation, and a point for the others.
	  `grows` is an optional boolean. A placement has no other key.
	- `drawAreas` → an array of objects. An area holds either `corners`, the keys of two point
	  parameters or values, or `center`, the key of one, with `radius`, the key of a float or integer
	  parameter or value. An area has no other key.
	- `textures` and `buffers` → arrays of names, each a C identifier no other record has.
	- `margin`, `marginPixels`, and `grow` → each a number of 0 or more, or the key of a float or integer parameter or value.
	- `output` → `clip`.
	- `current` → a boolean; false requires `frames`.
	- `mask` → an object holding only `image`, the key of an image parameter, `invert`, the key of a
	  toggle, and `mix`, the key of a float or percent. It needs `image` or `mix`, and the frame at the
	  render time.
	- `sampler` → an object holding only `address`: `clampToEdge`, `clampToZero`, or `repeat`.
	- The `default` of an rgb or rgba parameter → an object of `red`, `green`, `blue`, and `alpha` numbers
	  with an optional `colorspace`, an array or a string of three or four numbers, or the channels in the
	  record itself. The record in parameters holds the object.
	- `colorSpace` → an object holding only `transfer` and `primaries`.
	- `version` → optional; an integer from 1 through kFxGripShaderMetadataVersion.
*/
@interface FxGripShaderMetadata : NSObject

/*!
	@method		metadataWithSource:error:
	@abstract	Scans and validates the metadata blocks of a shader source; nil with an error on failure.
	@discussion	Introduced in FxGrip 0.1.0. A source with no metadata block yields metadata with no
				parameters and the default color space. A failure fills error with
				kFxGripError_ShaderMetadataMalformed or kFxGripError_ShaderMetadataInvalid and the
				failing block's line under FxGripShaderMetadataErrorLineKey.
*/
+ (nullable instancetype)metadataWithSource:(NSString *)source error:(NSError * _Nullable *)error;

/*!
	@method		metadataWithSource:typeResolver:error:
	@abstract	Scans a shader source as metadataWithSource:error: does, with names for custom parameter types.
	@param		source			The shader source.
	@param		typeResolver	Resolves a `type` name FxGrip does not define; nil refuses every such name.
	@param		error			Receives the failure.
	@discussion	Introduced in FxGrip 0.1.0. A record whose name the resolver answers holds the type number
				in place of the name, so the parameter configuration that reads the record needs no
				resolver. A name FxGrip defines keeps its own type and does not reach the resolver.
				FxGripShaderEffect resolves the names of its registered parameter classes.
*/
+ (nullable instancetype)metadataWithSource:(NSString *)source
							   typeResolver:(nullable FxGripShaderTypeResolver NS_NOESCAPE)typeResolver
									  error:(NSError * _Nullable *)error;

/*! Reads a UTF-8 shader source file and scans it as metadataWithSource:error: does. */
+ (nullable instancetype)metadataWithContentsOfURL:(NSURL *)url error:(NSError * _Nullable *)error;

- (instancetype)init NS_UNAVAILABLE;

/*! The top-level parameter records in source order, with group children still nested. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *parameters;

/*! Every parameter record in source order, each group's children following the group. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *allParameters;

/*! The records of the values the plug-in computes for the render, in source order. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *values;

/*! The records of the source frames the render needs at other times, in source order. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *frames;

/*! The records of the image parameters the output shows at a point and a scale, in source order. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *placements;

/*! The records of the areas that bound where the shader draws, in source order. */
@property (readonly, copy) NSArray<NSDictionary<NSString *, id> *> *drawAreas;

/*! The names of the textures the effect makes for the render, in source order. */
@property (readonly, copy) NSArray<NSString *> *textureKeys;

/*! The names of the buffers the effect fills for the render, in source order. */
@property (readonly, copy) NSArray<NSString *> *bufferKeys;

/*! The merged top-level keys of every block, with each array the scanner recognizes concatenated. */
@property (readonly, copy) NSDictionary<NSString *, id> *properties;

/*! The number of metadata blocks in the source. */
@property (readonly) NSUInteger blockCount;

/*! The processing color info the shader expects. Defaults to kFxImageColorInfo_RGB_LINEAR. */
@property (readonly) FxImageColorInfo processingColorInfo;

/*! The primaries the shader expects. Defaults to FxGripShaderPrimariesHost. */
@property (readonly) FxGripShaderPrimaries primaries;

/*! The parameter record whose key matches, at any nesting depth; nil when none does. */
- (nullable NSDictionary<NSString *, id> *)parameterForKey:(NSString *)key;

/*! The record that binds the shader symbol: the parameter or the value whose key matches; nil when none does. */
- (nullable NSDictionary<NSString *, id> *)bindingForKey:(NSString *)key;

/*! The parameter type of the parameter or value whose key matches; FxParameterType_None when none does. */
- (FxParameterType)bindingTypeForKey:(NSString *)key;

/*!
	@method		elementCountForKey:
	@abstract	The number of elements of the array a key binds; 0 for a key that binds one value or none.
	@discussion	Introduced in FxGrip 0.1.0. A value has its `count`, and a histogram parameter has
				kFxGripShaderHistogramElementCount.
*/
- (NSUInteger)elementCountForKey:(NSString *)key;

/*! The frame record whose key matches; nil when none does. */
- (nullable NSDictionary<NSString *, id> *)frameForKey:(NSString *)key;

/*! The parameter record with the ID, at any nesting depth; nil when none has it. */
- (nullable NSDictionary<NSString *, id> *)parameterWithID:(FxParameterId)parameterID;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderMetadata_h */
