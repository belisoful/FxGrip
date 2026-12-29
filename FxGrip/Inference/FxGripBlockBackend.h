/*!
	@file       FxGripBlockBackend.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripBlockBackend
	@abstract   An inference backend made from one block.
	@discussion Introduced in FxGrip 0.1.0. The backend is always ready and runs its block for each
	            request. It serves a model that is a few lines of code, such as a Core Image filter
	            or a procedural image, with no class of its own.
*/

#ifndef FxGripBlockBackend_h
#define FxGripBlockBackend_h

#import <Foundation/Foundation.h>
#import <FxGrip/FxGripInferenceBackend.h>

NS_ASSUME_NONNULL_BEGIN

/*! Turns a request into the named outputs of a run, or returns nil and sets the error. */
typedef NSDictionary<NSString *, id> *_Nullable (^FxGripInferenceBlock)(FxGripInferenceRequest *request, NSError * _Nullable *_Nonnull error);

/*!
	@class      FxGripBlockBackend
	@abstract   An inference backend that runs a block.
	@discussion Introduced in FxGrip 0.1.0. The block receives the request and returns the outputs by
				name, as FxGripInferenceResult holds them:

	```objc
	effect.inferenceBackend = [FxGripBlockBackend backendWithIdentifier:@"soften" block:
		^NSDictionary *(FxGripInferenceRequest *request, NSError **error) {
			return @{ @"image": [self softened:[request inputForKey:@"image"]] };
		}];
	```

	A block that returns nil without an error fails the run with
	kFxGripError_InferenceBackendFailure. The block can run on several render threads at once.
*/
@interface FxGripBlockBackend : NSObject <FxGripInferenceBackend>

/*! Creates a ready backend that runs the block. The identifier takes part in the frame cache's signature. */
+ (instancetype)backendWithIdentifier:(NSString *)identifier block:(FxGripInferenceBlock)block;

/*! Unavailable. A backend is made with its block. */
- (instancetype)init NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripBlockBackend_h */
