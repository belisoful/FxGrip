/*!
	@file       FxGripMTLPipelineOptions.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMTLPipelineOptions
	@abstract   Implements the depth format and blending of a cached render pipeline state.
	@discussion Introduced in FxGrip 0.1.0. Each blend mode maps to one set of Metal blend factors.
*/

#import "FxGripMTLPipelineOptions.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	The depth format and blending of a cached render pipeline state.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripMTLPipelineOptions

+ (instancetype)optionsWithDepthPixelFormat:(MTLPixelFormat)depthPixelFormat blendMode:(FxGripBlendMode)blendMode
{
	FxGripMTLPipelineOptions *options = NARC_AUTORELEASE([[self alloc] init]);
	options.depthPixelFormat = depthPixelFormat;
	options.blendMode = blendMode;
	return options;
}

+ (instancetype)flatOptionsWithBlendMode:(FxGripBlendMode)blendMode
{
	return [self optionsWithDepthPixelFormat:MTLPixelFormatInvalid blendMode:blendMode];
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_depthPixelFormat = MTLPixelFormatDepth32Float;
		_blendMode = FxGripBlendModeNone;
	}
	return self;
}

- (id)copyWithZone:(NSZone *)zone
{
	FxGripMTLPipelineOptions *copy = [[self.class allocWithZone:zone] init];
	copy.depthPixelFormat = self.depthPixelFormat;
	copy.blendMode = self.blendMode;
	return copy;
}

- (BOOL)isEqual:(id)object
{
	if (![object isKindOfClass:FxGripMTLPipelineOptions.class]) {
		return NO;
	}
	FxGripMTLPipelineOptions *other = object;
	return other.depthPixelFormat == self.depthPixelFormat && other.blendMode == self.blendMode;
}

- (NSUInteger)hash
{
	return self.depthPixelFormat * 31 + self.blendMode;
}

- (void)applyToDescriptor:(MTLRenderPipelineDescriptor *)descriptor
{
	descriptor.depthAttachmentPixelFormat = self.depthPixelFormat;

	MTLRenderPipelineColorAttachmentDescriptor *attachment = descriptor.colorAttachments[0];
	attachment.blendingEnabled = self.blendMode != FxGripBlendModeNone;
	MTLBlendOperation operation = self.blendMode == FxGripBlendModeMaximum ? MTLBlendOperationMax : MTLBlendOperationAdd;
	attachment.rgbBlendOperation = operation;
	attachment.alphaBlendOperation = operation;
	attachment.sourceAlphaBlendFactor = MTLBlendFactorOne;
	attachment.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
	attachment.sourceRGBBlendFactor = self.blendMode == FxGripBlendModeStraightOver ? MTLBlendFactorSourceAlpha : MTLBlendFactorOne;
	attachment.destinationRGBBlendFactor = self.blendMode == FxGripBlendModeAdd ? MTLBlendFactorOne : MTLBlendFactorOneMinusSourceAlpha;
}

@end
