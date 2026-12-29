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
#import "FxGripShaderEffectInternal.h"

/*!
	@abstract	A generator whose parameters, color space, and render come from a shader.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripShaderGenerator

- (nullable NSError *)shaderConfigurationError
{
	for (NSDictionary *frame in self.shaderMetadata.frames) {
		if (frame[kFxGripShaderProperty_Image] == nil) {
			return [self shaderInvalidError:@"The shader declares frames, and a generator has no source clip to take them from."];
		}
	}
	return [super shaderConfigurationError];
}

/*! The requests of the image parameters alone, because a generator has no source clip. */
- (NSArray<FxImageTileRequest *> *)shaderInputRequestsWithPluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime
{
	NSMutableArray<FxImageTileRequest *> *requests = [NSMutableArray array];
	for (FxImageTileRequest *request in [super shaderInputRequestsWithPluginCoder:pluginCoder atTime:renderTime]) {
		if (request.parameterID != 0) {
			[requests addObject:request];
		}
	}
	return requests;
}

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
