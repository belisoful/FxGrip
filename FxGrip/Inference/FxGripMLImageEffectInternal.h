/*!
	@file       FxGripMLImageEffectInternal.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripMLImageEffectInternal
	@abstract   The render state and cache signature the inference templates share.
	@discussion Introduced in FxGrip 0.1.0. This header is private to the framework.
*/

#ifndef FxGripMLImageEffectInternal_h
#define FxGripMLImageEffectInternal_h

#import "FxGripMLImageEffect.h"

NS_ASSUME_NONNULL_BEGIN

/*! The plug-in state key of the inference parameters. */
#define kFxGripMLParametersCoderKey			@"FxGripMLParameters"

/*! The plug-in state key of a generator's inputs. */
#define kFxGripMLGeneratorInputsCoderKey	@"FxGripMLGeneratorInputs"

/*! Appends a value so that two values with different content or type never read the same. */
void FxGripMLAppendSignature(NSMutableString *signature, id value);

/*! Encodes a dictionary that holds nothing but strings, numbers, data, dates, URLs, nulls, and arrays and
	dictionaries of them. Any other dictionary is left out, and the render asks for it again. */
void FxGripMLEncodeDictionary(NSCoder *coder, NSDictionary<NSString *, id> *_Nullable dictionary, NSString *key);

/*! The dictionary FxGripMLEncodeDictionary encoded; nil when the state holds none. */
NSDictionary<NSString *, id> *_Nullable FxGripMLDecodeDictionary(NSCoder *_Nullable coder, NSString *key);

/*! What one render on one thread holds. The render hooks take no plug-in state, so it stays with the thread. */
@interface FxGripMLRenderContext : NSObject
@property (nonatomic, strong, nullable) NSCoder *pluginCoder;
@property (nonatomic, strong, nullable) FxImageTile *sourceTile;
@property (nonatomic, strong, nullable) FxImageTile *destinationTile;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *parameters;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *generatorInputs;
@end

@interface FxGripMLImageEffect (FxGripMLImageEffectInternal)

/*! The render under way on this thread; nil outside renderDestinationImage:. */
@property (nonatomic, readonly, nullable) FxGripMLRenderContext *fxg_renderContext;

/*! The inference parameters the plug-in state carries, or inferenceParametersAtTime: when it carries none. */
- (NSDictionary<NSString *, id> *)fxg_renderParametersAtTime:(CMTime)time;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripMLImageEffectInternal_h */
