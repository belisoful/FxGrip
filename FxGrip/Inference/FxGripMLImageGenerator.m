/*!
	@file       FxGripMLImageGenerator.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripMLImageGenerator
	@abstract   Implements the generator template whose model produces each frame's image from no source.
	@discussion Introduced in FxGrip 0.1.0. The generator geometry reports the full output bounds as
	            the destination rect and an empty source tile rect. renderMLFromSourceTile: runs the
	            cache and the backend over the generator inputs. A not-ready backend draws the
	            placeholder.
*/

#import "FxGripMLImageGenerator.h"
#import "FxTileImage+FxGrip.h"
#import "FxGripMLImageEffectInternal.h"
#import "FxGripInferenceRequest.h"
#import "FxGripInferenceResult.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	The generator template whose model produces each frame's image from no source.
	@discussion	Introduced in FxGrip 0.1.0. The generator supplies its request inputs through
				generatorInputsAtTime: and inherits the per-frame cache.
*/
@implementation FxGripMLImageGenerator

#pragma mark Generator geometry

/*! The destination rect is the output's full pixel bounds. */
- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(nonnull FxImageTile *)destinationImage
				 pluginCoder:(NSCoder * _Nonnull)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)outError
{
	*destinationImageRect = destinationImage.imagePixelBounds;
	return YES;
}

/*! There is no source, so the source tile rect is empty. */
- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder * _Nonnull)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)outError
{
	*sourceTileRect = kFxRect_Empty;
	return YES;
}

/*! Encodes the generator inputs beside the inherited inference parameters. */
- (BOOL)pluginCoder:(NSCoder * _Nonnull)coder
			 atTime:(CMTime)renderTime
			quality:(FxQuality)qualityLevel
			  error:(NSError * _Nullable *)outError
{
	FxGripMLEncodeDictionary(coder, [self generatorInputsAtTime:renderTime], kFxGripMLGeneratorInputsCoderKey);
	return [super pluginCoder:coder atTime:renderTime quality:qualityLevel error:outError];
}

#pragma mark Declarations

- (NSDictionary<NSString *, id> *)generatorInputsAtTime:(CMTime)time
{
	return @{};
}

- (BOOL)writePlaceholderToDestinationTile:(nullable FxImageTile *)destinationTile
								   atTime:(CMTime)time
									error:(NSError * _Nullable *)outError
{
	return YES;
}

#pragma mark Render

- (NSDictionary<NSString *, id> *)fxg_renderGeneratorInputsAtTime:(CMTime)time
{
	return self.fxg_renderContext.generatorInputs ?: [self generatorInputsAtTime:time] ?: @{};
}

/*! The inherited signature with the generator inputs, because the output depends on them. No inputs add
	nothing, so a cache saved without any stays valid. */
- (NSString *)cacheSignatureForParametersAtTime:(CMTime)time
{
	NSString *inherited = [super cacheSignatureForParametersAtTime:time];
	NSDictionary<NSString *, id> *inputs = [self fxg_renderGeneratorInputsAtTime:time];
	if (inputs.count == 0) {
		return inherited;
	}
	NSMutableString *signature = [NSMutableString stringWithFormat:@"%@|", inherited];
	FxGripMLAppendSignature(signature, inputs);
	return signature;
}

/*! The effect's orchestration without a source: cache, then the backend over the generator
	inputs, then the output write; the placeholder covers not-ready and nothing else. */
- (BOOL)renderMLFromSourceTile:(nullable FxImageTile *)sourceTile
			 toDestinationTile:(nullable FxImageTile *)destinationTile
						atTime:(CMTime)time
						 error:(NSError * _Nullable *)outError
{
	self.fxg_renderContext.sourceTile = nil;
	NSInteger frameIndex = 0;
	if (self.cacheEnabled) {
		frameIndex = [self cacheFrameIndexForTime:time];
		[self invalidateCacheIfSignatureChanged:[self cacheSignatureForParametersAtTime:time]];
		id<MTLDevice> device = [self renderDeviceForTile:destinationTile imageInput:nil];
		id cached = [self cachedOutputForFrameIndex:frameIndex device:device];
		if (cached != nil) {
			return [self writeImageOutput:cached toDestinationTile:destinationTile atTime:time error:outError];
		}
	}

	if (!self.inferenceBackend.isReady) {
		return [self writePlaceholderToDestinationTile:destinationTile atTime:time error:outError];
	}

	FxGripInferenceRequest *request =
		[FxGripInferenceRequest requestWithInputs:[self fxg_renderGeneratorInputsAtTime:time]
									   parameters:[self fxg_renderParametersAtTime:time]
										   device:[self renderDeviceForTile:destinationTile imageInput:nil]
									   pixelScale:destinationTile != nil ? destinationTile.pixelScale : (simd_float2){ 1.0f, 1.0f }];
	FxGripInferenceResult *result = [self.inferenceBackend runInferenceForRequest:request error:outError];
	if (result == nil) {
		return NO;
	}
	id output = [result outputForKey:self.outputImageName];
	if (output == nil) {
		NSString *reason = [NSString stringWithFormat:@"the backend produced no '%@' output",
							self.outputImageName];
		[self setError:outError code:kFxGripError_InferenceBackendFailure reason:reason];
		return NO;
	}

	if (self.cacheEnabled) {
		[self storeOutput:output forFrameIndex:frameIndex];
	}
	return [self writeImageOutput:output toDestinationTile:destinationTile atTime:time error:outError];
}

@end
