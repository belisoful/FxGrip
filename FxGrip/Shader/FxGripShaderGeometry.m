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
#import "FxGripShutter.h"
#import "FxGripShaderPipelineInternal.h"
#import "FxGripRect.h"
#import "FxTileImage+FxGrip.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGrip_ARC.h"

/*! The pixels fxGripShaderSampleCubic, the widest filter of the prelude, reads beside a position. */
static const SInt32 kFxGripShaderFilterReach = 2;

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

double FxGripShaderLength(FxGripShaderGeometry geometry, NSString *property)
{
	id declared = geometry.metadata.properties[property];
	BOOL isKey = [declared isKindOfClass:NSString.class];
	double length = isKey ? [geometry.values componentsForKey:declared].firstObject.doubleValue : [declared doubleValue];
	return isfinite(length) ? MAX(length, 0.0) : 0.0;
}

FxRect FxGripShaderRectWithMargin(FxRect rect, double margin, FxImageTile *tile)
{
	if (margin <= 0.0 || FxGripRectIsEmpty(rect)) {
		return rect;
	}
	const double limit = INT32_MAX / 4;
	simd_float2 scale = tile.pixelScale;
	return FxGripRectInset(rect, -(SInt32)MIN(ceil(margin * scale.x), limit), -(SInt32)MIN(ceil(margin * scale.y), limit));
}

/*! The pixels of the image a shader reads beside the one it shows, whatever the scale. */
static SInt32 FxGripShaderPixelMargin(FxGripShaderGeometry geometry)
{
	return (SInt32)MIN(ceil(FxGripShaderLength(geometry, kFxGripShaderProperty_MarginPixels)), INT32_MAX / 4);
}

BOOL FxGripShaderReadsBesidePixel(FxGripShaderMetadata *metadata)
{
	return metadata.properties[kFxGripShaderProperty_Margin] != nil || metadata.properties[kFxGripShaderProperty_MarginPixels] != nil;
}

FxRect FxGripShaderReadTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, FxRect tileRect)
{
	FxRect read = FxGripShaderRectWithMargin(tileRect, FxGripShaderLength(geometry, kFxGripShaderProperty_Margin), tile);
	SInt32 pixels = FxGripRectIsEmpty(read) ? 0 : FxGripShaderPixelMargin(geometry);
	return FxGripRectIntersection(FxGripRectInset(read, -pixels, -pixels), tile.imagePixelBounds);
}

#pragma mark Placements

static NSDictionary *FxGripShaderPlacementRecord(FxGripShaderMetadata *metadata, FxImageTile *tile)
{
	for (NSDictionary *record in metadata.placements) {
		NSString *image = record[kFxGripShaderProperty_Image];
		NSDictionary *parameter = [metadata parameterForKey:image];
		BOOL placesTile = parameter != nil ? parameter.parameterID == tile.parameterID : tile.parameterID == 0;
		if (placesTile) {
			return record;
		}
	}
	return nil;
}

/*! The components a placement names under a property, or the fallback when it names none; nil when the value is missing. */
static NSArray<NSNumber *> *FxGripShaderPlacementValue(FxGripShaderGeometry geometry, NSDictionary *record, NSString *property, NSArray<NSNumber *> *fallback)
{
	NSString *key = record[property];
	NSArray<NSNumber *> *components = key != nil ? [geometry.values componentsForKey:key] : fallback;
	return components.count >= fallback.count || (components.count == 1 && [property isEqualToString:kFxGripShaderProperty_Scale]) ? components : nil;
}

BOOL FxGripShaderPlacementOfTile(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform *placement)
{
	NSDictionary *record = FxGripShaderPlacementRecord(geometry.metadata, tile);
	if (record == nil) {
		return NO;
	}
	*placement = CGAffineTransformMakeScale(0.0, 0.0);
	NSArray<NSNumber *> *scale = FxGripShaderPlacementValue(geometry, record, kFxGripShaderProperty_Scale, @[@1, @1]);
	NSArray<NSNumber *> *anchor = FxGripShaderPlacementValue(geometry, record, kFxGripShaderProperty_Anchor, @[@0.5, @0.5]);
	NSArray<NSNumber *> *translation = FxGripShaderPlacementValue(geometry, record, kFxGripShaderProperty_Translation, @[@0, @0]);
	NSArray<NSNumber *> *skew = FxGripShaderPlacementValue(geometry, record, kFxGripShaderProperty_Skew, @[@0, @0]);
	NSArray<NSNumber *> *rotation = FxGripShaderPlacementValue(geometry, record, kFxGripShaderProperty_Rotation, @[@0]);
	CGPoint position = CGPointZero;
	if (scale == nil || anchor == nil || translation == nil || skew == nil || rotation == nil
		|| !FxGripShaderImagePoint(geometry, record[kFxGripShaderProperty_Position], &position)) {
		return YES;
	}
	double scaleX = scale.firstObject.doubleValue, scaleY = scale.lastObject.doubleValue;
	if (scale.count == 1 && !(scaleX > 0.0)) {
		return YES;
	}
	CGRect image = [tile imageSpaceBounds];
	CGPoint anchorPoint = CGPointMake(CGRectGetMinX(image) + anchor[0].doubleValue * CGRectGetWidth(image),
									  CGRectGetMinY(image) + anchor[1].doubleValue * CGRectGetHeight(image));
	CGAffineTransform map = CGAffineTransformMake(scaleX, 0.0, 0.0, scaleY, -anchorPoint.x * scaleX, -anchorPoint.y * scaleY);
	map = CGAffineTransformConcat(map, CGAffineTransformMake(1.0, skew[1].doubleValue, skew[0].doubleValue, 1.0, 0.0, 0.0));
	map = CGAffineTransformConcat(map, CGAffineTransformMakeRotation(rotation[0].doubleValue));
	map = CGAffineTransformConcat(map, CGAffineTransformMakeTranslation(position.x + translation[0].doubleValue, position.y + translation[1].doubleValue));
	double determinant = map.a * map.d - map.b * map.c;
	if (isfinite(determinant) && fabs(determinant) > 1e-12) {
		*placement = map;
	}
	return YES;
}

FxRect FxGripShaderPlacedTileRect(FxGripShaderGeometry geometry, FxImageTile *tile, CGAffineTransform placement, FxRect destinationTileRect)
{
	double margin = FxGripShaderLength(geometry, kFxGripShaderProperty_Margin);
	CGRect read = CGRectInset([geometry.destinationImage imageRectForPixelBounds:destinationTileRect], -margin, -margin);
	BOOL showsImage = placement.a * placement.d - placement.b * placement.c != 0.0;
	if (!showsImage || CGRectIsEmpty(read) || FxGripRectIsEmpty(tile.imagePixelBounds)) {
		return kFxRect_Empty;
	}
	// The cubic filter also reads the image from a position up to its reach beside the edge, so the reach
	// comes before the cut to the image. A small scale puts a corner past the host's integers.
	CGRect needed = CGRectApplyAffineTransform(read, CGAffineTransformInvert(placement));
	needed = CGRectIntersection(needed, CGRectMake(-1e6, -1e6, 2e6, 2e6));
	if (CGRectIsEmpty(needed)) {
		return kFxRect_Empty;
	}
	SInt32 reach = kFxGripShaderFilterReach + FxGripShaderPixelMargin(geometry);
	return FxGripRectIntersection(FxGripRectInset([tile pixelBoundsForImageRect:needed], -reach, -reach), tile.imagePixelBounds);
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

/*! YES when an image the output does not otherwise show enlarges the output. */
static BOOL FxGripShaderImageGrowsOutput(FxGripShaderMetadata *metadata, FxImageTile *tile)
{
	NSDictionary *placement = FxGripShaderPlacementRecord(metadata, tile);
	if (placement != nil) {
		id grows = placement[kFxGripShaderProperty_Grows];
		return grows == nil || [grows boolValue];
	}
	NSString *mask = metadata.properties[kFxGripShaderProperty_Mask][kFxGripShaderProperty_Image];
	if (mask != nil && [metadata parameterForKey:mask].parameterID == tile.parameterID) {
		return NO;
	}
	BOOL coversClipOnly = [metadata.properties[kFxGripShaderProperty_Output] isEqual:kFxGripShaderOutput_Clip];
	return tile.parameterID == 0 || !coversClipOnly;
}

FxRect FxGripShaderDestinationImageRect(FxGripShaderGeometry geometry)
{
	FxRect bounds = kFxRect_Empty;
	FxGripShaderDrawBounds(geometry, &bounds);
	BOOL showsSource = geometry.metadata.properties[kFxGripShaderProperty_Mask] != nil;
	for (FxImageTile *sourceImage in geometry.sourceImages) {
		if (FxGripRectIsEmpty(sourceImage.imagePixelBounds) || !FxGripShaderImageGrowsOutput(geometry.metadata, sourceImage)) {
			continue;
		}
		CGRect rect = [sourceImage imageSpaceBounds];
		CGAffineTransform placement = CGAffineTransformIdentity;
		if (FxGripShaderPlacementOfTile(geometry, sourceImage, &placement)) {
			CGRect placed = CGRectApplyAffineTransform(rect, placement);
			rect = showsSource && sourceImage.parameterID == 0 ? CGRectUnion(rect, placed) : placed;
		}
		if (!CGRectIsEmpty(rect)) {
			// A far corner of a large scale does not fit the host's integers.
			rect = CGRectIntersection(rect, CGRectMake(-1e6, -1e6, 2e6, 2e6));
			bounds = FxGripRectUnion(bounds, [geometry.destinationImage pixelBoundsForImageRect:rect]);
		}
	}
	return FxGripShaderRectWithMargin(bounds, FxGripShaderLength(geometry, kFxGripShaderProperty_Grow), geometry.destinationImage);
}

#pragma mark Values

/*! A setting of a shutter: the number the record holds, or that of the key it names. */
static double FxGripShaderShutterSetting(FxGripShaderValues *values, id setting, double fallback)
{
	if ([setting isKindOfClass:NSString.class]) {
		setting = [values componentsForKey:setting].firstObject;
	}
	return setting != nil ? [setting doubleValue] : fallback;
}

/*! The samples of the shutter an array value declares, as many as the array holds at the most. */
static NSArray<NSNumber *> *FxGripShaderShutterOffsets(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSDictionary *record)
{
	NSDictionary *shutter = record[kFxGripShaderProperty_Shutter];
	id length = shutter[kFxGripShaderProperty_Length];
	double frames = FxGripShaderShutterSetting(values, length, 0.0);
	if ([length isKindOfClass:NSString.class] && [metadata bindingTypeForKey:length] == FxParameterType_Angle) {
		frames = [FxGripShutter lengthForAngle:frames];
	}
	double most = [record[kFxGripShaderProperty_Count] doubleValue];
	double samples = FxGripShaderShutterSetting(values, shutter[kFxGripShaderProperty_Samples], most);
	return [FxGripShutter shutterWithLength:frames
									  phase:(FxGripShutterPhase)FxGripShaderShutterSetting(values, shutter[kFxGripShaderProperty_Phase], FxGripShutterPhaseCentered)
									 offset:FxGripShaderShutterSetting(values, shutter[kFxGripShaderProperty_Offset], 0.0)
									samples:(NSInteger)MIN(MAX(samples, 1.0), most)].sampleOffsets;
}

void FxGripShaderComposeValues(FxGripShaderMetadata *metadata, FxGripShaderValues *values)
{
	for (NSDictionary *record in metadata.values) {
		NSString *key = record[kFxGripShaderProperty_Key];
		if (record[kFxGripShaderProperty_Shutter] != nil && [values arrayComponentsForKey:key] == nil) {
			[values setArrayComponents:FxGripShaderShutterOffsets(metadata, values, record) forKey:key];
			continue;
		}
		NSArray<NSString *> *sources = record[kFxGripShaderProperty_From];
		if (sources == nil || [values componentsForKey:key] != nil || [values arrayComponentsForKey:key] != nil) {
			continue;
		}
		NSMutableArray<NSNumber *> *components = [NSMutableArray array];
		for (NSString *source in sources) {
			NSUInteger count = FxGripShaderComponentCountForType([metadata bindingTypeForKey:source]);
			NSArray<NSNumber *> *held = [values componentsForKey:source];
			for (NSUInteger index = 0; index < count; index++) {
				[components addObject:index < held.count ? held[index] : @0];
			}
		}
		if ([metadata elementCountForKey:key] > 0) {
			[values setArrayComponents:components forKey:key];
		} else {
			[values setComponents:components forKey:key];
		}
	}
}

static NSArray<NSNumber *> *FxGripShaderFrameWeights(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSDictionary *frame);

/*! What a value says about one image: a toggle whether it has pixels, a color the bounds where the output shows it. */
static NSArray<NSNumber *> *FxGripShaderImageFact(FxGripShaderGeometry geometry, FxImageTile *tile, FxParameterType type)
{
	BOOL present = tile != nil && !FxGripRectIsEmpty(tile.imagePixelBounds);
	if (type == FxParameterType_Toggle) {
		return @[@(present ? 1.0 : 0.0)];
	}
	CGRect shown = CGRectZero;
	if (present) {
		CGAffineTransform placement = CGAffineTransformIdentity;
		FxGripShaderPlacementOfTile(geometry, tile, &placement);
		shown = FxGripShaderPixelRectForImageRect(CGRectApplyAffineTransform([tile imageSpaceBounds], placement), geometry.destinationImage);
	}
	return @[@(CGRectGetMinX(shown)), @(CGRectGetMinY(shown)), @(CGRectGetMaxX(shown)), @(CGRectGetMaxY(shown))];
}

FxGripShaderValues *FxGripShaderValuesWithImages(FxGripShaderGeometry geometry)
{
	FxGripShaderValues *values = NARC_AUTORELEASE([geometry.values copy]);
	for (NSDictionary *record in geometry.metadata.values) {
		NSString *image = record[kFxGripShaderProperty_Image];
		if (image == nil) {
			continue;
		}
		NSString *key = record[kFxGripShaderProperty_Key];
		FxParameterType type = [geometry.metadata bindingTypeForKey:key];
		NSMutableArray<NSNumber *> *components = [NSMutableArray array];
		if (type == FxParameterType_Float) {
			[components addObjectsFromArray:FxGripShaderFrameWeights(geometry.metadata, geometry.values, [geometry.metadata frameForKey:image])];
		} else {
			NSArray *tiles = FxGripShaderTilesForKey(geometry.metadata, geometry.values, image, geometry.sourceImages);
			for (id tile in tiles ?: @[FxGripShaderClipTile(geometry.sourceImages) ?: (id)NSNull.null]) {
				[components addObjectsFromArray:FxGripShaderImageFact(geometry, tile != NSNull.null ? tile : nil, type)];
			}
		}
		if ([geometry.metadata elementCountForKey:key] > 0) {
			[values setArrayComponents:components forKey:key];
		} else {
			NSUInteger needed = FxGripShaderComponentCountForType(type);
			[values setComponents:[components subarrayWithRange:NSMakeRange(0, MIN(components.count, needed))] forKey:key];
		}
	}
	return values;
}

#pragma mark Frames

static NSUInteger FxGripShaderIndexOfInput(NSArray<NSValue *> *inputs, FxGripShaderInput input)
{
	return [inputs indexOfObjectPassingTest:^BOOL(NSValue *value, NSUInteger index, BOOL *stop) {
		FxGripShaderInput other = { 0 };
		[value getValue:&other size:sizeof(other)];
		return other.offset == input.offset && other.parameterID == input.parameterID;
	}];
}

static NSInteger FxGripShaderFrameCount(double offset)
{
	return isnan(offset) ? 0 : (NSInteger)MIN(MAX(offset, (double)INT32_MIN), (double)INT32_MAX);
}

/*! The offsets the value a frame names holds, one for each element, before they are rounded. */
static NSArray<NSNumber *> *FxGripShaderHeldOffsets(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSDictionary *frame)
{
	NSString *key = frame[kFxGripShaderProperty_Offset];
	NSUInteger limit = [metadata elementCountForKey:key];
	NSArray<NSNumber *> *held = limit > 0 ? [values arrayComponentsForKey:key] : [values componentsForKey:key];
	return [held subarrayWithRange:NSMakeRange(0, MIN(held.count, MAX(limit, (NSUInteger)1)))] ?: @[];
}

/*! The offsets of a frame that names them, one for each element, rounded as the frame asks. */
static NSArray<NSNumber *> *FxGripShaderNamedOffsets(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSDictionary *frame)
{
	NSString *rounding = frame[kFxGripShaderProperty_Round];
	NSMutableArray<NSNumber *> *offsets = [NSMutableArray array];
	for (NSNumber *offset in FxGripShaderHeldOffsets(metadata, values, frame)) {
		// Halfway between two frames is the later one, before and after the render time alike.
		double whole = floor(offset.doubleValue + 0.5);
		if ([rounding isEqualToString:kFxGripShaderRound_Down]) {
			whole = floor(offset.doubleValue);
		} else if ([rounding isEqualToString:kFxGripShaderRound_Up]) {
			whole = ceil(offset.doubleValue);
		}
		[offsets addObject:@(FxGripShaderFrameCount(whole))];
	}
	return offsets;
}

/*! The part each frame has in the blend of the two around its offset. The work is in double, because a far offset
	leaves a float no digits for the fraction. The weights of `down` and `up` add up to 1. */
static NSArray<NSNumber *> *FxGripShaderFrameWeights(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSDictionary *frame)
{
	BOOL isLater = [frame[kFxGripShaderProperty_Round] isEqual:kFxGripShaderRound_Up];
	NSMutableArray<NSNumber *> *weights = [NSMutableArray array];
	for (NSNumber *offset in FxGripShaderHeldOffsets(metadata, values, frame)) {
		double fraction = isfinite(offset.doubleValue) ? offset.doubleValue - floor(offset.doubleValue) : 0.0;
		[weights addObject:@(isLater ? fraction : 1.0 - fraction)];
	}
	return weights;
}

/*! Appends the inputs of a render, and gives the indexes of those the frame of the key uses. */
static NSArray<NSNumber *> *FxGripShaderCollectInputs(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSString *key, NSMutableArray<NSValue *> *inputs)
{
	NSMutableArray<NSNumber *> *used = nil;
	id current = metadata.properties[kFxGripShaderProperty_Current];
	if (current == nil || [current boolValue]) {
		FxGripShaderInput input = { 0, 0 };
		[inputs addObject:[NSValue valueWithBytes:&input objCType:@encode(FxGripShaderInput)]];
	}
	for (NSDictionary *frame in metadata.frames) {
		NSString *image = frame[kFxGripShaderProperty_Image];
		NSArray<NSNumber *> *offsets = nil;
		BOOL isNamed = [frame[kFxGripShaderProperty_Offset] isKindOfClass:NSString.class];
		if (isNamed) {
			offsets = FxGripShaderNamedOffsets(metadata, values, frame);
		} else {
			double offset = [frame[kFxGripShaderProperty_Offset] doubleValue];
			NSString *multiplier = frame[kFxGripShaderProperty_OffsetParameter];
			if (multiplier != nil) {
				offset *= [values componentsForKey:multiplier].firstObject.doubleValue;
			}
			offsets = @[@(FxGripShaderFrameCount(offset))];
		}
		NSMutableArray<NSNumber *> *indexes = [NSMutableArray array];
		for (NSNumber *offset in offsets) {
			FxGripShaderInput input = { offset.integerValue, image != nil ? [metadata parameterForKey:image].parameterID : 0 };
			NSUInteger index = isNamed || image != nil ? FxGripShaderIndexOfInput(inputs, input) : NSNotFound;
			if (index == NSNotFound) {
				index = inputs.count;
				[inputs addObject:[NSValue valueWithBytes:&input objCType:@encode(FxGripShaderInput)]];
			}
			[indexes addObject:@(index)];
		}
		if ([frame[kFxGripShaderProperty_Key] isEqual:key]) {
			used = indexes;
		}
	}
	return used;
}

NSArray<NSValue *> *FxGripShaderInputs(FxGripShaderMetadata *metadata, FxGripShaderValues *values)
{
	NSMutableArray<NSValue *> *inputs = [NSMutableArray array];
	FxGripShaderCollectInputs(metadata, values, nil, inputs);
	return inputs;
}

BOOL FxGripShaderFramesUseParameter(FxGripShaderMetadata *metadata, FxParameterId parameterID)
{
	for (NSDictionary *frame in metadata.frames) {
		NSString *image = frame[kFxGripShaderProperty_Image];
		if (image != nil && [metadata parameterForKey:image].parameterID == parameterID) {
			return YES;
		}
	}
	return NO;
}

/*! The tile of an input: the one that follows as many tiles of its parameter as inputs of it come before. */
static id FxGripShaderTileOfInput(NSArray<NSValue *> *inputs, NSUInteger index, NSArray<FxImageTile *> *sourceImages)
{
	FxGripShaderInput input = { 0 };
	[inputs[index] getValue:&input size:sizeof(input)];
	NSUInteger earlier = 0;
	for (NSUInteger other = 0; other < index; other++) {
		FxGripShaderInput before = { 0 };
		[inputs[other] getValue:&before size:sizeof(before)];
		earlier += before.parameterID == input.parameterID ? 1 : 0;
	}
	for (FxImageTile *sourceImage in sourceImages) {
		if (sourceImage.parameterID != input.parameterID) {
			continue;
		}
		if (earlier == 0) {
			return sourceImage;
		}
		earlier -= 1;
	}
	return NSNull.null;
}

NSArray *FxGripShaderTilesForKey(FxGripShaderMetadata *metadata, FxGripShaderValues *values, NSString *key, NSArray<FxImageTile *> *sourceImages)
{
	if ([metadata frameForKey:key] != nil) {
		NSMutableArray<NSValue *> *inputs = [NSMutableArray array];
		NSMutableArray *tiles = [NSMutableArray array];
		for (NSNumber *index in FxGripShaderCollectInputs(metadata, values, key, inputs)) {
			[tiles addObject:FxGripShaderTileOfInput(inputs, index.unsignedIntegerValue, sourceImages)];
		}
		return tiles;
	}
	NSDictionary *record = [metadata parameterForKey:key];
	if (record == nil || record.parameterType != FxParameterType_ImageRef) {
		return nil;
	}
	for (FxImageTile *sourceImage in sourceImages) {
		if (sourceImage.parameterID == record.parameterID) {
			return @[sourceImage];
		}
	}
	return @[NSNull.null];
}
