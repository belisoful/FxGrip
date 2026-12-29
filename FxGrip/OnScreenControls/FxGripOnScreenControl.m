/*!
	@file       FxGripOnScreenControl.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripOnScreenControl
	@abstract   Implements the on-screen control base: the Metal draw scaffold, the shadow pass, the
	            draw kit, and mouse and key routing to parts.
	@discussion Introduced in FxGrip 0.1.0. drawOSCWithWidth: renders a shadow phase, one offscreen
	            render and blur per distinct blur radius, then the crisp foreground on top. The mouse
	            handlers track the last object-space position, apply the Option fine-drag and Shift
	            axis-constrain at the base, and route the drag delta to the active part. A double-click
	            is synthesized from two clicks on one part, since FxPlug carries no click count.
*/

#import "FxGripOnScreenControl.h"
#import "FxGripOSCPart.h"
#import "FxGripInterpolatingDictionary.h"
#import "FxGripEventModifiers.h"
#import "FxGripMTLDeviceCache.h"
#import "FxTileImage+FxGrip.h"
#import "FxGripTextImage.h"
#import "FxGripOSCPart.h"
#import "FxGrip_ARC.h"
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>

/*! Converts a canvas point to the OSC pipeline's viewport-centered Metal coordinates. */
CGPoint FxGripOSCMetalPointFromCanvasPoint(CGPoint canvasPoint, CGSize canvasSize)
{
	// The flip matches the OSC surface's row order; centering matches the vertex
	// shader's half-viewport normalization.
	return CGPointMake(canvasPoint.x - canvasSize.width / 2.0,
					   (canvasSize.height - canvasPoint.y) - canvasSize.height / 2.0);
}

/*! The part of a segment inside a rectangle, as two fractions of its length. NO when none is. */
static BOOL FxGripOSCClipSegment(CGPoint start, CGPoint end, CGRect rect, double *first, double *last)
{
	double low = 0.0, high = 1.0;
	const double from[2] = { start.x, start.y };
	const double delta[2] = { end.x - start.x, end.y - start.y };
	const double least[2] = { CGRectGetMinX(rect), CGRectGetMinY(rect) };
	const double most[2] = { CGRectGetMaxX(rect), CGRectGetMaxY(rect) };
	for (NSUInteger axis = 0; axis < 2; axis++) {
		if (delta[axis] == 0.0) {
			if (from[axis] < least[axis] || from[axis] > most[axis]) {
				return NO;
			}
			continue;
		}
		double one = (least[axis] - from[axis]) / delta[axis];
		double two = (most[axis] - from[axis]) / delta[axis];
		low = MAX(low, MIN(one, two));
		high = MIN(high, MAX(one, two));
	}
	*first = low;
	*last = high;
	return low < high;
}

/*! The dash pattern in pixels with an even count, or nil for a solid stroke. */
static NSArray<NSNumber *> *FxGripOSCPixelDash(NSArray<NSNumber *> *dash, double scale, double *total)
{
	NSMutableArray<NSNumber *> *lengths = [NSMutableArray arrayWithCapacity:dash.count * 2];
	*total = 0.0;
	for (NSUInteger index = 0; index < dash.count * (1 + dash.count % 2); index++) {
		double length = dash[index % dash.count].doubleValue * scale;
		if (!(length >= 0.0) || isinf(length)) {
			return nil;
		}
		*total += length;
		[lengths addObject:@(length)];
	}
	return *total > 0.0 ? lengths : nil;
}

/*! YES when a dash is painted at the end of a path of a length, so it runs on into the first one. */
static BOOL FxGripOSCDashIsOpenAt(double pathLength, NSArray<NSNumber *> *lengths, double period)
{
	double rest = fmod(pathLength, period);
	if (rest == 0.0) {
		rest = period;
	}
	NSUInteger index = 0;
	while (index + 1 < lengths.count && rest > lengths[index].doubleValue) {
		rest -= lengths[index].doubleValue;
		index++;
	}
	return index % 2 == 0;
}

/*! The points of a stroke that differ from the one before them, with the first one again at the end of a
	closed path. The caller frees the result. */
static CGPoint *FxGripOSCStrokePoints(const CGPoint *canvasPoints, NSUInteger count, BOOL closed, NSUInteger *pointCount)
{
	*pointCount = 0;
	CGPoint *points = malloc((count + 1) * sizeof(CGPoint));
	if (points == NULL) {
		return NULL;
	}
	NSUInteger used = 0;
	for (NSUInteger index = 0; index < count; index++) {
		CGPoint point = canvasPoints[index];
		if (isfinite(point.x) && isfinite(point.y) && (used == 0 || !CGPointEqualToPoint(point, points[used - 1]))) {
			points[used++] = point;
		}
	}
	if (closed && used > 1 && !CGPointEqualToPoint(points[0], points[used - 1])) {
		points[used++] = points[0];
	}
	*pointCount = used;
	return points;
}

/*! The pieces of a stroke that reach the canvas, one for each dash of each straight part of the path,
	as FxGripOSCStrokeSegment values moved by offset. */
static NSData *FxGripOSCStrokeSegments(const CGPoint *canvasPoints, NSUInteger count, BOOL closed, double pixelWidth,
									   NSArray<NSNumber *> *dash, double scale, CGSize canvasSize, vector_float2 offset)
{
	NSMutableData *segments = [NSMutableData data];
	NSUInteger pointCount = 0;
	CGPoint *points = FxGripOSCStrokePoints(canvasPoints, count, closed, &pointCount);
	NSUInteger partCount = pointCount > 1 ? pointCount - 1 : 0;
	double pathLength = 0.0;
	for (NSUInteger index = 0; index < partCount; index++) {
		pathLength += hypot(points[index + 1].x - points[index].x, points[index + 1].y - points[index].y);
	}

	// A pattern finer than a pixel shows as a solid stroke, and a path beyond the precision of its length has no phase.
	double period = 0.0;
	NSArray<NSNumber *> *lengths = dash != nil ? FxGripOSCPixelDash(dash, scale, &period) : nil;
	if (period < 1.0 || pathLength > 1e9) {
		lengths = nil;
	}
	BOOL joinsAtClose = closed && (lengths == nil || FxGripOSCDashIsOpenAt(pathLength, lengths, period));

	double reach = pixelWidth / 2.0 + 2.0 + MAX(fabs(offset.x), fabs(offset.y));
	CGRect visible = CGRectInset(CGRectMake(0.0, 0.0, canvasSize.width, canvasSize.height), -reach, -reach);
	// The piece that ends at the corner the next part starts from.
	NSUInteger openPiece = NSNotFound;
	BOOL firstPieceStartsPath = NO;
	double pathPosition = 0.0;
	for (NSUInteger index = 0; index < partCount; index++) {
		CGPoint from = points[index], to = points[index + 1];
		double partLength = hypot(to.x - from.x, to.y - from.y);
		double partPosition = pathPosition;
		pathPosition += partLength;
		double low = 0.0, high = 1.0;
		if (!FxGripOSCClipSegment(from, to, visible, &low, &high)) {
			openPiece = NSNotFound;
			continue;
		}
		BOOL joinsBefore = index > 0 || joinsAtClose, joinsAfter = index + 1 < partCount || joinsAtClose;
		double position = low * partLength, stop = high * partLength;
		NSUInteger dashIndex = 0;
		double phase = lengths != nil ? fmod(partPosition + position, period) : 0.0;
		while (dashIndex + 1 < lengths.count && phase >= lengths[dashIndex].doubleValue) {
			phase -= lengths[dashIndex].doubleValue;
			dashIndex++;
		}
		while (position < stop) {
			double next = stop;
			BOOL paints = YES, startsDash = NO, endsDash = NO;
			if (lengths != nil) {
				double rest = lengths[dashIndex].doubleValue - phase;
				paints = dashIndex % 2 == 0;
				startsDash = phase == 0.0 && partPosition + position > 0.0;
				endsDash = rest <= stop - position;
				next = endsDash ? position + rest : stop;
				phase = endsDash ? 0.0 : phase + (stop - position);
				dashIndex = endsDash ? (dashIndex + 1) % lengths.count : dashIndex;
			}
			BOOL cornerBefore = position == 0.0 && joinsBefore && !startsDash;
			BOOL cornerAfter = next == partLength && joinsAfter && (!endsDash || index + 1 == partCount);
			CGPoint first = CGPointMake(from.x + (to.x - from.x) * (position / partLength),
										from.y + (to.y - from.y) * (position / partLength));
			CGPoint last = CGPointMake(from.x + (to.x - from.x) * (next / partLength),
									   from.y + (to.y - from.y) * (next / partLength));
			first = FxGripOSCMetalPointFromCanvasPoint(position == 0.0 ? from : first, canvasSize);
			last = FxGripOSCMetalPointFromCanvasPoint(next == partLength ? to : last, canvasSize);
			FxGripOSCStrokeSegment piece = {
				.start = (vector_float2){ (float)first.x, (float)first.y } + offset,
				.end = (vector_float2){ (float)last.x, (float)last.y } + offset,
				.startCut = cornerBefore ? 0.0f : 1.0f,
				.endCut = cornerAfter ? 0.0f : 1.0f,
				.previous = cornerBefore && openPiece != NSNotFound ? (unsigned int)openPiece : FxGripOSCStrokeNoSegment,
				.next = FxGripOSCStrokeNoSegment,
			};
			if (paints && simd_distance(piece.start, piece.end) > 0.0f) {
				NSUInteger pieceIndex = segments.length / sizeof(piece);
				if (piece.previous != FxGripOSCStrokeNoSegment) {
					((FxGripOSCStrokeSegment *)segments.mutableBytes)[piece.previous].next = (unsigned int)pieceIndex;
				}
				if (pieceIndex == 0) {
					firstPieceStartsPath = index == 0 && position == 0.0;
				}
				[segments appendBytes:&piece length:sizeof(piece)];
				openPiece = cornerAfter ? pieceIndex : NSNotFound;
			} else {
				openPiece = NSNotFound;
			}
			position = next;
		}
	}
	// A closed path ends in a corner with its first piece.
	if (joinsAtClose && firstPieceStartsPath && openPiece != NSNotFound && openPiece > 1) {
		FxGripOSCStrokeSegment *pieces = segments.mutableBytes;
		pieces[0].previous = (unsigned int)openPiece;
		pieces[openPiece].next = 0;
	}
	free(points);
	return segments;
}

const simd_float4 kFxGripOSCUnselectedFillColor	= { 0.25, 0.25, 0.25, 0.25 };
const simd_float4 kFxGripOSCSelectedFillColor	= { 0.5, 0.5, 0.5, 0.5 };
const simd_float4 kFxGripOSCOutlineColor		= { 1.0, 1.0, 1.0, 1.0 };
const simd_float4 kFxGripOSCShadowColor			= { 0.25, 0.25, 0.25, 1.0 };

// Option fine-drag moves a part at this fraction of the mouse travel, matching the curve editor.
static const CGFloat kFxGripOSCFineDragScale = 0.1;

// A second click on the same part within this canvas-pixel radius and the system double-click
// interval is delivered to the part as a double-click; FxPlug carries no click count.
static const CGFloat kFxGripOSCDoubleClickSlop = 4.0;

@interface FxGripOnScreenControl ()
{
	FxGripAPIAccessing *_apiManager;
	NSMutableArray<FxGripOSCPart *> *_parts;
	NSLock *_lastPositionLock;
	CGPoint _lastObjectPosition;			// the last effective (post-scale, post-constrain) position
	CGPoint _dragStartObjectPosition;		// the click position, for Shift-constrained drags
	CGPoint _dragVirtualObjectPosition;		// accumulates scaled movement, for Option fine-drag
	CGPoint _lastRawObjectPosition;			// the last raw mouse position, to measure per-event travel

	// Double-click synthesis, touched only on the host's serial event thread.
	NSTimeInterval _lastMouseDownWallTime;	// wall-clock time of the last recorded mouse-down
	CGPoint _lastMouseDownCanvasPoint;		// its canvas position, to bound a double-click's travel
	NSInteger _lastMouseDownPart;			// its active part, so a double-click stays on one part

	// Transient render context, valid only for the span of one drawOSCWithWidth: pass.
	// The textured draw kit reaches these to swap pipelines mid-pass; a part draws only
	// while the host is inside that pass, so no cross-pass access occurs.
	FxGripMTLDeviceCacheItem *_activeDeviceCacheItem;
	id<MTLLibrary> _activeLibrary;
	id<MTLRenderPipelineState> _activeFlatPipelineState;
	MTLViewport _activeViewport;

	// Shadow-pass state, valid only within drawOSCWithWidth:. In the shadow pass the draw kit
	// emits each part's geometry offset by _fxShadowOffset in _fxShadowColor instead of its crisp
	// color; the control renders that offscreen, blurs it, and composites it beneath the crisp
	// control (see the shadow phase in drawOSCWithWidth:).
	BOOL _fxShadowPass;
	simd_float4 _fxShadowColor;
	vector_float2 _fxShadowOffset;
}
@end

/*!
	@abstract	The base class for FxPlug on-screen controls.
	@discussion	Introduced in FxGrip 0.1.0. The base drives the Metal drawing scaffold and shadow pass,
				converts coordinates and reads and writes parameters through the wrapped host APIs, and
				routes mouse and key events to the parts.
*/
@implementation FxGripOnScreenControl

/*! Initializes the control as its own plugin entry, with no bound effect instance. */
- (nullable instancetype)initWithAPIManager:(nonnull id<PROAPIAccessing>)apiManager
{
	self = [super init];
	if (self != nil) {
		// An OSC is its own plugin entry: there is no effect instance to bind.
		_apiManager = [[FxGripAPIAccessing alloc] initWithAPIManager:apiManager
															  effect:(id _Nonnull)nil];
		_pluginUUID = NARC_RETAIN(_apiManager.pluginUUID);
		_parts = NARC_RETAIN([NSMutableArray array]);
		_lastPositionLock = [[NSLock alloc] init];
		_lastObjectPosition = CGPointMake(-1.0, -1.0);
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_apiManager);
	NARC_RELEASE(_pluginUUID);
	NARC_RELEASE(_parts);
	NARC_RELEASE(_lastPositionLock);
	SUPER_DEALLOC();
}

- (nonnull id<FxGripAPIAccessing>)apiManager
{
	return (id<FxGripAPIAccessing>)_apiManager;
}

- (nonnull NSArray<FxGripOSCPart *> *)parts
{
	return [_parts copy];
}

- (void)addPart:(nonnull FxGripOSCPart *)part
{
	if (part == nil) {
		return;
	}
	part.control = self;
	[_parts addObject:part];
}

- (void)addParts:(nonnull NSArray<FxGripOSCPart *> *)parts
{
	for (FxGripOSCPart *part in parts) {
		[self addPart:part];
	}
}


#pragma mark Coordinate conversion

- (CGPoint)objectPointFromCanvasPoint:(CGPoint)canvasPoint
{
	id<FxOnScreenControlAPI_v4> oscAPI = self.apiManager.onScreenControlAPIv4;
	if (oscAPI == nil) {
		return canvasPoint;
	}
	CGPoint objectPoint = CGPointZero;
	[oscAPI convertPointFromSpace:kFxDrawingCoordinates_CANVAS
							fromX:canvasPoint.x
							fromY:canvasPoint.y
						  toSpace:kFxDrawingCoordinates_OBJECT
							  toX:&objectPoint.x
							  toY:&objectPoint.y];
	return objectPoint;
}

- (CGPoint)canvasPointFromObjectPoint:(CGPoint)objectPoint
{
	id<FxOnScreenControlAPI_v4> oscAPI = self.apiManager.onScreenControlAPIv4;
	if (oscAPI == nil) {
		return objectPoint;
	}
	CGPoint canvasPoint = CGPointZero;
	[oscAPI convertPointFromSpace:kFxDrawingCoordinates_OBJECT
							fromX:objectPoint.x
							fromY:objectPoint.y
						  toSpace:kFxDrawingCoordinates_CANVAS
							  toX:&canvasPoint.x
							  toY:&canvasPoint.y];
	return canvasPoint;
}


#pragma mark Parameter access

- (BOOL)getObjectPoint:(nonnull CGPoint *)objectPoint fromParameter:(FxParameterId)parameterID atTime:(CMTime)time
{
	id<FxParameterRetrievalAPI_v6> paramAPI = self.apiManager.paramGetAPIv6;
	if (paramAPI == nil) {
		return NO;
	}
	return [paramAPI getXValue:&objectPoint->x
						YValue:&objectPoint->y
				 fromParameter:parameterID
						atTime:time];
}

- (BOOL)setObjectPoint:(CGPoint)objectPoint toParameter:(FxParameterId)parameterID atTime:(CMTime)time
{
	id<FxParameterSettingAPI_v5> paramAPI = self.apiManager.paramSetAPIv5;
	if (paramAPI == nil) {
		return NO;
	}
	return [paramAPI setXValue:objectPoint.x
						YValue:objectPoint.y
				   toParameter:parameterID
						atTime:time];
}

- (BOOL)getFloatValue:(nonnull double *)value fromParameter:(FxParameterId)parameterID atTime:(CMTime)time
{
	id<FxParameterRetrievalAPI_v6> paramAPI = self.apiManager.paramGetAPIv6;
	if (paramAPI == nil) {
		return NO;
	}
	return [paramAPI getFloatValue:value fromParameter:parameterID atTime:time];
}

- (BOOL)setFloatValue:(double)value toParameter:(FxParameterId)parameterID atTime:(CMTime)time
{
	id<FxParameterSettingAPI_v5> paramAPI = self.apiManager.paramSetAPIv5;
	if (paramAPI == nil) {
		return NO;
	}
	return [paramAPI setFloatValue:value toParameter:parameterID atTime:time];
}

- (nonnull NSSet<Class> *)classesForCustomParameterID:(UInt32)parameterID
{
	for (FxGripOSCPart *part in self.parts) {
		NSSet<Class> *classes = [part customValueClassesForParameter:parameterID];
		if (classes != nil) {
			return classes;
		}
	}
	return [FxGripDictionary.classesForParameter.set setByAddingObjectsFromArray:@[ FxGripDictionary.class, FxGripInterpolatingDictionary.class ]];
}

- (nullable NSObject<NSSecureCoding, NSCopying> *)getCustomValueFromParameter:(FxParameterId)parameterID
																	   atTime:(CMTime)time
{
	id<FxParameterRetrievalAPI_v6> paramAPI = self.apiManager.paramGetAPIv6;
	if (paramAPI == nil) {
		return nil;
	}
	NSObject<NSSecureCoding, NSCopying> *value = nil;
	if (![paramAPI getCustomParameterValue:&value fromParameter:parameterID atTime:time]) {
		return nil;
	}
	return value;
}

- (BOOL)setCustomValue:(nonnull NSObject<NSSecureCoding, NSCopying> *)value
		   toParameter:(FxParameterId)parameterID
				atTime:(CMTime)time
{
	id<FxParameterSettingAPI_v5> paramAPI = self.apiManager.paramSetAPIv5;
	if (paramAPI == nil) {
		return NO;
	}
	return [paramAPI setCustomParameterValue:value toParameter:parameterID atTime:time];
}


#pragma mark Subclass hooks

/*! @abstract Returns the part number under the point, asking the parts last-added first. */
- (NSInteger)hitTestObjectPoint:(CGPoint)objectPoint canvasPoint:(CGPoint)canvasPoint atTime:(CMTime)time
{
	for (FxGripOSCPart *part in _parts.reverseObjectEnumerator) {
		if ([part hitTestObjectPoint:objectPoint canvasPoint:canvasPoint atTime:time]) {
			return part.partID;
		}
	}
	return 0;
}

/*! @abstract Routes the drag to the part whose partID equals activePart; returns YES to re-render. */
- (BOOL)dragActivePart:(NSInteger)activePart
		 toObjectPoint:(CGPoint)objectPoint
		   objectDelta:(CGPoint)objectDelta
			 modifiers:(FxModifierKeys)modifiers
				atTime:(CMTime)time
{
	for (FxGripOSCPart *part in _parts) {
		if (part.partID == activePart) {
			return [part dragToObjectPoint:objectPoint
							   objectDelta:objectDelta
								 modifiers:modifiers
									atTime:time];
		}
	}
	return NO;
}

/*! @abstract Draws the parts in order, marking the part whose partID equals activePart selected. */
- (void)drawOSC:(nonnull FxImageTile *)destinationImage
 commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
	 canvasSize:(CGSize)canvasSize
	 activePart:(NSInteger)activePart
		 atTime:(CMTime)time
{
	for (FxGripOSCPart *part in _parts) {
		[part drawSelected:(part.partID == activePart)
				canvasSize:canvasSize
			commandEncoder:commandEncoder
					atTime:time];
	}
}


#pragma mark FxOnScreenControl_v4 drawing

- (FxDrawingCoordinates)drawingCoordinates
{
	return kFxDrawingCoordinates_CANVAS;
}

/*! The FxGrip framework's shader library for the tile's device, cached per device. */
- (nullable id<MTLLibrary>)fxOSCLibraryForDevice:(nullable id<MTLDevice>)device
{
	return [FxGripMTLDeviceCache frameworkLibraryForDevice:device];
}

/*! The distinct shadow blur radii among the parts that cast a shadow, ascending. Each radius is
	one offscreen render and blur; parts that share a radius share the pass. */
+ (nonnull NSArray<NSNumber *> *)fxShadowBlurRadiiForParts:(nonnull NSArray<FxGripOSCPart *> *)parts
{
	NSMutableArray<NSNumber *> *radii = [NSMutableArray array];
	for (FxGripOSCPart *part in parts) {
		if (!part.castsShadow) {
			continue;
		}
		NSNumber *radius = @(part.shadowBlur);
		if (![radii containsObject:radius]) {
			[radii addObject:radius];
		}
	}
	[radii sortUsingSelector:@selector(compare:)];
	return radii;
}

/*!
	@method		drawOSCWithWidth:height:activePart:destinationImage:atTime:
	@abstract	Renders the control into the destination tile: the shadow phase, then the crisp foreground.
	@discussion	Introduced in FxGrip 0.1.0. Sets up the command queue, the FxGrip OSC pipeline, and the
				viewport, renders one offscreen shadow render and blur per distinct blur radius, then
				draws the crisp control on top through drawOSC:commandEncoder:canvasSize:activePart:atTime:. */
- (void)drawOSCWithWidth:(NSInteger)width
				  height:(NSInteger)height
			  activePart:(NSInteger)activePart
		destinationImage:(FxImageTile *)destinationImage
				  atTime:(CMTime)time
{
	FxGripMTLDeviceCache *deviceCache = FxGripMTLDeviceCache.deviceCache;
	id<MTLCommandQueue> commandQueue = [FxGripMTLDeviceCache commandQueueForImageTile:destinationImage
																			 pluginID:self.pluginUUID];
	if (commandQueue == nil) {
		NSLog(@"%s Error: no command queue for the destination image", __func__);
		return;
	}

	id<MTLDevice> device = destinationImage.device;
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	commandBuffer.label = @"FxGrip OSC Command Buffer";
	[commandBuffer enqueue];

	id<MTLTexture> outputTexture = [destinationImage metalTextureForDevice:device];
	FxRect pixelBounds = destinationImage.imagePixelBounds;
	CGSize canvasSize = CGSizeMake(pixelBounds.right - pixelBounds.left,
								   pixelBounds.top - pixelBounds.bottom);

	FxGripMTLDeviceCacheItem *deviceCacheItem = [deviceCache deviceWithRegistryID:destinationImage.deviceRegistryID
																	  pixelFormat:destinationImage.metalPixelFormat
																	  andPluginID:self.pluginUUID];
	id<MTLLibrary> library = [self fxOSCLibraryForDevice:device];
	id<MTLRenderPipelineState> flatPipeline =
		[deviceCacheItem pipelineStateWithLibrary:library
									 vertexShader:@"fxGripOSCVertexShader"
								   fragmentShader:@"fxGripOSCFragmentShader"
								   constantValues:nil
								specializedFormat:nil
										  options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeNone]];
	if (flatPipeline == nil) {
		NSLog(@"%s Error: no OSC pipeline state", __func__);
		[commandBuffer commit];
		[deviceCache returnCommandQueueToCache:commandQueue];
		return;
	}

	// The destination is the plug-in's IOSurface; the OSC occupies the lower canvas region. The
	// offscreen shadow textures are the canvas size exactly, so they use a zero-origin viewport.
	CGFloat ioSurfaceHeight = [destinationImage.ioSurface height];
	MTLViewport destViewport = {
		0, ioSurfaceHeight - canvasSize.height, canvasSize.width, canvasSize.height, -1.0, 1.0
	};
	MTLViewport offscreenViewport = { 0, 0, canvasSize.width, canvasSize.height, -1.0, 1.0 };

	_activeDeviceCacheItem = deviceCacheItem;
	_activeLibrary = library;
	_activeFlatPipelineState = flatPipeline;

	// Shadow phase: one offscreen render, blur, and composite per distinct blur radius. The crisp
	// foreground, drawn last with the overwriting flat pipeline, punches the shadow out from under
	// each shape.
	BOOL destCleared = NO;
	for (NSNumber *radius in [self.class fxShadowBlurRadiiForParts:_parts]) {
		BOOL rendered = [self fxRenderShadowGroupWithBlur:radius.doubleValue
												  device:device
										   commandBuffer:commandBuffer
										   outputTexture:outputTexture
											destViewport:destViewport
									   offscreenViewport:offscreenViewport
											  canvasSize:canvasSize
											   clearDest:!destCleared
												  atTime:time];
		destCleared = destCleared || rendered;
	}

	// Foreground phase: the crisp control on top of the shadows.
	MTLRenderPassDescriptor *foreground = [MTLRenderPassDescriptor renderPassDescriptor];
	foreground.colorAttachments[0].texture = outputTexture;
	foreground.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
	foreground.colorAttachments[0].loadAction = destCleared ? MTLLoadActionLoad : MTLLoadActionClear;
	id<MTLRenderCommandEncoder> foregroundEncoder = [commandBuffer renderCommandEncoderWithDescriptor:foreground];
	[foregroundEncoder setRenderPipelineState:flatPipeline];
	[foregroundEncoder setViewport:destViewport];
	_activeViewport = destViewport;
	_fxShadowPass = NO;
	[self drawOSC:destinationImage
	commandEncoder:foregroundEncoder
		canvasSize:canvasSize
		activePart:activePart
			atTime:time];
	[foregroundEncoder endEncoding];

	_activeDeviceCacheItem = nil;
	_activeLibrary = nil;
	_activeFlatPipelineState = nil;

	[commandBuffer commit];
	[commandBuffer waitUntilScheduled];
	[deviceCache returnCommandQueueToCache:commandQueue];
}

/*! Renders every casting part's shadow at one blur radius into an offscreen texture, blurs it, and
	composites it beneath the control. Returns YES when it drew into the destination. */
- (BOOL)fxRenderShadowGroupWithBlur:(double)blurRadius
							 device:(id<MTLDevice>)device
					  commandBuffer:(id<MTLCommandBuffer>)commandBuffer
					  outputTexture:(id<MTLTexture>)outputTexture
					   destViewport:(MTLViewport)destViewport
				  offscreenViewport:(MTLViewport)offscreenViewport
						 canvasSize:(CGSize)canvasSize
						  clearDest:(BOOL)clearDest
							 atTime:(CMTime)time
{
	id<MTLTexture> shadowTexture = [self fxOffscreenTextureForDevice:device
															   size:canvasSize
														pixelFormat:outputTexture.pixelFormat];
	id<MTLRenderPipelineState> compositePipeline = [self fxTexturedPipelineWithBlendMode:FxGripBlendModeStraightOver];
	if (shadowTexture == nil || compositePipeline == nil) {
		return NO;
	}

	// 1. Each part's shadow silhouette, offset and in its shadow color, into the offscreen texture.
	MTLRenderPassDescriptor *shadowPass = [MTLRenderPassDescriptor renderPassDescriptor];
	shadowPass.colorAttachments[0].texture = shadowTexture;
	shadowPass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
	shadowPass.colorAttachments[0].loadAction = MTLLoadActionClear;
	shadowPass.colorAttachments[0].storeAction = MTLStoreActionStore;
	id<MTLRenderCommandEncoder> shadowEncoder = [commandBuffer renderCommandEncoderWithDescriptor:shadowPass];
	[shadowEncoder setRenderPipelineState:_activeFlatPipelineState];
	[shadowEncoder setViewport:offscreenViewport];
	_activeViewport = offscreenViewport;
	_fxShadowPass = YES;
	for (FxGripOSCPart *part in _parts) {
		if (!part.castsShadow || part.shadowBlur != blurRadius) {
			continue;
		}
		_fxShadowColor = part.shadowColor;
		_fxShadowOffset = (vector_float2){ (float)part.shadowDistance, (float)part.shadowDistance };
		[part drawSelected:NO canvasSize:canvasSize commandEncoder:shadowEncoder atTime:time];
	}
	_fxShadowPass = NO;
	[shadowEncoder endEncoding];

	// 2. Blur the silhouette into a second offscreen texture.
	if (blurRadius > 0.0) {
		id<MTLTexture> blurred = [self fxOffscreenTextureForDevice:device
															 size:canvasSize
													  pixelFormat:outputTexture.pixelFormat];
		if (blurred != nil) {
			MPSImageGaussianBlur *blur = NARC_AUTORELEASE([[MPSImageGaussianBlur alloc] initWithDevice:device
																								   sigma:(float)blurRadius]);
			blur.edgeMode = MPSImageEdgeModeClamp;
			[blur encodeToCommandBuffer:commandBuffer sourceTexture:shadowTexture destinationTexture:blurred];
			shadowTexture = blurred;
		}
	}

	// 3. Composite the shadow beneath the control, blending over what is already there.
	MTLRenderPassDescriptor *composite = [MTLRenderPassDescriptor renderPassDescriptor];
	composite.colorAttachments[0].texture = outputTexture;
	composite.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
	composite.colorAttachments[0].loadAction = clearDest ? MTLLoadActionClear : MTLLoadActionLoad;
	id<MTLRenderCommandEncoder> compositeEncoder = [commandBuffer renderCommandEncoderWithDescriptor:composite];
	[compositeEncoder setRenderPipelineState:compositePipeline];
	[compositeEncoder setViewport:destViewport];
	[self fxEncodeFullCanvasTexture:shadowTexture canvasSize:canvasSize commandEncoder:compositeEncoder];
	[compositeEncoder endEncoding];
	return YES;
}

/*! An offscreen render-target texture the size of the canvas. */
- (nullable id<MTLTexture>)fxOffscreenTextureForDevice:(id<MTLDevice>)device
												  size:(CGSize)size
										   pixelFormat:(MTLPixelFormat)pixelFormat
{
	NSUInteger width = (NSUInteger)MAX(1.0, size.width), height = (NSUInteger)MAX(1.0, size.height);
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pixelFormat
																						  width:width
																						 height:height
																					  mipmapped:NO];
	descriptor.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
	descriptor.storageMode = MTLStorageModePrivate;
	return [device newTextureWithDescriptor:descriptor];
}

/*! The stroke pipeline of the active render pass. A shadow silhouette keeps its color and collects the
	greatest alpha; the control itself blends over what is below it. */
- (nullable id<MTLRenderPipelineState>)fxStrokePipeline
{
	FxGripBlendMode blendMode = _fxShadowPass ? FxGripBlendModeMaximum : FxGripBlendModePremultipliedOver;
	return [_activeDeviceCacheItem pipelineStateWithLibrary:_activeLibrary
											   vertexShader:@"fxGripOSCStrokeVertexShader"
											 fragmentShader:@"fxGripOSCStrokeFragmentShader"
											 constantValues:nil
										  specializedFormat:nil
													options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:blendMode]];
}

/*! The textured pipeline of the active render pass with a blend mode. */
- (nullable id<MTLRenderPipelineState>)fxTexturedPipelineWithBlendMode:(FxGripBlendMode)blendMode
{
	return [_activeDeviceCacheItem pipelineStateWithLibrary:_activeLibrary
											   vertexShader:@"fxGripOSCTexturedVertexShader"
											 fragmentShader:@"fxGripOSCTexturedFragmentShader"
											 constantValues:nil
										  specializedFormat:nil
													options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:blendMode]];
}

/*! Draws a texture across the whole canvas, upright, for the shadow composite. */
- (void)fxEncodeFullCanvasTexture:(id<MTLTexture>)texture
					   canvasSize:(CGSize)canvasSize
				   commandEncoder:(id<MTLRenderCommandEncoder>)commandEncoder
{
	CGPoint corners[4] = {
		CGPointMake(canvasSize.width, 0.0),
		CGPointMake(0.0, 0.0),
		CGPointMake(canvasSize.width, canvasSize.height),
		CGPointMake(0.0, canvasSize.height),
	};
	// The texture is a render target drawn through FxGripOSCMetalPointFromCanvasPoint, so canvas
	// row 0 is already texture row 0. This differs from the bitmap convention of encodeTexturedQuadLL:.
	vector_float2 texCoords[4] = { { 1.0, 0.0 }, { 0.0, 0.0 }, { 1.0, 1.0 }, { 0.0, 1.0 } };
	FxGripOSCTexturedVertex vertices[4];
	for (NSUInteger index = 0; index < 4; index++) {
		CGPoint metalPoint = FxGripOSCMetalPointFromCanvasPoint(corners[index], canvasSize);
		vertices[index].position = (vector_float2){ (float)metalPoint.x, (float)metalPoint.y };
		vertices[index].texCoord = texCoords[index];
	}
	simd_uint2 viewportSize = { (unsigned int)canvasSize.width, (unsigned int)canvasSize.height };
	simd_float4 tint = { 1.0, 1.0, 1.0, 1.0 };
	[commandEncoder setVertexBytes:vertices length:sizeof(vertices) atIndex:FxGripOSCVertexInputIndexVertices];
	[commandEncoder setVertexBytes:&viewportSize length:sizeof(viewportSize) atIndex:FxGripOSCVertexInputIndexViewportSize];
	[commandEncoder setFragmentTexture:texture atIndex:FxGripOSCFragmentTextureIndexColor];
	[commandEncoder setFragmentBytes:&tint length:sizeof(tint) atIndex:FxGripOSCFragmentInputIndexColor];
	[commandEncoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
}


#pragma mark Draw kit

- (void)encodeVertices:(nonnull const FxGripOSCVertex *)vertices
				 count:(NSUInteger)count
			 primitive:(MTLPrimitiveType)primitive
				 color:(simd_float4)color
			canvasSize:(CGSize)canvasSize
		commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (count == 0) {
		return;
	}
	simd_uint2 viewportSize = { (unsigned int)canvasSize.width, (unsigned int)canvasSize.height };
	[commandEncoder setVertexBytes:vertices
							length:count * sizeof(FxGripOSCVertex)
						   atIndex:FxGripOSCVertexInputIndexVertices];
	[commandEncoder setVertexBytes:&viewportSize
							length:sizeof(viewportSize)
						   atIndex:FxGripOSCVertexInputIndexViewportSize];
	[commandEncoder setFragmentBytes:&color
							  length:sizeof(color)
							 atIndex:FxGripOSCFragmentInputIndexColor];
	[commandEncoder drawPrimitives:primitive vertexStart:0 vertexCount:count];
}

/*! Encodes flat geometry as the crisp foreground, or, in the shadow pass, offset by
	_fxShadowOffset in _fxShadowColor. Mutates vertices in the shadow pass; the caller frees them. */
- (void)fxEncodeVertices:(nonnull FxGripOSCVertex *)vertices
				   count:(NSUInteger)count
			   primitive:(MTLPrimitiveType)primitive
		 foregroundColor:(simd_float4)color
			  canvasSize:(CGSize)canvasSize
		  commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (_fxShadowPass) {
		for (NSUInteger index = 0; index < count; index++) {
			vertices[index].position += _fxShadowOffset;
		}
	}
	[self encodeVertices:vertices
				   count:count
			   primitive:primitive
				   color:(_fxShadowPass ? _fxShadowColor : color)
			  canvasSize:canvasSize
		  commandEncoder:commandEncoder];
}

- (void)strokeCanvasPoints:(nonnull const CGPoint *)canvasPoints
					 count:(NSUInteger)count
					closed:(BOOL)closed
					 color:(simd_float4)color
				withShadow:(BOOL)withShadow
				canvasSize:(CGSize)canvasSize
			commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (count < 2) {
		return;
	}
	// A stroke that opts out of a shadow contributes nothing to the shadow pass.
	if (_fxShadowPass && !withShadow) {
		return;
	}
	NSUInteger vertexCount = count + (closed ? 1 : 0);
	FxGripOSCVertex *vertices = malloc(vertexCount * sizeof(FxGripOSCVertex));
	if (vertices == NULL) {
		return;
	}
	for (NSUInteger index = 0; index < count; index++) {
		CGPoint metalPoint = FxGripOSCMetalPointFromCanvasPoint(canvasPoints[index], canvasSize);
		vertices[index].position = (vector_float2){ (float)metalPoint.x, (float)metalPoint.y };
	}
	if (closed) {
		vertices[count] = vertices[0];
	}
	[self fxEncodeVertices:vertices
					 count:vertexCount
				 primitive:MTLPrimitiveTypeLineStrip
		   foregroundColor:color
				canvasSize:canvasSize
			commandEncoder:commandEncoder];
	free(vertices);
}

- (void)strokeCanvasPoints:(nonnull const CGPoint *)canvasPoints
					 count:(NSUInteger)count
					closed:(BOOL)closed
					 width:(double)width
					  dash:(nullable NSArray<NSNumber *> *)dash
					 color:(simd_float4)color
				withShadow:(BOOL)withShadow
				canvasSize:(CGSize)canvasSize
			commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (!(width > 0.0) && dash == nil) {
		[self strokeCanvasPoints:canvasPoints
						   count:count
						  closed:closed
						   color:color
					  withShadow:withShadow
					  canvasSize:canvasSize
				  commandEncoder:commandEncoder];
		return;
	}
	if (count < 2 || (_fxShadowPass && !withShadow)) {
		return;
	}
	id<MTLRenderPipelineState> pipeline = [self fxStrokePipeline];
	if (pipeline == nil) {
		return;
	}
	double scale = self.apiManager.onScreenControlAPIv4.backingScaleFactor;
	if (!(scale > 0.0)) {
		scale = 1.0;
	}
	double pixelWidth = width > 0.0 ? width * scale : 1.0;
	NSData *segments = FxGripOSCStrokeSegments(canvasPoints, count, closed, pixelWidth, dash, scale, canvasSize,
											   _fxShadowPass ? _fxShadowOffset : (vector_float2){ 0.0, 0.0 });
	if (segments.length == 0) {
		return;
	}
	// The values Metal copies into the command stream are limited to 4 KB.
	id<MTLBuffer> buffer = [commandEncoder.device newBufferWithBytes:segments.bytes
															  length:segments.length
															 options:MTLResourceStorageModeShared];
	if (buffer == nil) {
		return;
	}
	simd_uint2 viewportSize = { (unsigned int)canvasSize.width, (unsigned int)canvasSize.height };
	FxGripOSCStrokeUniforms uniforms = {
		.viewportCenter = {
			(float)(_activeViewport.originX + _activeViewport.width / 2.0),
			(float)(_activeViewport.originY + _activeViewport.height / 2.0),
		},
		.halfWidth = (float)(pixelWidth / 2.0),
		.premultiply = _fxShadowPass ? 0.0f : 1.0f,
	};
	simd_float4 strokeColor = _fxShadowPass ? _fxShadowColor : color;
	[commandEncoder setRenderPipelineState:pipeline];
	[commandEncoder setVertexBuffer:buffer offset:0 atIndex:FxGripOSCVertexInputIndexVertices];
	[commandEncoder setVertexBytes:&viewportSize length:sizeof(viewportSize) atIndex:FxGripOSCVertexInputIndexViewportSize];
	[commandEncoder setVertexBytes:&uniforms length:sizeof(uniforms) atIndex:FxGripOSCVertexInputIndexStroke];
	[commandEncoder setFragmentBuffer:buffer offset:0 atIndex:FxGripOSCFragmentInputIndexSegments];
	[commandEncoder setFragmentBytes:&strokeColor length:sizeof(strokeColor) atIndex:FxGripOSCFragmentInputIndexColor];
	[commandEncoder setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:FxGripOSCFragmentInputIndexStroke];
	[commandEncoder drawPrimitives:MTLPrimitiveTypeTriangleStrip
					   vertexStart:0
					   vertexCount:4
					 instanceCount:segments.length / sizeof(FxGripOSCStrokeSegment)];
	NARC_RELEASE(buffer);
	[commandEncoder setRenderPipelineState:_activeFlatPipelineState];
}

- (void)fillCanvasQuadLL:(CGPoint)lowerLeft
					  lr:(CGPoint)lowerRight
					  ur:(CGPoint)upperRight
					  ul:(CGPoint)upperLeft
				   color:(simd_float4)color
			  canvasSize:(CGSize)canvasSize
		  commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	CGPoint corners[4] = { lowerRight, lowerLeft, upperRight, upperLeft };
	FxGripOSCVertex vertices[4];
	for (NSUInteger index = 0; index < 4; index++) {
		CGPoint metalPoint = FxGripOSCMetalPointFromCanvasPoint(corners[index], canvasSize);
		vertices[index].position = (vector_float2){ (float)metalPoint.x, (float)metalPoint.y };
	}
	[self fxEncodeVertices:vertices
					 count:4
				 primitive:MTLPrimitiveTypeTriangleStrip
		   foregroundColor:color
				canvasSize:canvasSize
			commandEncoder:commandEncoder];
}

- (void)fillCanvasFanAroundCenter:(CGPoint)center
						rimPoints:(nonnull const CGPoint *)rimPoints
							count:(NSUInteger)count
							color:(simd_float4)color
					   canvasSize:(CGSize)canvasSize
				   commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (count < 2) {
		return;
	}
	FxGripOSCVertex *vertices = malloc(3 * count * sizeof(FxGripOSCVertex));
	if (vertices == NULL) {
		return;
	}
	CGPoint metalCenter = FxGripOSCMetalPointFromCanvasPoint(center, canvasSize);
	for (NSUInteger index = 0; index < count; index++) {
		CGPoint rim = FxGripOSCMetalPointFromCanvasPoint(rimPoints[index], canvasSize);
		CGPoint next = FxGripOSCMetalPointFromCanvasPoint(rimPoints[(index + 1) % count], canvasSize);
		vertices[index * 3 + 0].position = (vector_float2){ (float)metalCenter.x, (float)metalCenter.y };
		vertices[index * 3 + 1].position = (vector_float2){ (float)rim.x, (float)rim.y };
		vertices[index * 3 + 2].position = (vector_float2){ (float)next.x, (float)next.y };
	}
	[self fxEncodeVertices:vertices
					 count:3 * count
				 primitive:MTLPrimitiveTypeTriangle
		   foregroundColor:color
				canvasSize:canvasSize
			commandEncoder:commandEncoder];
	free(vertices);
}

- (void)encodeTexturedQuadLL:(CGPoint)lowerLeft
						  lr:(CGPoint)lowerRight
						  ur:(CGPoint)upperRight
						  ul:(CGPoint)upperLeft
					 texture:(nonnull id<MTLTexture>)texture
					   color:(simd_float4)color
				  canvasSize:(CGSize)canvasSize
			  commandEncoder:(nonnull id<MTLRenderCommandEncoder>)commandEncoder
{
	if (texture == nil) {
		return;
	}
	id<MTLRenderPipelineState> texturedPipeline = [self fxTexturedPipelineWithBlendMode:FxGripBlendModeNone];
	if (texturedPipeline == nil) {
		return;
	}

	// Triangle-strip order LR, LL, UR, UL, matching fillCanvasQuadLL:. The texture's
	// top-left (v = 0) maps to the upper corners.
	CGPoint corners[4]			= { lowerRight, lowerLeft, upperRight, upperLeft };
	vector_float2 texCoords[4]	= { { 1.0, 1.0 }, { 0.0, 1.0 }, { 1.0, 0.0 }, { 0.0, 0.0 } };
	// In the shadow pass the texture becomes a silhouette: offset, tinted the shadow color.
	vector_float2 offset = _fxShadowPass ? _fxShadowOffset : (vector_float2){ 0.0, 0.0 };
	FxGripOSCTexturedVertex vertices[4];
	for (NSUInteger index = 0; index < 4; index++) {
		CGPoint metalPoint = FxGripOSCMetalPointFromCanvasPoint(corners[index], canvasSize);
		vertices[index].position = (vector_float2){ (float)metalPoint.x, (float)metalPoint.y } + offset;
		vertices[index].texCoord = texCoords[index];
	}
	simd_float4 tint = _fxShadowPass ? _fxShadowColor : color;

	simd_uint2 viewportSize = { (unsigned int)canvasSize.width, (unsigned int)canvasSize.height };
	[commandEncoder setRenderPipelineState:texturedPipeline];
	[commandEncoder setVertexBytes:vertices
							length:sizeof(vertices)
						   atIndex:FxGripOSCVertexInputIndexVertices];
	[commandEncoder setVertexBytes:&viewportSize
							length:sizeof(viewportSize)
						   atIndex:FxGripOSCVertexInputIndexViewportSize];
	[commandEncoder setFragmentTexture:texture atIndex:FxGripOSCFragmentTextureIndexColor];
	[commandEncoder setFragmentBytes:&tint
							  length:sizeof(tint)
							 atIndex:FxGripOSCFragmentInputIndexColor];
	[commandEncoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];

	// Restore the flat pipeline so later parts (and later draws by this part) keep working.
	if (_activeFlatPipelineState != nil) {
		[commandEncoder setRenderPipelineState:_activeFlatPipelineState];
	}
}

- (nullable id<MTLTexture>)textureForText:(nonnull NSString *)text
								 fontSize:(CGFloat)fontSize
									color:(simd_float4)color
								   device:(nonnull id<MTLDevice>)device
{
	NSAttributedString *styled = [FxGripTextImage attributedStringWithText:text
																  fontName:@"Helvetica"
																  fontSize:fontSize
																	 color:(FxGripColor){ color.x, color.y, color.z, color.w }
																tightLines:NO];
	return [FxGripTextImage textureForAttributedString:styled padding:4 options:FxGripTextImageTopFirst device:device];
}


#pragma mark FxOnScreenControl_v4 events

/*! @abstract Converts the mouse to object space and writes the part number under it to activePart. */
- (void)hitTestOSCAtMousePositionX:(double)mousePositionX
					mousePositionY:(double)mousePositionY
						activePart:(NSInteger *)activePart
							atTime:(CMTime)time
{
	CGPoint canvasPoint = CGPointMake(mousePositionX, mousePositionY);
	*activePart = [self hitTestObjectPoint:[self objectPointFromCanvasPoint:canvasPoint]
							   canvasPoint:canvasPoint
									atTime:time];
}

/*!
	@method		mouseDownAtPositionX:positionY:activePart:modifiers:forceUpdate:atTime:
	@abstract	Records the drag origin and forwards the click, or a synthesized double-click, to the active part.
	@discussion	Introduced in FxGrip 0.1.0. A second click on the same part within the system
				double-click interval and a small canvas-pixel radius is delivered as a double-click. */
- (void)mouseDownAtPositionX:(double)mousePositionX
				   positionY:(double)mousePositionY
				  activePart:(NSInteger)activePart
				   modifiers:(FxModifierKeys)modifiers
				 forceUpdate:(BOOL *)forceUpdate
					  atTime:(CMTime)time
{
	CGPoint canvasPoint = CGPointMake(mousePositionX, mousePositionY);
	CGPoint objectPoint = [self objectPointFromCanvasPoint:canvasPoint];
	[_lastPositionLock lock];
	_lastObjectPosition = objectPoint;
	_dragStartObjectPosition = objectPoint;
	_dragVirtualObjectPosition = objectPoint;
	_lastRawObjectPosition = objectPoint;
	[_lastPositionLock unlock];
	*forceUpdate = NO;

	if (activePart == 0) {
		_lastMouseDownPart = 0;
		return;
	}
	FxGripOSCPart *hitPart = nil;
	for (FxGripOSCPart *part in _parts) {
		if (part.partID == activePart) {
			hitPart = part;
			break;
		}
	}
	if (hitPart == nil) {
		_lastMouseDownPart = 0;
		return;
	}

	NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
	BOOL isDoubleClick = activePart == _lastMouseDownPart
		&& (now - _lastMouseDownWallTime) <= NSEvent.doubleClickInterval
		&& hypot(canvasPoint.x - _lastMouseDownCanvasPoint.x,
				 canvasPoint.y - _lastMouseDownCanvasPoint.y) <= kFxGripOSCDoubleClickSlop;
	if (isDoubleClick && [hitPart mouseDoubleClickAtObjectPoint:objectPoint
													canvasPoint:canvasPoint
													  modifiers:modifiers
														 atTime:time]) {
		*forceUpdate = YES;
		// Consume the click so a third click does not read as another double-click.
		_lastMouseDownWallTime = 0.0;
		_lastMouseDownPart = 0;
		return;
	}

	*forceUpdate = [hitPart mouseDownAtObjectPoint:objectPoint
									   canvasPoint:canvasPoint
										 modifiers:modifiers
											atTime:time];
	_lastMouseDownWallTime = now;
	_lastMouseDownCanvasPoint = canvasPoint;
	_lastMouseDownPart = activePart;
}

/*!
	@method		mouseDraggedAtPositionX:positionY:activePart:modifiers:forceUpdate:atTime:
	@abstract	Applies the Option fine-drag and Shift axis-constrain, then routes the drag delta to the active part.
	@discussion	Introduced in FxGrip 0.1.0. The scaled per-event travel accumulates, so toggling Option
				mid-drag never jumps the point. A part that claims Option or Shift for its own gesture
				keeps that modifier. */
- (void)mouseDraggedAtPositionX:(double)mousePositionX
					  positionY:(double)mousePositionY
					 activePart:(NSInteger)activePart
					  modifiers:(FxModifierKeys)modifiers
					forceUpdate:(BOOL *)forceUpdate
						 atTime:(CMTime)time
{
	CGPoint rawPoint = [self objectPointFromCanvasPoint:CGPointMake(mousePositionX, mousePositionY)];

	// Option is a fine (slow) drag, unless the active part claims Option for its own gesture.
	CGFloat scale = 1.0;
	if ([FxGripEventModifiers isFineDragForFxModifiers:modifiers]
		&& ![self activePartHandlesOptionDrag:activePart]) {
		scale = kFxGripOSCFineDragScale;
	}

	[_lastPositionLock lock];
	// Accumulate the scaled per-event travel, so toggling Option mid-drag never jumps the point.
	_dragVirtualObjectPosition.x += (rawPoint.x - _lastRawObjectPosition.x) * scale;
	_dragVirtualObjectPosition.y += (rawPoint.y - _lastRawObjectPosition.y) * scale;
	_lastRawObjectPosition = rawPoint;
	CGPoint effectivePoint = _dragVirtualObjectPosition;

	// Shift constrains the drag to horizontal or vertical from the click, whichever moved farther,
	// unless the active part claims Shift for its own gesture. Both constrain and fine-drag are
	// applied here in the base, so every part inherits them.
	if ([FxGripEventModifiers isConstrainForFxModifiers:modifiers]
		&& ![self activePartHandlesConstrainDrag:activePart]) {
		if (fabs(effectivePoint.x - _dragStartObjectPosition.x) >= fabs(effectivePoint.y - _dragStartObjectPosition.y)) {
			effectivePoint.y = _dragStartObjectPosition.y;
		} else {
			effectivePoint.x = _dragStartObjectPosition.x;
		}
	}
	CGPoint delta = CGPointMake(effectivePoint.x - _lastObjectPosition.x,
								effectivePoint.y - _lastObjectPosition.y);
	_lastObjectPosition = effectivePoint;
	[_lastPositionLock unlock];

	*forceUpdate = [self dragActivePart:activePart
						  toObjectPoint:effectivePoint
							objectDelta:delta
							  modifiers:modifiers
								 atTime:time];
}

/*! YES when the active part reads Option itself while dragging, so the base leaves Option to it. */
- (BOOL)activePartHandlesOptionDrag:(NSInteger)activePart
{
	if (activePart == 0) {
		return NO;
	}
	for (FxGripOSCPart *part in _parts) {
		if (part.partID == activePart) {
			return [part handlesOptionDrag];
		}
	}
	return NO;
}

/*! YES when the active part reads Shift itself while dragging, so the base leaves Shift to it. */
- (BOOL)activePartHandlesConstrainDrag:(NSInteger)activePart
{
	if (activePart == 0) {
		return NO;
	}
	for (FxGripOSCPart *part in _parts) {
		if (part.partID == activePart) {
			return [part handlesConstrainDrag];
		}
	}
	return NO;
}

/*! @abstract Repeats the final drag delta, then clears the tracked position to end the drag. */
- (void)mouseUpAtPositionX:(double)mousePositionX
				 positionY:(double)mousePositionY
				activePart:(NSInteger)activePart
				 modifiers:(FxModifierKeys)modifiers
			   forceUpdate:(BOOL *)forceUpdate
					atTime:(CMTime)time
{
	[self mouseDraggedAtPositionX:mousePositionX
						positionY:mousePositionY
					   activePart:activePart
						modifiers:modifiers
					  forceUpdate:forceUpdate
						   atTime:time];
	[_lastPositionLock lock];
	_lastObjectPosition = CGPointMake(-1.0, -1.0);
	[_lastPositionLock unlock];
}

/*! @abstract Forwards the key press to every part, since a key event carries no active part. */
- (void)keyDownAtPositionX:(double)mousePositionX
				 positionY:(double)mousePositionY
				keyPressed:(unsigned short)asciiKey
				 modifiers:(FxModifierKeys)modifiers
			   forceUpdate:(BOOL *)forceUpdate
				 didHandle:(BOOL *)didHandle
					atTime:(CMTime)time
{
	// The active part is not passed with a key event; a part acts on the vertex it selected
	// on the last click, so the key routes to every part.
	BOOL handled = NO;
	for (FxGripOSCPart *part in _parts) {
		handled |= [part keyDownWithKey:asciiKey modifiers:modifiers atTime:time];
	}
	*didHandle = handled;
	*forceUpdate = handled;
}

- (void)keyUpAtPositionX:(double)mousePositionX
			   positionY:(double)mousePositionY
			  keyPressed:(unsigned short)asciiKey
			   modifiers:(FxModifierKeys)modifiers
			 forceUpdate:(BOOL *)forceUpdate
			   didHandle:(BOOL *)didHandle
				  atTime:(CMTime)time
{
	*didHandle = NO;
}

#pragma mark Cursor

// Applies the hovered part's cursor through the host OSC API, or the arrow when no part (or
// a part with no cursor) is under the pointer.
- (void)applyCursorForActivePart:(NSInteger)activePart
{
	id<FxOnScreenControlAPI_v4> oscAPI = self.apiManager.onScreenControlAPIv4;
	if (oscAPI == nil) {
		return;
	}
	NSCursor *cursor = nil;
	if (activePart != 0) {
		for (FxGripOSCPart *part in self.parts) {
			if (part.partID == activePart) {
				cursor = part.cursor;
				break;
			}
		}
	}
	[oscAPI setCursor:cursor ?: NSCursor.arrowCursor];
}

/*! @abstract Applies the hovered part's cursor. */
- (void)mouseMovedAtPositionX:(double)mousePositionX
					positionY:(double)mousePositionY
				   activePart:(NSInteger)activePart
					modifiers:(FxModifierKeys)modifiers
				  forceUpdate:(BOOL *)forceUpdate
					   atTime:(CMTime)time
{
	[self applyCursorForActivePart:activePart];
	*forceUpdate = NO;
}

- (void)mouseEnteredAtPositionX:(double)mousePositionX
					  positionY:(double)mousePositionY
					  modifiers:(FxModifierKeys)modifiers
					forceUpdate:(BOOL *)forceUpdate
						 atTime:(CMTime)time
{
	*forceUpdate = NO;
}

- (void)mouseExitedAtPositionX:(double)mousePositionX
					 positionY:(double)mousePositionY
					 modifiers:(FxModifierKeys)modifiers
				   forceUpdate:(BOOL *)forceUpdate
						atTime:(CMTime)time
{
	// Leaving the control restores the arrow.
	[self applyCursorForActivePart:0];
	*forceUpdate = NO;
}

@end
