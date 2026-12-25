/*!
	@file       FxGripShaderGenerator.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripShaderGenerator
	@abstract   Implements the output bounds and source tiles of a shader generator.
	@discussion Introduced in FxGrip 0.1.0. FxGripShaderEffect adopts the coder-state render path, so
	            only the pluginCoder geometry callbacks are overridden.
*/

#import "FxGripShaderGenerator.h"

/*!
	@abstract	A generator whose parameters, color space, and render come from a shader.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripShaderGenerator

- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(FxImageTile *)destinationImage
				 pluginCoder:(NSCoder *)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)outError
{
	*destinationImageRect = destinationImage.imagePixelBounds;
	return YES;
}

- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder *)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)outError
{
	FxImageTile *source = sourceImageIndex < sourceImages.count ? sourceImages[sourceImageIndex] : nil;
	BOOL isImageParameter = source.parameterID != 0;
	*sourceTileRect = isImageParameter ? source.imagePixelBounds : kFxRect_Empty;
	return YES;
}

@end
