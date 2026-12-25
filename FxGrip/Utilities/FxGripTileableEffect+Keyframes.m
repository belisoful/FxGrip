/*!
	@file       FxGripTileableEffect+Keyframes.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripTileableEffect+Keyframes
	@abstract   Implements the category that writes a parameter's keyframes across the effect's duration.
	@discussion Introduced in FxGrip 0.1.0. A keyframe carries a time and an interpolation and no value,
	            so each value is written through the parameter setting API at its keyframe's time.
*/

#import "FxGripTileableEffect+Keyframes.h"
#import "FxGripTileableEffect+Timing.h"
#import "FxGripFloatParameter.h"
#import "FxGripIntParameter.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

static BOOL FxGripKeyframesFail(NSError **error, NSInteger code, NSString *reason)
{
	if (error != NULL) {
		*error = [NSError errorWithDomain:FxGripPlugErrorDomain
									 code:code
								 userInfo:@{ NSLocalizedDescriptionKey: reason, NSLocalizedFailureReasonErrorKey: reason }];
	}
	return NO;
}

/*! Stores a host error; YES when there is none. */
static BOOL FxGripKeyframesAccept(NSError *hostError, NSError **error)
{
	if (hostError == nil) {
		return YES;
	}
	if (error != NULL) {
		*error = hostError;
	}
	return NO;
}

/*! Even spacing from 0 through 1; one value goes at 0. */
static NSArray<NSNumber *> *FxGripKeyframesEvenFractions(NSUInteger count)
{
	NSMutableArray<NSNumber *> *fractions = [NSMutableArray arrayWithCapacity:count];
	for (NSUInteger index = 0; index < count; index++) {
		[fractions addObject:@(count > 1 ? (double)index / (double)(count - 1) : 0.0)];
	}
	return fractions;
}

static BOOL FxGripKeyframesFractionsFit(NSArray<NSNumber *> *fractions, NSUInteger count)
{
	if (fractions.count != count) {
		return NO;
	}
	double previous = -1.0;
	for (NSNumber *fraction in fractions) {
		double place = fraction.doubleValue;
		if (!(place >= 0.0 && place <= 1.0) || place <= previous) {
			return NO;
		}
		previous = place;
	}
	return YES;
}

/*!
	@abstract	The category that writes a parameter's keyframes across the effect's duration.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripTileableEffect (Keyframes)

- (BOOL)setKeyframeValues:(NSArray<NSNumber *> *)values
			  atFractions:(nullable NSArray<NSNumber *> *)fractions
			  ofParameter:(FxParameterId)parameterID
			 segmentStyle:(FxKeyframeSegmentStyle)segmentStyle
				 undoName:(nullable NSString *)undoName
					error:(NSError * _Nullable *)error
{
	id<FxGripParameter> parameter = self[parameterID];
	BOOL isInteger = [parameter isKindOfClass:FxGripIntParameter.class];
	if (!isInteger && ![parameter isKindOfClass:FxGripFloatParameter.class]) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesInvalid, [NSString stringWithFormat:
			@"Parameter %d is not a float, percent, angle, or integer parameter.", parameterID]);
	}
	if (values.count == 0) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesInvalid, @"A keyframe preset needs at least one value.");
	}
	NSArray<NSNumber *> *places = fractions ?: FxGripKeyframesEvenFractions(values.count);
	if (!FxGripKeyframesFractionsFit(places, values.count)) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesInvalid,
			@"The keyframe fractions must increase from 0 through 1, one for each value.");
	}
	CMTime start = self.effectStartTime;
	CMTime duration = self.effectDurationTime;
	if (!CMTIME_IS_NUMERIC(start) || !CMTIME_IS_NUMERIC(duration) || CMTimeCompare(duration, kCMTimeZero) <= 0) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesInvalid, @"The effect reports no duration to place keyframes in.");
	}

	id<FxKeyframeAPI_v3> keyframeAPI = self.apiManager.keyframeAPIv3;
	id<FxParameterSettingAPI_v5> settingAPI = self.apiManager.paramSetAPIv5;
	if (keyframeAPI == nil || settingAPI == nil) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesRefused, @"The host supplies no keyframe API.");
	}

	id<FxUndoAPI> undoAPI = undoName != nil ? self.apiManager.undoAPIv1 : nil;
	BOOL grouped = undoAPI != nil && [undoAPI startUndoGroup:undoName];
	BOOL written = [self removeKeyframesOfParameter:parameterID error:error];
	for (NSUInteger index = 0; written && index < values.count; index++) {
		FxKeyframe keyframe;
		FxInitKeyframe(keyframe, kFxKeyframe_V3);
		keyframe.time = CMTimeAdd(start, CMTimeMultiplyByFloat64(duration, places[index].doubleValue));
		keyframe.segmentStyle = segmentStyle;
		written = FxGripKeyframesAccept([keyframeAPI addKeyframe:&keyframe toParameter:parameterID andChannel:0], error);
		if (!written) {
			break;
		}
		BOOL stored = isInteger
			? [settingAPI setIntValue:values[index].intValue toParameter:parameterID atTime:keyframe.time]
			: [settingAPI setFloatValue:values[index].doubleValue toParameter:parameterID atTime:keyframe.time];
		if (!stored) {
			written = FxGripKeyframesFail(error, kFxGripError_KeyframesRefused, [NSString stringWithFormat:
				@"The host refuses the value of keyframe %lu of parameter %d.", (unsigned long)index, parameterID]);
		}
	}
	if (grouped) {
		[undoAPI endUndoGroup];
	}
	return written;
}

- (BOOL)removeKeyframesOfParameter:(FxParameterId)parameterID error:(NSError * _Nullable *)error
{
	id<FxKeyframeAPI_v3> keyframeAPI = self.apiManager.keyframeAPIv3;
	if (keyframeAPI == nil) {
		return FxGripKeyframesFail(error, kFxGripError_KeyframesRefused, @"The host supplies no keyframe API.");
	}
	NSUInteger channels = 0;
	if (!FxGripKeyframesAccept([keyframeAPI channelCount:&channels forParameter:parameterID], error)) {
		return NO;
	}
	for (NSUInteger channel = 0; channel < channels; channel++) {
		NSUInteger count = 0;
		if (!FxGripKeyframesAccept([keyframeAPI keyframeCount:&count forParameter:parameterID andChannel:channel], error)) {
			return NO;
		}
		if (count > 0 && !FxGripKeyframesAccept([keyframeAPI removeAllKeyframesForParameter:parameterID andChannel:channel], error)) {
			return NO;
		}
	}
	return YES;
}

@end
