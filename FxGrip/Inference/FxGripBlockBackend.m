/*!
	@file       FxGripBlockBackend.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripBlockBackend
	@abstract   Implements the inference backend made from one block.
	@discussion Introduced in FxGrip 0.1.0. A run calls the block and wraps the outputs it returns.
*/

#import "FxGripBlockBackend.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	An inference backend that runs a block.
	@discussion	Introduced in FxGrip 0.1.0. The identifier and the block are immutable.
*/
@implementation FxGripBlockBackend
{
	NSString *_identifier;
	FxGripInferenceBlock _block;
}

+ (instancetype)backendWithIdentifier:(NSString *)identifier block:(FxGripInferenceBlock)block
{
	return NARC_AUTORELEASE([[self alloc] initWithIdentifier:identifier block:block]);
}

- (instancetype)initWithIdentifier:(NSString *)identifier block:(FxGripInferenceBlock)block
{
	self = [super init];
	if (self != nil) {
		_identifier = [identifier copy];
		_block = [block copy];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_identifier);
	NARC_RELEASE(_block);
	SUPER_DEALLOC();
}

- (BOOL)isReady
{
	return YES;
}

- (NSString *)backendIdentifier
{
	return _identifier;
}

- (nullable FxGripInferenceResult *)runInferenceForRequest:(FxGripInferenceRequest *)request
													error:(NSError **)outError
{
	NSError *failure = nil;
	NSDictionary<NSString *, id> *outputs = _block(request, &failure);
	if (outputs != nil) {
		return [FxGripInferenceResult resultWithOutputs:outputs];
	}
	if (outError != NULL) {
		*outError = failure ?: [NSError errorWithDomain:FxGripPlugErrorDomain
												   code:kFxGripError_InferenceBackendFailure
											   userInfo:@{ NSLocalizedDescriptionKey:
												   [NSString stringWithFormat:@"the backend '%@' returned no outputs", _identifier] }];
	}
	return nil;
}

@end
