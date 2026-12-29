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
	places no image for the tile. A single scale of 0 or less, a scale of 0 along x or y, or a missing
	value gives a map with no area.
*/
BOOL FxGripShaderPlacementOfTile(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform *placement);

/*! The value of a length that is a number or the key of a float or integer, 0 or more, in image-space units. */
double FxGripShaderLength(FxGripShaderGeometry geometry, NSString *property);

/*! The rectangle with a margin in image-space units on each side, in the pixels of the tile. An empty rectangle stays empty. */
FxRect FxGripShaderRectWithMargin(FxRect rect, double margin, FxImageTile *tile);

/*! YES when the metadata declares a margin, in image-space units or in pixels. */
BOOL FxGripShaderReadsBesidePixel(FxGripShaderMetadata *metadata);

/*! The region of an image that is not placed for a tile rectangle in its pixels: with the declared margins, inside the image. */
FxRect FxGripShaderReadTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, FxRect tileRect);

/*! The union of the sources, the placed images where the output shows them, and the draw areas, with the
	border the metadata declares, in destination pixels. An image the metadata keeps from the output adds nothing. */
FxRect FxGripShaderDestinationImageRect(FxGripShaderGeometry geometry);

/*! The region of a placed image a destination tile shows, in the image's pixels, with the declared margins and the
	2 pixels the cubic filter reads beside a position. */
FxRect FxGripShaderPlacedTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform placement, FxRect destinationTileRect);

/*! The bounds of every draw area in destination pixels; NO when the metadata declares none. */
BOOL FxGripShaderDrawBounds(FxGripShaderGeometry geometry, FxRect *bounds);

/*! A copy of the values with each value that describes an image set from the tile of that image. */
FxGripShaderValues *FxGripShaderValuesWithImages(FxGripShaderGeometry geometry);

/*! Fills each value with a `from` list that holds nothing yet from the parameters and values it names. */
void FxGripShaderComposeValues(FxGripShaderMetadata *metadata, FxGripShaderValues *values);

#pragma mark Frames

/*! One input the frames of a render need: the effect's source clip, or an image parameter, some frames from the render time. */
typedef struct {
	NSInteger offset;
	FxParameterId parameterID;
} FxGripShaderInput;

/*!
	The inputs a render needs, as NSValue objects that hold an FxGripShaderInput: the clip at the render time
	unless `current` is false, then those of each frame in metadata order. A frame with a number for its
	offset and no image has an input of its own. Any other frame shares an equal input before it.
*/
NSArray<NSValue *> *FxGripShaderInputs(FxGripShaderMetadata *metadata, FxGripShaderValues *values);

/*! YES when a frame takes its picture from the image parameter, which then has no other input. */
BOOL FxGripShaderFramesUseParameter(FxGripShaderMetadata *metadata, FxParameterId parameterID);

/*!
	The tiles a texture key binds, one for each element: the tile of an image parameter or of each frame a
	key declares. NSNull stands for a tile the host did not deliver. nil when the key names neither.
*/
NSArray *_Nullable FxGripShaderTilesForKey(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSString *key, NSArray<FxImageTile *> *_Nullable sourceImages);

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderGeometry_h */
