/*!
	@file       FxGripPathDataParameter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripPathDataParameter
	@abstract   Implements the custom parameter that holds a path of its own.
	@discussion Introduced in FxGrip 0.1.0. The class converts a path to and from the property list of a record or a preset.
*/

#import "FxGripPathDataParameter.h"
#import "NSDictionary+FxGripTileableEffect.h"

/*!
	@abstract	The custom parameter whose value is an FxGripPathData.
	@discussion	Introduced in FxGrip 0.1.0. */
@implementation FxGripPathDataParameter

+ (nullable NSString *)parameterTypeString
{
	return kFxParameterType_PathData;
}

+ (FxParameterType)parameterType
{
	return FxParameterType_PathData;
}

+ (NSSet<Class> *_Nullable)customValueClasses
{
	return [NSSet setWithObject:FxGripPathData.class];
}

+ (nullable NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(nonnull NSDictionary *)parameter
{
	return [super defaultCustomValueForParameter:parameter] ?: [FxGripPathData emptyPathClosed:YES];
}

/*! @abstract The path a dictionary of points names, or the path itself. */
+ (nullable NSObject<NSSecureCoding, NSCopying> *)customValueWithPropertyList:(nonnull id)propertyList
{
	if ([propertyList isKindOfClass:FxGripPathData.class]) {
		return propertyList;
	}
	NSArray *points = [propertyList isKindOfClass:NSDictionary.class] ? propertyList[kFxGripPathDataKey_Points] : nil;
	if (![points isKindOfClass:NSArray.class]) {
		return nil;
	}
	NSMutableData *vertices = [NSMutableData dataWithLength:MAX(points.count, (NSUInteger)1) * sizeof(FxVertex)];
	FxVertex *vertex = vertices.mutableBytes;
	for (NSArray *numbers in points) {
		const NSUInteger count = [numbers isKindOfClass:NSArray.class] ? numbers.count : 0;
		if (count != 2 && count != 6 && count != 8) {
			return nil;
		}
		double values[8] = { 0 };
		for (NSUInteger index = 0; index < count; index++) {
			if (![numbers[index] respondsToSelector:@selector(doubleValue)]) {
				return nil;
			}
			values[index] = [numbers[index] doubleValue];
		}
		vertex->location = CGPointMake(values[0], values[1]);
		vertex->inTangent = CGPointMake(values[2], values[3]);
		vertex->outTangent = CGPointMake(values[4], values[5]);
		vertex->xSplineWeight = values[6];
		vertex->interpStyle = count == 2 ? kFxPathStyle_Linear : (count == 6 ? kFxPathStyle_Bezier : (FxPathStyle)values[7]);
		vertex++;
	}
	NSNumber *closed = propertyList[kFxGripPathDataKey_IsClosed];
	return [FxGripPathData pathWithVertices:vertices.bytes count:points.count
									 closed:[closed respondsToSelector:@selector(boolValue)] ? closed.boolValue : YES];
}

/*! @abstract The dictionary of points for a path, with the fewest numbers for each vertex. */
+ (nullable id)propertyListWithCustomValue:(nonnull NSObject<NSSecureCoding, NSCopying> *)value
{
	if (![value isKindOfClass:FxGripPathData.class]) {
		return nil;
	}
	FxGripPathData *path = (FxGripPathData *)value;
	NSMutableArray *points = [NSMutableArray arrayWithCapacity:path.vertexCount];
	for (NSUInteger index = 0; index < path.vertexCount; index++) {
		const FxVertex vertex = [path vertexAtIndex:index];
		const BOOL plain = CGPointEqualToPoint(vertex.inTangent, CGPointZero) && CGPointEqualToPoint(vertex.outTangent, CGPointZero) && vertex.xSplineWeight == 0;
		NSMutableArray *numbers = [NSMutableArray arrayWithObjects:@(vertex.location.x), @(vertex.location.y), nil];
		if (!plain || vertex.interpStyle != kFxPathStyle_Linear) {
			[numbers addObjectsFromArray:@[@(vertex.inTangent.x), @(vertex.inTangent.y), @(vertex.outTangent.x), @(vertex.outTangent.y)]];
			if (vertex.xSplineWeight != 0 || vertex.interpStyle != kFxPathStyle_Bezier) {
				[numbers addObjectsFromArray:@[@(vertex.xSplineWeight), @(vertex.interpStyle)]];
			}
		}
		[points addObject:numbers];
	}
	return @{kFxGripPathDataKey_Points: points, kFxGripPathDataKey_IsClosed: @(path.closed)};
}

@end
