// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  AETestHost.h
	@brief A host application in memory. It keeps the parameters an effect makes and runs its render steps in
	the order Motion and Final Cut Pro use.
*/
#pragma once

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGrip.h>
#import <FxPlugStub.h>
#import <XCTest/XCTest.h>

NS_ASSUME_NONNULL_BEGIN

/*! A parameter as the host keeps it. */
@interface AETestParameter : NSObject
@property UInt32 identifier;
@property (copy) NSString *type;
@property (copy) NSString *name;
@property FxParameterFlags flags;
/*! The arguments of the call that made it, by their names. */
@property (copy) NSDictionary<NSString *, id> *configuration;
@property (copy, nullable) NSArray<NSString *> *entries;
/*! Numbers for each channel, or one object. The value of a parameter without keyframes. */
@property (copy) NSArray *value;
/*! Values by time. Numbers are linear in between. */
@property (readonly) NSMutableDictionary<NSValue *, NSArray *> *keys;
- (NSArray *)valueAtTime:(CMTime)time;
@end

typedef void (^AETestPainter)(simd_float4 *pixel, NSInteger x, NSInteger y);

@interface AETestHost : NSObject <PROAPIAccessing>

/*! The effect with a display name after the steps of a new effect: parameters, setup, document. */
- (FxGripTileableEffect *)addEffect:(NSString *)name;
/*! An effect that opens from this host's parameters, as a project does after a reopen. */
- (FxGripTileableEffect *)openEffect:(NSString *)name;
/*! A host whose project holds the same parameters and values. */
- (AETestHost *)copyOfProject;
/*! The plug-in class of an effect. */
+ (nullable Class)classOfEffect:(NSString *)name;
/*! The record the class registers. */
+ (NSDictionary *)registrationOfEffect:(NSString *)name;

@property (readonly) NSMutableDictionary<NSNumber *, AETestParameter *> *parameters;
/*! The identifiers in the order of the panel. An end of a group is 0. */
@property (readonly) NSMutableArray<NSNumber *> *order;
- (AETestParameter *)objectAtIndexedSubscript:(NSUInteger)identifier;

/*! Whether a value the effect writes comes back as a change, as in Motion. */
@property BOOL reportsWrites;
/*! Whether the host takes values while it adds an effect, and offers names and menus only afterwards. */
@property BOOL takesValuesEarly;
@property (weak) FxGripTileableEffect *effect;

/*! 30 frames a second by default, with a layer that starts at 3600 s and lasts 10 s. */
@property CMTime frameDuration;
@property CMTime start;
@property CMTime duration;
@property CMTime now;
@property CMTime playhead;
/*! The host rounds the time of a frame to this timescale. 0 at first, for exact times. */
@property int32_t timescale;
- (CMTime)timeOfFrame:(NSInteger)frame;

/*! A path in pixels of the image, y up. */
@property (copy, nullable) NSArray<NSValue *> *pathPoints;
/*! The lights and the camera exist when this is not nil. */
@property (copy, nullable) NSArray<NSColor *> *lights;

#pragma mark Windows

/*! The window the host made. The host answers a request later, and on a thread of its own. */
@property (nullable) NSWindow *window;
@property CGSize largestWindow;
@property NSInteger windowsMade;
@property NSInteger windowsClosed;
/*! The host answers with an error. */
@property BOOL refusesWindows;
/*! The host has no interface for windows. */
@property BOOL withoutWindows;
/*! The host has the first interface for windows only. */
@property BOOL onlyFixedWindows;
- (void)userClosesWindow;

#pragma mark The viewer

/*! The viewer shows the image at this scale with its lower left corner at the origin. */
@property double viewerScale;
@property CGPoint viewerOrigin;
@property CGSize viewerImageSize;
@property (nonatomic, nullable) NSCursor *cursor;

#pragma mark Rendering

/*! The size of the layer in pixels of the image. */
@property CGSize imageSize;
/*! Pixels of the render for each pixel of the image. */
@property double scale;
/*! Moves the images in the pixel space of the host. */
@property FxPoint2D offset;
@property FxQuality quality;
@property int bitsPerChannel;
/*! Paints a pixel of the layer. `x` and `y` count from the lower left corner in pixels of the render. The color is premultiplied. */
@property (copy, nullable) AETestPainter painter;
/*! Paints the layer at a frame other than the one rendered. */
@property (copy, nullable) void (^framePainter)(NSInteger frame, simd_float4 *pixel, NSInteger x, NSInteger y);
/*! The picture of an image well by its identifier. It has a top left origin, as both hosts send it. A well without one is empty. */
@property (readonly) NSMutableDictionary<NSNumber *, AETestPainter> *wells;
@property CGSize wellSize;

/*! Runs every step for a frame. `tile` is a part of the output in pixels, or nil for all of it. */
- (nullable FxGripTilePixels *)renderEffect:(FxGripTileableEffect *)effect frame:(NSInteger)frame;
- (nullable FxGripTilePixels *)renderEffect:(FxGripTileableEffect *)effect frame:(NSInteger)frame tile:(const FxRect *_Nullable)tile;
/*! The error of the last step that failed. */
@property (nullable) NSError *lastError;
/*! The state and the requests of the last render. */
@property (nullable) NSData *lastState;
@property (copy, nullable) NSArray<FxImageTileRequest *> *lastRequests;
/*! The rectangle the effect gave for its output and for each source. */
@property FxRect lastOutput;
@property (copy, nullable) NSArray<NSValue *> *lastSourceTiles;

@end

NS_ASSUME_NONNULL_END
