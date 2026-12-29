/*!
	@file       FxGripShutter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShutter
	@abstract   Implements the settings, the parameters, and the samples of a shutter.
	@discussion Introduced in FxGrip 0.1.0. OfxGrip's Shutter computes its times with the same arithmetic, so
	            a port of an effect samples the same times.
*/

#import "FxGripShutter.h"
#import "FxGripTileableEffect.h"
#import "FxGripTileableEffect+Timing.h"
#import "FxGripFloatParameter.h"
#import "FxGripIntParameter.h"
#import "FxGrip_ARC.h"

/*! The places of the parameters after the first ID. */
enum { kShutterLength = 0, kShutterPhase, kShutterOffset, kShutterSamples };

@implementation FxGripShutter

+ (instancetype)shutterWithLength:(double)length
							phase:(FxGripShutterPhase)phase
						   offset:(double)offset
						  samples:(NSInteger)samples
{
	FxGripShutter *shutter = [[self alloc] fxg_init];
	shutter->_length = length > 0.0 && isfinite(length) ? length : 0.0;
	shutter->_phase = phase;
	shutter->_offset = isfinite(offset) ? offset : 0.0;
	shutter->_samples = MAX(samples, 1);
	return NARC_AUTORELEASE(shutter);
}

- (instancetype)fxg_init
{
	return [super init];
}

+ (double)lengthForAngle:(double)radians
{
	return radians / (2.0 * M_PI);
}

- (double)opening
{
	if (self.length == 0.0) {
		return 0.0;
	}
	switch (self.phase) {
		case FxGripShutterPhaseStart:
			return 0.0;
		case FxGripShutterPhaseEnd:
			return -self.length;
		case FxGripShutterPhaseCustom:
			return self.offset;
		case FxGripShutterPhaseCentered:
			break;
	}
	return -self.length / 2.0;
}

- (NSArray<NSNumber *> *)sampleOffsets
{
	NSInteger count = self.length > 0.0 ? self.samples : 1;
	NSMutableArray<NSNumber *> *offsets = [NSMutableArray arrayWithCapacity:count];
	for (NSInteger index = 0; index < count; index++) {
		[offsets addObject:@(self.opening + self.length * (index + 0.5) / count)];
	}
	return offsets;
}

- (CMTime)timeOfSampleAtIndex:(NSUInteger)index frameTime:(CMTime)frameTime frameDuration:(CMTime)frameDuration
{
	double offset = self.sampleOffsets[index].doubleValue;
	if (offset == trunc(offset) && fabs(offset) <= INT32_MAX) {
		return FxGripTimeByOffsettingFrames(frameTime, (NSInteger)offset, frameDuration);
	}
	return CMTimeAdd(frameTime, CMTimeMultiplyByFloat64(frameDuration, offset));
}

#pragma mark Parameters

- (NSArray<NSDictionary<NSString *, id> *> *)parametersConfigurationWithFirstID:(FxParameterId)firstID
																 maximumSamples:(NSInteger)maximumSamples
{
	NSString *offsetKey = @(firstID + kShutterOffset).stringValue;
	NSDictionary *enables = @{
		@(FxGripShutterPhaseCustom).stringValue: @{ kFxParameterProperty_TargetPresetFlags: @{ offsetKey: @"-disabled" } },
		kFxParameterProperty_Default: @{ kFxParameterProperty_TargetPresetFlags: @{ offsetKey: @"+disabled" } },
	};
	return @[
		@{
			kFxParameterProperty_Id: @(firstID + kShutterLength),
			kFxParameterProperty_Type: kFxParameterType_Float,
			kFxParameterProperty_Name: @"Shutter",
			kFxParameterProperty_Description: @"How long the shutter is open, in frames",
			kFxParameterProperty_Default: @(self.length),
			kFxParameterProperty_Minimum: @0.0,
			kFxParameterProperty_Maximum: @100.0,
			kFxParameterProperty_SliderMinimum: @0.0,
			kFxParameterProperty_SliderMaximum: @2.0,
			kFxParameterProperty_Delta: @0.01,
		},
		@{
			kFxParameterProperty_Id: @(firstID + kShutterPhase),
			kFxParameterProperty_Type: kFxParameterType_Menu,
			kFxParameterProperty_Name: @"Shutter Phase",
			kFxParameterProperty_Description: @"Where the open time lies around the frame",
			kFxParameterProperty_MenuItems: @[ @"Centered", @"Start", @"End", @"Custom" ],
			kFxParameterProperty_Default: @(self.phase),
			kFxParameterProperty_TargetPreset: enables,
		},
		@{
			kFxParameterProperty_Id: @(firstID + kShutterOffset),
			kFxParameterProperty_Type: kFxParameterType_Float,
			kFxParameterProperty_Name: @"Shutter Offset",
			kFxParameterProperty_Description: @"When the shutter opens, in frames from the frame's time",
			kFxParameterProperty_Default: @(self.offset),
			kFxParameterProperty_Minimum: @(-100.0),
			kFxParameterProperty_Maximum: @100.0,
			kFxParameterProperty_SliderMinimum: @(-1.0),
			kFxParameterProperty_SliderMaximum: @1.0,
			kFxParameterProperty_Delta: @0.01,
			kFxParameterProperty_Flags: self.phase == FxGripShutterPhaseCustom ? @[] : @[ @"disabled" ],
		},
		@{
			kFxParameterProperty_Id: @(firstID + kShutterSamples),
			kFxParameterProperty_Type: kFxParameterType_Integer,
			kFxParameterProperty_Name: @"Shutter Samples",
			kFxParameterProperty_Description: @"The images averaged into one frame",
			kFxParameterProperty_Default: @(MIN(self.samples, MAX(maximumSamples, 1))),
			kFxParameterProperty_Minimum: @1,
			kFxParameterProperty_Maximum: @(MAX(maximumSamples, 1)),
		},
	];
}

+ (nullable instancetype)shutterOfEffect:(FxGripTileableEffect *)effect firstID:(FxParameterId)firstID atTime:(CMTime)time
{
	id length = effect[firstID + kShutterLength], offset = effect[firstID + kShutterOffset];
	// A menu parameter is an integer parameter.
	id phase = effect[firstID + kShutterPhase], samples = effect[firstID + kShutterSamples];
	if (![length isKindOfClass:FxGripFloatParameter.class] || ![offset isKindOfClass:FxGripFloatParameter.class]
		|| ![phase isKindOfClass:FxGripIntParameter.class] || ![samples isKindOfClass:FxGripIntParameter.class]) {
		return nil;
	}
	return [self shutterWithLength:[(FxGripFloatParameter *)length valueAtTime:time]
							 phase:(FxGripShutterPhase)[(FxGripIntParameter *)phase valueAtTime:time]
							offset:[(FxGripFloatParameter *)offset valueAtTime:time]
						   samples:[(FxGripIntParameter *)samples valueAtTime:time]];
}

@end
