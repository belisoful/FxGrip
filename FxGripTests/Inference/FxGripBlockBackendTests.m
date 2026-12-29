/*!
	@file       FxGripBlockBackendTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripBlockBackendTests
	@abstract   Verifies the inference backend made from one block.
	@discussion Introduced in FxGrip 0.1.0. The tests confirm that the backend is ready under its
	            identifier, returns the outputs of the block, and reports the block's failure or one
	            of its own.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>

@interface FxGripBlockBackendTests : XCTestCase
@end

@implementation FxGripBlockBackendTests

/*! @abstract The block's outputs are the result, and the request reaches the block. */
- (void)testTheBlockMakesTheOutputs
{
	FxGripBlockBackend *backend = [FxGripBlockBackend backendWithIdentifier:@"double" block:
		^NSDictionary *(FxGripInferenceRequest *request, NSError **error) {
			return @{ @"value": @([[request inputForKey:@"value"] intValue] * 2) };
		}];
	NSError *error = nil;
	FxGripInferenceResult *result = [backend runInferenceForRequest:[FxGripInferenceRequest requestWithInputs:@{ @"value": @4 }] error:&error];

	XCTAssertTrue(backend.isReady);
	XCTAssertEqualObjects(backend.backendIdentifier, @"double");
	XCTAssertEqualObjects([result outputForKey:@"value"], @8);
	XCTAssertNil(error);
}

/*! @abstract A block that returns nil fails the run with its error, or with the backend failure when it gives none. */
- (void)testABlockThatReturnsNilFailsTheRun
{
	NSError *staged = [NSError errorWithDomain:@"test" code:3 userInfo:nil];
	FxGripInferenceRequest *request = [FxGripInferenceRequest requestWithInputs:@{}];
	NSError *error = nil;
	FxGripBlockBackend *failing = [FxGripBlockBackend backendWithIdentifier:@"a" block:^NSDictionary *(FxGripInferenceRequest *unused, NSError **blockError) {
		*blockError = staged;
		return nil;
	}];
	XCTAssertNil([failing runInferenceForRequest:request error:&error]);
	XCTAssertEqualObjects(error, staged);

	FxGripBlockBackend *silent = [FxGripBlockBackend backendWithIdentifier:@"b" block:^NSDictionary *(FxGripInferenceRequest *unused, NSError **blockError) {
		return nil;
	}];
	XCTAssertNil([silent runInferenceForRequest:request error:&error]);
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_InferenceBackendFailure);
}

@end
