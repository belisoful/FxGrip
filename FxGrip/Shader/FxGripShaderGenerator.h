/*!
	@file       FxGripShaderGenerator.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripShaderGenerator
	@abstract   The shader effect for a generator, which draws with no source clip.
	@discussion Introduced in FxGrip 0.1.0. FxGripShaderGenerator subclasses FxGripShaderEffect and
	            supplies the output bounds and source tiles a generator needs, as
	            FxGripTileableGenerator does for FxGripTileableEffect.
*/

#ifndef FxGripShaderGenerator_h
#define FxGripShaderGenerator_h

#import <FxGrip/FxGripShaderEffect.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@class		FxGripShaderGenerator
	@abstract	A generator whose parameters, color space, and render come from a shader.
	@discussion	Introduced in FxGrip 0.1.0. The output covers the destination image's pixel bounds. A
				generator has no source clip, so its source images are the images of its image
				parameters, and the class requests the full image of each. A source image that is not
				an image parameter's requests no pixels. The registration record names the
				FxGenerator protocol, and everything else is the same as for FxGripShaderEffect.
*/
@interface FxGripShaderGenerator : FxGripShaderEffect

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderGenerator_h */
