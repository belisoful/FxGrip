/*!
	@file       FxGripShaderGeometry.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-25
	@header     FxGripShaderGeometry
	@abstract   The bounds and placements a shader's metadata declares, resolved for one render.
	@discussion Introduced in FxGrip 0.1.0. The metadata's placements put an image parameter's image at a
	            point and a scale, and its draw areas bound where the shader draws. These functions
	            resolve both from the render's values and tiles, for the effect's geometry callbacks and
	            for the shader and kernel pipelines. This header is private to the framework.
*/

#ifndef FxGripShaderGeometry_h
#define FxGripShaderGeometry_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <FxPlug/FxPlugSDK.h>
#import "FxGripShaderMetadata.h"
#import "FxGripShaderPipeline.h"

NS_ASSUME_NONNULL_BEGIN

/*! What the geometry of one render depends on. */
typedef struct {
	FxGripShaderMetadata *__unsafe_unretained metadata;
	FxGripShaderValues *__unsafe_unretained values;
	NSArray<FxImageTile *> *__unsafe_unretained _Nullable sourceImages;
	FxImageTile *__unsafe_unretained destinationImage;
} FxGripShaderGeometry;

/*!
	The first tile of the effect's source clip that has an area; nil for a generator. Point values are
	fractions of its image, or of the destination image without one.
*/
FxImageTile *_Nullable FxGripShaderClipTile(NSArray<FxImageTile *> *_Nullable sourceImages);

/*! The point a key's value holds, in image space; NO when the value is missing. */
BOOL FxGripShaderImagePoint(FxGripShaderGeometry geometry, NSString *key, CGPoint *point);

/*!
	The map from the image space of a placed image to where the output shows it; NO when the metadata
	places no image for the tile. A scale of 0 or less, or a missing value, gives a map with no area.
*/
BOOL FxGripShaderPlacementOfTile(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform *placement);

/*! The union of the sources, the placed images where the output shows them, and the draw areas, in destination pixels. */
FxRect FxGripShaderDestinationImageRect(FxGripShaderGeometry geometry);

/*! The region of a placed image a destination tile shows, in the image's pixels, with a pixel around it for filtering. */
FxRect FxGripShaderPlacedTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform placement, FxRect destinationTileRect);

/*! The bounds of every draw area in destination pixels; NO when the metadata declares none. */
BOOL FxGripShaderDrawBounds(FxGripShaderGeometry geometry, FxRect *bounds);

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderGeometry_h */
