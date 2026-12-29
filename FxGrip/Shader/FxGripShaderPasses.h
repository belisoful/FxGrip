/*!
	@file       FxGripShaderPasses.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderPasses
	@abstract   The render passes FxGrip supplies: the mask and mix of a shader effect, and the fit of a picture.
	@discussion Introduced in FxGrip 0.1.0. Each pass is a fragment function that runs through an
	            FxGripShaderPipeline of its own. This header is private to the framework.
*/

#ifndef FxGripShaderPasses_h
#define FxGripShaderPasses_h

#import "FxGripShaderPipelineInternal.h"

NS_ASSUME_NONNULL_BEGIN

/*! YES when the metadata's mask changes the result: the mask image has a picture, or the mix is below 1. */
BOOL FxGripShaderMaskApplies(FxGripShaderGeometry geometry);

/*!
	Encodes the blend of the source clip with result into output. The amount of the result is the mix times the
	alpha of the mask image, or times what the alpha leaves when the mask is inverted. The mask is 0 outside its
	image. The source shows in its own place. All three images are in the host's color space.
*/
BOOL FxGripShaderEncodeMask(FxGripShaderGeometry geometry,
							id<MTLTexture> result,
							id<MTLTexture> output,
							id<MTLCommandBuffer> commandBuffer,
							NSError *_Nullable *_Nullable error);

/*!
	Draws a texture with bilinear filtering over the region of regionTile, or over the whole image of
	destinationTile without one. The rows of the texture follow those of the tile it covers. The texture's
	size need not match the region's. The rest of the destination is transparent. The call waits for the GPU.
*/
BOOL FxGripShaderDrawTexture(id<MTLTexture> texture,
							 FxImageTile *_Nullable regionTile,
							 FxImageTile *destinationTile,
							 NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderPasses_h */
