/*!
	@file       FxGripMTLPipelineOptions.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMTLPipelineOptions
	@abstract   The depth format and blending of a cached render pipeline state.
	@discussion Introduced in FxGrip 0.1.0. FxGripMTLDeviceCacheItem builds and caches one pipeline
	            state for each function pair and set of options.
*/

#ifndef FxGripMTLPipelineOptions_h
#define FxGripMTLPipelineOptions_h

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	@enum       FxGripBlendMode
	@abstract   How a fragment combines with the color already in the render target.
	@discussion Introduced in FxGrip 0.1.0.
*/
typedef NS_ENUM(NSUInteger, FxGripBlendMode) {
	/*! The fragment replaces the target. */
	FxGripBlendModeNone = 0,
	/*! Source-over for a fragment whose color is multiplied by its alpha, the form FxPlug images use. */
	FxGripBlendModePremultipliedOver,
	/*! Source-over for a fragment whose color is not multiplied by its alpha. The target stays premultiplied. */
	FxGripBlendModeStraightOver,
	/*! Adds a premultiplied fragment's color to the target. The alpha combines as in source-over, so it stays within 1. */
	FxGripBlendModeAdd,
	/*! Keeps the greater of the fragment and the target in each component, for a silhouette that several draws build up. */
	FxGripBlendModeMaximum,
};

/*!
	@class      FxGripMTLPipelineOptions
	@abstract   The depth format and blending of a cached render pipeline state.
	@discussion Introduced in FxGrip 0.1.0. A new object holds the defaults, a Depth32Float
				attachment and no blending, which are also what the FxGripMTLDeviceCacheItem methods
				without an options argument use. The depth format must match the render pass: a pass with
				no depth attachment takes MTLPixelFormatInvalid. The cache reads the options during
				the call and keeps no reference to them.
*/
@interface FxGripMTLPipelineOptions : NSObject <NSCopying>

/*! The pixel format of the pass's depth attachment; MTLPixelFormatInvalid for a pass with none. The default is MTLPixelFormatDepth32Float. */
@property (nonatomic) MTLPixelFormat depthPixelFormat;

/*! How a fragment combines with the first color attachment. The default is FxGripBlendModeNone. */
@property (nonatomic) FxGripBlendMode blendMode;

/*!
	@method     optionsWithDepthPixelFormat:blendMode:
	@abstract   Options with a depth format and a blend mode.
*/
+ (instancetype)optionsWithDepthPixelFormat:(MTLPixelFormat)depthPixelFormat blendMode:(FxGripBlendMode)blendMode;

/*!
	@method     flatOptionsWithBlendMode:
	@abstract   Options for a pass with no depth attachment, such as one that draws over a finished picture.
*/
+ (instancetype)flatOptionsWithBlendMode:(FxGripBlendMode)blendMode;

/*!
	@method     applyToDescriptor:
	@abstract   Sets the depth format of a pipeline descriptor and the blending of its first color attachment.
	@discussion Introduced in FxGrip 0.1.0. A plug-in that builds its own pipeline state calls this to
				share the blend modes. The color attachment's pixel format stays as it is.
*/
- (void)applyToDescriptor:(MTLRenderPipelineDescriptor *)descriptor;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripMTLPipelineOptions_h */
