/*!
	@file       FxGripTileableEffect+Keyframes.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-24
	@header     FxGripTileableEffect+Keyframes
	@abstract   The category that writes a parameter's keyframes across the effect's duration.
	@discussion Introduced in FxGrip 0.1.0. A plug-in that offers preset animations, such as a fade or a
	            dip, replaces a parameter's keyframes with a short list of values. The category places
	            the values over the effect's own time through FxKeyframeAPI_v3 and groups the edit
	            into one undo step.
*/

#ifndef FxGripTileableEffect_Keyframes_h
#define FxGripTileableEffect_Keyframes_h

#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGripTileableEffect.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@abstract	The category that writes a parameter's keyframes across the effect's duration.
	@discussion	Introduced in FxGrip 0.1.0. Call these methods where the host accepts parameter writes: a
				parameter action, a button's selector, or an out-of-band access. They write a float,
				percent, angle, or integer parameter, whose one channel holds its keyframes.
*/
@interface FxGripTileableEffect (Keyframes)

/*!
	@method		setKeyframeValues:atFractions:ofParameter:segmentStyle:undoName:error:
	@abstract	Replaces a parameter's keyframes with values placed over the effect's duration.
	@param		values			The keyframe values, in time order. At least one.
	@param		fractions		The place of each value from 0, the effect's start, through 1, its end;
								increasing, one for each value. Nil spreads the values evenly.
	@param		parameterID		The parameter to write.
	@param		segmentStyle	The interpolation from each keyframe to the next.
	@param		undoName		The name of the undo step; nil leaves the edits ungrouped, for a caller
								that opens its own group.
	@param		error			Receives the failure.
	@return		YES when every keyframe is written.
	@discussion	Introduced in FxGrip 0.1.0. One value with nil fractions goes at the start. The result is
				one of these:

	- The parameter does not exist or has another type, values is empty, the fractions do not fit
	  the values, or the effect reports no duration → NO with kFxGripError_KeyframesInvalid, and the
	  parameter keeps its keyframes.
	- The host has no keyframe API or refuses a value → NO with kFxGripError_KeyframesRefused.
	- The host refuses a keyframe → NO with the host's error.

	A failure after the old keyframes are removed leaves the new keyframes written so far. The undo
	step restores the old ones.
*/
- (BOOL)setKeyframeValues:(NSArray<NSNumber *> *)values
			  atFractions:(nullable NSArray<NSNumber *> *)fractions
			  ofParameter:(FxParameterId)parameterID
			 segmentStyle:(FxKeyframeSegmentStyle)segmentStyle
				 undoName:(nullable NSString *)undoName
					error:(NSError * _Nullable *)error;

/*!
	@method		removeKeyframesOfParameter:error:
	@abstract	Removes every keyframe of a parameter, from each of its channels.
	@param		parameterID	The parameter to clear.
	@param		error		Receives the failure.
	@return		YES when the parameter has no keyframes left.
	@discussion	Introduced in FxGrip 0.1.0. A parameter of any type with keyframe channels is accepted. A
				channel with no keyframes is left alone. The host decides the value that remains, so a
				caller that needs a particular value sets it afterward.
*/
- (BOOL)removeKeyframesOfParameter:(FxParameterId)parameterID error:(NSError * _Nullable *)error;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripTileableEffect_Keyframes_h */
