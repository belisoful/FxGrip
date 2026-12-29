/*!
	@file       FxGripShutter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShutter
	@abstract   The shutter of a motion blur: how long it is open, where around the frame, and the times it samples.
	@discussion Introduced in FxGrip 0.1.0. The class holds the settings, makes the parameters that set them,
	            and computes the samples. A shader reaches the same samples through the `shutter` key of a
	            metadata value.
*/

#ifndef FxGripShutter_h
#define FxGripShutter_h

#import <Foundation/Foundation.h>
#import <CoreMedia/CoreMedia.h>
#import <FxGrip/FxGripTypes.h>

NS_ASSUME_NONNULL_BEGIN

@class FxGripTileableEffect;

/*!
	@enum       FxGripShutterPhase
	@abstract   Where the open time of a shutter lies around the frame. The values are those of the phase menu.
	@discussion Introduced in FxGrip 0.1.0.
*/
typedef NS_ENUM(NSInteger, FxGripShutterPhase) {
	/*! Half of the open time lies before the frame's time and half after it. */
	FxGripShutterPhaseCentered = 0,
	/*! The shutter opens at the frame's time. */
	FxGripShutterPhaseStart,
	/*! The shutter closes at the frame's time. */
	FxGripShutterPhaseEnd,
	/*! The shutter opens at an offset from the frame's time. */
	FxGripShutterPhaseCustom,
};

/*!
	@class      FxGripShutter
	@abstract   An immutable shutter, in frames.
	@discussion Introduced in FxGrip 0.1.0. The samples lie at the middle of equal parts of the open time, so
				their average is even around its middle. A closed shutter has one sample, the frame's own time.

	An effect adds the four parameters to its configuration and reads them back:

	```objc
	[parameters addObjectsFromArray:[[FxGripShutter shutterWithLength:0.5 phase:FxGripShutterPhaseCentered offset:0.0 samples:8]
										parametersConfigurationWithFirstID:kMyShutterID maximumSamples:64]];

	FxGripShutter *shutter = [FxGripShutter shutterOfEffect:self firstID:kMyShutterID atTime:renderTime];
	```
*/
@interface FxGripShutter : NSObject

/*! How long the shutter is open, in frames. 0 is a closed shutter. */
@property (nonatomic, readonly) double length;

/*! Where the open time lies around the frame. */
@property (nonatomic, readonly) FxGripShutterPhase phase;

/*! When the shutter opens, in frames from the frame's time. Applies to FxGripShutterPhaseCustom. */
@property (nonatomic, readonly) double offset;

/*! The samples of an open shutter, at least 1. */
@property (nonatomic, readonly) NSInteger samples;

/*! The time from the frame at which the shutter opens, in frames; 0 for a closed shutter. */
@property (nonatomic, readonly) double opening;

/*!
	@property   sampleOffsets
	@abstract   The samples in time order, in frames from the frame's time.
	@discussion Introduced in FxGrip 0.1.0. A host delivers whole frames, so a request for a picture rounds
				an offset; a parameter answers at the exact time. One element for a closed shutter.
*/
@property (nonatomic, readonly) NSArray<NSNumber *> *sampleOffsets;

/*! A shutter with a length in frames, a phase, the offset of a custom phase, and a number of samples. A length
	that is negative or no number is a closed shutter. */
+ (instancetype)shutterWithLength:(double)length
							phase:(FxGripShutterPhase)phase
						   offset:(double)offset
						  samples:(NSInteger)samples;

/*! The length in frames of a shutter angle in radians, the unit of an angle parameter. A whole turn is one frame. */
+ (double)lengthForAngle:(double)radians;

/*!
	@method     timeOfSampleAtIndex:frameTime:frameDuration:
	@abstract   The time of a sample of sampleOffsets, for reading parameters there.
*/
- (CMTime)timeOfSampleAtIndex:(NSUInteger)index frameTime:(CMTime)frameTime frameDuration:(CMTime)frameDuration;

/*!
	@method     parametersConfigurationWithFirstID:maximumSamples:
	@abstract   The configurations of four parameters that set a shutter, with the receiver as their default.
	@param      firstID The ID of the length. The phase, the offset, and the samples take the three that follow.
	@param      maximumSamples The most samples the user can choose.
	@discussion Introduced in FxGrip 0.1.0. The offset is enabled for the custom phase alone. The names are
				Shutter, Shutter Phase, Shutter Offset, and Shutter Samples.
*/
- (NSArray<NSDictionary<NSString *, id> *> *)parametersConfigurationWithFirstID:(FxParameterId)firstID
																 maximumSamples:(NSInteger)maximumSamples;

/*! The shutter the four parameters set at a time; nil when the effect lacks one of them. The parameter APIs
	answer in the plug-in state and not in a render, so an effect reads the shutter for its state. */
+ (nullable instancetype)shutterOfEffect:(FxGripTileableEffect *)effect firstID:(FxParameterId)firstID atTime:(CMTime)time;

/*! Unavailable. A shutter is built with its settings. */
- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripShutter_h */
