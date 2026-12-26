/*!
	@file       FxGripShaderGeometry.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-25
	@header     FxGripShaderGeometry
	@abstract   Resolves the placements and draw areas of a shader's metadata for one render.
	@discussion Introduced in FxGrip 0.1.0. The work happens in image space, so a proxy resolution and an
	            image parameter of another resolution need no case of their own.
*/

#import "FxGripShaderGeometry.h"
#import "FxGripRect.h"
#import "FxTileImage+FxGrip.h"
#import "NSDictionary+FxGripTileableEffect.h"

FxImageTile *FxGripShaderClipTile(NSArray<FxImageTile *> *sourceImages)
{
	for (FxImageTile *sourceImage in sourceImages) {
		if (sourceImage.parameterID == 0 && !FxGripRectIsEmpty(sourceImage.imagePixelBounds)) {
			return sourceImage;
		}
	}
	return nil;
}

BOOL FxGripShaderImagePoint(FxGripShaderGeometry geometry, NSString *key, CGPoint *point)
{
	NSArray<NSNumber *> *components = [geometry.values componentsForKey:key];
	if (components.count < 2) {
		return NO;
	}
	CGRect image = [(FxGripShaderClipTile(geometry.sourceImages) ?: geometry.destinationImage) imageSpaceBounds];
	*point = CGPointMake(CGRectGetMinX(image) + components[0].doubleValue * CGRectGetWidth(image),
						 CGRectGetMinY(image) + components[1].doubleValue * CGRectGetHeight(image));
	return YES;
}

#pragma mark Placements

static NSDictionary *FxGripShaderPlacementRecord(FxGripShaderMetadata *metadata, FxImageTile *tile)
{
	if (tile.parameterID == 0) {
		return nil;
	}
	for (NSDictionary *record in metadata.placements) {
		if ([metadata parameterForKey:record[kFxGripShaderProperty_Image]].parameterID == tile.parameterID) {
			return record;
		}
	}
	return nil;
}

BOOL FxGripShaderPlacementOfTile(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform *placement)
{
	NSDictionary *record = FxGripShaderPlacementRecord(geometry.metadata, tile);
	if (record == nil) {
		return NO;
	}
	NSString *scaleKey = record[kFxGripShaderProperty_Scale];
	double scale = scaleKey != nil ? [geometry.values componentsForKey:scaleKey].firstObject.doubleValue : 1.0;
	CGPoint position = CGPointZero;
	if (!(scale > 0.0) || !FxGripShaderImagePoint(geometry, record[kFxGripShaderProperty_Position], &position)) {
		*placement = CGAffineTransformMakeScale(0.0, 0.0);
		return YES;
	}
	CGRect image = [tile imageSpaceBounds];
	*placement = CGAffineTransformMake(scale, 0.0, 0.0, scale,
									   position.x - CGRectGetMidX(image) * scale,
									   position.y - CGRectGetMidY(image) * scale);
	return YES;
}

FxRect FxGripShaderPlacedTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform placement, FxRect destinationTileRect)
{
	CGRect shown = CGRectApplyAffineTransform([tile imageSpaceBounds], placement);
	CGRect needed = CGRectIntersection(shown, [geometry.destinationImage imageRectForPixelBounds:destinationTileRect]);
	if (CGRectIsEmpty(needed)) {
		return kFxRect_Empty;
	}
	needed = CGRectApplyAffineTransform(needed, CGAffineTransformInvert(placement));
	FxRect filtered = FxGripRectInset([tile pixelBoundsForImageRect:needed], -1, -1);
	return FxGripRectIntersection(filtered, tile.imagePixelBounds);
}

#pragma mark Bounds

/*! The bounds of one draw area in image space; empty when one of its values is missing. */
static CGRect FxGripShaderDrawAreaRect(FxGripShaderGeometry geometry, NSDictionary *area)
{
	NSArray<NSString *> *corners = area[kFxGripShaderProperty_Corners];
	if (corners != nil) {
		CGPoint first = CGPointZero, second = CGPointZero;
		if (!FxGripShaderImagePoint(geometry, corners[0], &first) || !FxGripShaderImagePoint(geometry, corners[1], &second)) {
			return CGRectZero;
		}
		return CGRectStandardize(CGRectMake(first.x, first.y, second.x - first.x, second.y - first.y));
	}
	CGPoint center = CGPointZero;
	double radius = [geometry.values componentsForKey:area[kFxGripShaderProperty_Radius]].firstObject.doubleValue;
	if (!(radius > 0.0) || !FxGripShaderImagePoint(geometry, area[kFxGripShaderProperty_Center], &center)) {
		return CGRectZero;
	}
	return CGRectMake(center.x - radius, center.y - radius, radius * 2.0, radius * 2.0);
}

BOOL FxGripShaderDrawBounds(FxGripShaderGeometry geometry, FxRect *bounds)
{
	*bounds = kFxRect_Empty;
	for (NSDictionary *area in geometry.metadata.drawAreas) {
		CGRect rect = FxGripShaderDrawAreaRect(geometry, area);
		if (!CGRectIsEmpty(rect)) {
			*bounds = FxGripRectUnion(*bounds, [geometry.destinationImage pixelBoundsForImageRect:rect]);
		}
	}
	return geometry.metadata.drawAreas.count > 0;
}

FxRect FxGripShaderDestinationImageRect(FxGripShaderGeometry geometry)
{
	FxRect bounds = kFxRect_Empty;
	FxGripShaderDrawBounds(geometry, &bounds);
	for (FxImageTile *sourceImage in geometry.sourceImages) {
		if (FxGripRectIsEmpty(sourceImage.imagePixelBounds)) {
			continue;
		}
		CGRect rect = [sourceImage imageSpaceBounds];
		CGAffineTransform placement = CGAffineTransformIdentity;
		if (FxGripShaderPlacementOfTile(geometry, sourceImage, &placement)) {
			rect = CGRectApplyAffineTransform(rect, placement);
		}
		if (!CGRectIsEmpty(rect)) {
			bounds = FxGripRectUnion(bounds, [geometry.destinationImage pixelBoundsForImageRect:rect]);
		}
	}
	return bounds;
}
