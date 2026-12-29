// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
/*!
	@file  FxGripOfxTestHost.h
	@brief A host for one plug-in object, with the rules FxPlug hosts follow.
	@discussion It refuses a parameter write outside a callback that allows one, gives no parameters to a
	render, and renders with an object that has no parameters. It counts what broke a rule.
*/
#import <FxGrip/FxGrip.h>
#import <XCTest/XCTest.h>

#import "FxPlugStub.h"

NS_ASSUME_NONNULL_BEGIN

typedef simd_float4 (^FxGripOfxTestPicture)(double x, double y);

@interface FxGripOfxTestParameter : NSObject
@property (copy) NSString *kind;
@property (copy) NSString *name;
@property UInt32 parent;
@property FxParameterFlags flags;
@property (strong, nullable) id value;
@property (copy, nullable) NSArray<NSNumber *> *range;	// minimum, maximum, slider minimum, slider maximum
@property (copy, nullable) NSArray<NSString *> *entries;
@property (strong) NSMutableDictionary<NSNumber *, id> *keys;	// by frame
@end

@interface FxGripOfxTestHost : NSObject <PROAPIAccessing>

/*! Makes the effect as a new instance, with its parameters. */
+ (instancetype)hostWithClass:(Class)effectClass;
/*! Makes the object with parameters that a host saved: no instance is added to a document. */
- (void)reopen;

@property (readonly) FxGripTileableEffect *effect;
/*! Lets go of the effect, as a host does with a removed one. */
- (void)removeEffect;
@property (readonly) NSMutableDictionary<NSNumber *, FxGripOfxTestParameter *> *parameters;
@property (readonly) NSMutableArray<NSNumber *> *order;
@property CMTime frameDuration;	// 1/30 s at first
@property NSInteger frames;		// 100 at first
@property CMTime timeOffset;	// the time of frame 0
@property CGSize size;			// the image, in image units; 32 x 20 at first
@property CGPoint origin;		// the image's lower left, in image units
@property double scaleX;		// pixels for an image unit
@property double scaleY;
@property double playhead;
@property NSInteger refusedWrites;
@property NSInteger callsInRender;
@property NSInteger undoGroups;
@property (readonly) NSMutableArray<NSString *> *failures;
/*! The clip in image units from the lower left; the frame is the request's. */
@property (copy) simd_float4 (^source)(double x, double y, double frame);
/*! Hands over the images of the wells with their top row first, as Motion and Final Cut Pro do. */
@property BOOL topLeftWells;
/*! The images of the wells; no entry is an empty well. */
@property (strong) NSMutableDictionary<NSNumber *, simd_float4 (^)(double x, double y, double frame)> *wells;
@property (readonly) NSArray<FxImageTileRequest *> *requests;
@property (readonly) NSArray<NSValue *> *sourceRects;
@property (readonly) FxRect output;
/*! Splits the output in this many tiles. 1 at first. */
@property NSInteger tiles;
/*! Renders with the object that has the parameters. NO at first. */
@property BOOL sameObject;

- (UInt32)idOf:(NSString *)name;
- (FxGripOfxTestParameter *)parameterNamed:(NSString *)name;
- (void)set:(NSString *)name to:(id)value;
/*! As the user does: the effect gets `parameterChanged`. */
- (void)change:(NSString *)name to:(id)value;
- (void)click:(NSString *)name;
/*! What the effect asked to analyze: the well's ID, 0 for the clip, and -1 for nothing. */
@property NSInteger analysisClip;
@property BOOL analysisBackward;
/*! The size of the frames of an analysis against the image. 1 at first. */
@property double analysisScale;
/*! Sends the frames of the analysis the effect asked for. The host interrupts it after `count` frames. Runs
    `between` after each frame. */
- (void)analyzeAtMost:(NSInteger)count between:(nullable void (^)(double frame))between;
/*! An on-screen control of the effect's class on the same parameters. */
- (FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay;
/*! Presses the button of the pointer at a place of the image, drags it along the others, and lets go. Returns
    the part the press hit. */
- (NSInteger)drag:(FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay through:(NSArray<NSValue *> *)places;
/*! The overlay's picture on a clear canvas twice the size of the image and 20 pixels larger, top row first. */
- (nullable FxGripTilePixels *)draw:(FxGripOnScreenControl<FxOnScreenControl_v4> *)overlay;
/*! The window the effect asked for. It is never on screen. Nil while none is open. */
@property (strong, nullable) NSWindow *window;
/*! The largest size the effect asked for, or zero for a window of a fixed size. */
@property CGSize largestWindow;
/*! The windows made, and the ones the effect closed. */
@property NSInteger windowsMade;
@property NSInteger windowsClosed;
/*! Whether the host answers a window request with an error, and whether it offers windows at all. */
@property BOOL refusesWindows;
@property BOOL withoutWindows;
/*! Closes the window as the user does. */
- (void)userClosesWindow;
/*! Runs what waits on the main queue. */
- (void)settle;
- (CMTime)timeOfFrame:(double)frame;
/*! Runs a render. The result has the output's pixel bounds. Nil after an error. */
- (nullable FxGripTilePixels *)renderFrame:(double)frame error:(NSError **)error;
- (nullable FxGripTilePixels *)renderTime:(CMTime)time error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
