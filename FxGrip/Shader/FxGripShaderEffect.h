/*!
	@file       FxGripShaderEffect.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-29
	@header     FxGripShaderEffect
	@abstract   The tileable effect that builds its parameters, color space, and render from a shader.
	@discussion Introduced in FxGrip 0.1.0. A subclass supplies a shader source. The effect scans the
	            source's metadata blocks, appends the declared parameters to its parameter
	            configuration, and adopts the declared transfer function as its processing color
	            info. It encodes the bound parameter values into the plugin state, compiles the
	            source through FxGripShaderPipeline, and renders each tile with the values bound.
*/

#ifndef FxGripShaderEffect_h
#define FxGripShaderEffect_h

#import <FxGrip/FxGripTileableEffect.h>
#import <FxGrip/FxGripShaderMetadata.h>
#import <FxGrip/FxGripShaderPipeline.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class		FxGripShaderEffect
	@abstract	A tileable effect whose parameters, color space, and render come from a shader.
	@discussion	Introduced in FxGrip 0.1.0. The effect reads shaderSource once, on the first access
				to shaderMetadata. properties:error: sets desiredProcessingColorInfo to the
				metadata's processingColorInfo, and an effect property in the registration record
				still takes precedence. Parameter creation proceeds as follows:

	- The metadata fails to scan → addParametersWithError: returns NO with the scan error.
	- A shader parameter ID matches a parameter the plugin declares elsewhere → NO with
	  kFxGripError_ShaderMetadataInvalid.
	- A shader parameter type has no registered parameter class → NO with
	  kFxGripError_ShaderMetadataInvalid.
	- An FxGripShaderGenerator's metadata declares a frame without an `image` → NO with
	  kFxGripError_ShaderMetadataInvalid, because a generator has no source clip.
	- Otherwise → the shader parameters follow the declared plugin parameters in creation order.

	The effect conforms to FxGripTileableEffectCoderState. pluginCoder:atTime:quality:error:
	encodes shaderValuesAtTime:, the host's working primaries, and the processing color info,
	because the render thread cannot use the retrieval API.
	renderDestinationImage:sourceImages:pluginCoder:atTime:error: decodes them, decodes the
	texture of each keyed gradient from the state the gradient parameter encodes, and renders
	through shaderPipeline. The pipeline sets each constant parameter as a Metal function
	constant, packs the other bound parameters into the uniform struct by key, and converts
	the primaries when the metadata declares rec709 or rec2020. An effect with no shader
	pipeline passes its first source image through. An effect whose metadata declares frames
	schedules the current frame and each declared frame as inputs. The geometry callbacks keep the inherited
	default bounds unless the metadata declares placements, draw areas, `grow`, `output`, or a
	`mask`. The output then covers the sources, the mask image excepted, each placed image where the output shows it, and the draw areas, with the border
	`grow` declares. A placed image loads the region a tile shows, and `margin` and `marginPixels` widen the region of every
	source. A subclass that overrides a geometry callback calls super to start from these. FxGripKernelEffect subclasses this effect to render a Slang compute
	kernel in place of a fragment function.
*/
@interface FxGripShaderEffect : FxGripTileableEffect <FxGripTileableEffectCoderState>

/*!
	@method		shaderResourceName
	@abstract	The name of the shader file in the plug-in's bundle, without its extension. Defaults to nil.
	@discussion	Introduced in FxGrip 0.1.0. A subclass overrides this to name its `.metal` file, and the
				default shaderSource reads it. The bundle is the one that holds the subclass. The file
				is a text resource there, not a source Xcode compiles into a Metal library. A name
				whose file is missing or is not UTF-8 text gives shaderMetadataError the code
				kFxGripError_ShaderCompileFailed, and parameter creation fails with it. An
				FxGripKernelEffect names its `.slang` file.

	A line `#include "Shared.metal"` takes in another text resource of the same bundle, once for each file,
	and that file can include others. The metadata block belongs in the shader file itself.
*/
- (nullable NSString *)shaderResourceName;

/*!
	@method		shaderSource
	@abstract	The shader source whose metadata defines the effect's parameters.
	@discussion	Introduced in FxGrip 0.1.0. Defaults to the text of the file shaderResourceName names, and
				to nil when it names none. A subclass that builds its shader text, or keeps it
				elsewhere, overrides this. A nil source with no resource name gives the effect no
				shader parameters and no shader pipeline.
*/
- (nullable NSString *)shaderSource;

/*!
	@method		shaderFragmentFunctionName
	@abstract	The fragment function the effect renders. Defaults to kFxGripShaderFragmentFunctionName.
	@discussion	Introduced in FxGrip 0.1.0. A subclass overrides this to render a function of another
				name. The effect reads the name once, when it scans shaderSource.
*/
- (NSString *)shaderFragmentFunctionName;

/*!
	@property	shaderMetadata
	@abstract	The scanned metadata of shaderSource; nil when the source is nil or fails to scan.
	@discussion	Introduced in FxGrip 0.1.0. The first access scans the source. Later accesses return
				the same object.
*/
@property (readonly, nullable) FxGripShaderMetadata *shaderMetadata;

/*! The error from reading the file shaderResourceName names or from scanning shaderSource; nil when both succeed or there is no source. */
@property (readonly, nullable) NSError *shaderMetadataError;

/*!
	@property	shaderPipeline
	@abstract	The pipeline that compiles and renders shaderSource; nil when shaderMetadata is nil.
	@discussion	Introduced in FxGrip 0.1.0. The pipeline is the process-wide one for the source and
				shaderFragmentFunctionName, so every instance of the effect shares its compiled
				libraries and pipeline states.
*/
@property (readonly, nullable) FxGripShaderPipeline *shaderPipeline;

/*!
	@method		shaderParameterForKey:
	@abstract	The created parameter whose metadata key matches; nil when none does.
	@discussion	Introduced in FxGrip 0.1.0. The key is the shader symbol the metadata binds the
				parameter to. The result is nil until the host has created the parameters.
*/
- (nullable id<FxGripParameter>)shaderParameterForKey:(NSString *)key;

/*!
	@method		shaderValuesAtTime:
	@abstract	The values of the keyed parameters at a render time.
	@discussion	Introduced in FxGrip 0.1.0. The effect calls this during pluginCoder:atTime:quality:error:,
				while the retrieval API is valid. Each keyed record whose parameter exists and has a
				scalar value contributes its components:

	- float, percent, angle → the value.
	- integer, menu → the value.
	- toggle, switch → 1 for on and 0 for off.
	- point → x and y.
	- rgb → red, green, and blue.
	- rgba → red, green, blue, and alpha.
	- histogram → an array of ten vectors of red, green, blue, and alpha: black in, black out, white in,
	  white out, and gamma of each channel, then the same five that red, green, and blue share.
	- A parameter the host has not created, or any other type → no value.

	A subclass overrides this to adjust or add values, and calls super for the bound
	parameters. The records under the metadata's `values` key contribute nothing here, so the
	override sets each of them by its key. The effect fills a value with a `from` list after this
	method returns, unless the override set it, and a value with an `image` while it renders.
*/
- (FxGripShaderValues *)shaderValuesAtTime:(CMTime)renderTime;

/*!
	@method		prepareShaderValues:destinationImage:sourceImages:pluginCoder:atTime:error:
	@abstract	Sets the values that are known only while a tile renders. The default does nothing.
	@param		values				The values of this render. Every change reaches the shader.
	@param		destinationImage	The tile to render.
	@param		sourceImages		The source tiles.
	@param		pluginCoder			The plug-in state.
	@param		renderTime			The render time.
	@param		outError			Receives the failure.
	@return		YES to render; NO fails the render with outError.
	@discussion	Introduced in FxGrip 0.1.0. FxGripShaderEffect and FxGripKernelEffect call this before each
				tile, once the plug-in state is decoded and the values that describe an image are set. A
				subclass sets what depends on the tiles, such as a number of samples, and the textures and
				bytes of the names under `textures` and `buffers`. The parameter APIs do not answer here.
				Several render threads can call this at once. The host has already delivered the inputs, so a
				change to a value that a frame, a placement, a draw area, a margin, or `grow` names does not
				change them.
*/
- (BOOL)prepareShaderValues:(FxGripShaderValues *)values
		   destinationImage:(FxImageTile *)destinationImage
			   sourceImages:(NSArray<FxImageTile *> *)sourceImages
				pluginCoder:(NSCoder *)pluginCoder
					 atTime:(CMTime)renderTime
					  error:(NSError * _Nullable *)outError;

/*!
	@method		shaderInputRequestsWithPluginCoder:atTime:
	@abstract	The input requests for the current frame and each frame the metadata declares.
	@discussion	Introduced in FxGrip 0.1.0. The effect schedules these requests itself. A subclass that
				implements scheduleInputs:pluginCoder:atTime:error: replaces them, so it starts its own
				list with this array and appends to it. The current frame comes first unless `current` is
				false, and each declared frame follows in metadata order, `offset` frames from the render time,
				multiplied by the value of `offsetParameter`. A frame whose offset is a key, or that names an
				image parameter, shares an equal request before it. An offset that is an array gives a request
				for each element it holds. Every request of the clip includes the filters applied before the
				effect. The array is empty when the metadata declares no frames.
*/
- (NSArray<FxImageTileRequest *> *)shaderInputRequestsWithPluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderEffect_h */
