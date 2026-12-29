/*!
	@file       FxGripShaderMetadataTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-29
	@header     FxGripShaderMetadataTests
	@abstract   Verifies the shader metadata scanner's block discovery, parsing, and validation.
	@discussion Introduced in FxGrip 0.1.0. The tests confirm which comments count as metadata blocks,
	            the JSON5 body, the merge of several blocks, every parameter rule including the
	            function-constant restriction, the color-space declaration, the version gate, and
	            the source line each failure reports.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripShaderMetadata.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripTypes.h>
#import "FxGripShaderTestSupport.h"

/*! Wraps a JSON5 body in a metadata block comment. */
static NSString *FxGripShaderBlock(NSString *body)
{
	return [NSString stringWithFormat:@"/* FxGripShader\n%@\n*/\n", body];
}

/*! A block declaring one parameter record, given as the JSON5 object text. */
static NSString *FxGripShaderParameterBlock(NSString *parameter)
{
	return FxGripShaderBlock([NSString stringWithFormat:@"{ \"parameters\": [ %@ ] }", parameter]);
}

@interface FxGripShaderMetadataTests : XCTestCase
@end

@implementation FxGripShaderMetadataTests

- (FxGripShaderMetadata *)scan:(NSString *)source
{
	NSError *error = nil;
	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithSource:source error:&error];
	XCTAssertNotNil(metadata, @"%@", error);
	XCTAssertNil(error);
	return metadata;
}

- (NSError *)failureScanning:(NSString *)source code:(NSInteger)code
{
	NSError *error = nil;
	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithSource:source error:&error];
	XCTAssertNil(metadata);
	XCTAssertEqualObjects(error.domain, FxGripPlugErrorDomain);
	XCTAssertEqual(error.code, code, @"%@", error);
	return error;
}

- (NSError *)invalidScanning:(NSString *)source
{
	return [self failureScanning:source code:kFxGripError_ShaderMetadataInvalid];
}

#pragma mark Documentation

/*! @abstract The worked example in the Shaders DocC article scans as documented. */
- (void)testTheDocumentedExampleScans
{
	NSString *source = FxGripShaderTestDocumentedExampleSource();

	FxGripShaderMetadata *metadata = [self scan:source];

	XCTAssertEqual(metadata.primaries, FxGripShaderPrimariesRec709);
	XCTAssertEqualObjects([metadata parameterForKey:@"radius"][kFxParameterProperty_Default], @8);
	XCTAssertEqualObjects([metadata parameterForKey:@"TAPS"][kFxGripShaderProperty_Constant], @YES);
	XCTAssertEqualObjects([metadata parameterForKey:@"tint"][kFxParameterProperty_Id], @11);
	XCTAssertEqualObjects([metadata.allParameters valueForKey:kFxParameterProperty_Id], (@[@1, @2, @10, @11]));
}

#pragma mark Block discovery

/*! @abstract A source with no block yields empty metadata with the default color space. */
- (void)testASourceWithoutABlockYieldsEmptyMetadata
{
	FxGripShaderMetadata *metadata = [self scan:@"/* Copyright */\nfragment float4 f() { return 0; }\n"];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)0);
	XCTAssertEqual(metadata.parameters.count, (NSUInteger)0);
	XCTAssertEqual(metadata.allParameters.count, (NSUInteger)0);
	XCTAssertEqualObjects(metadata.properties, @{});
	XCTAssertEqual(metadata.processingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_LINEAR);
	XCTAssertEqual(metadata.primaries, FxGripShaderPrimariesHost);
}

/*! @abstract The block's parameters are read in order and indexed by ID and key. */
- (void)testABlocksParametersAreReadInOrderAndIndexed
{
	NSString *source = [@"/* Copyright */\n#include <metal_stdlib>\n" stringByAppendingString:FxGripShaderBlock(
		@"{ \"parameters\": ["
		@"  { \"id\": 1, \"type\": \"float\", \"name\": \"Radius\", \"key\": \"radius\", \"default\": 8 },"
		@"  { \"id\": 2, \"type\": \"toggle\", \"name\": \"Invert\" }"
		@"] }")];

	FxGripShaderMetadata *metadata = [self scan:source];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)1);
	XCTAssertEqual(metadata.parameters.count, (NSUInteger)2);
	XCTAssertEqualObjects(metadata.parameters[0][kFxParameterProperty_Name], @"Radius");
	XCTAssertEqualObjects(metadata.parameters[1][kFxParameterProperty_Name], @"Invert");
	XCTAssertEqualObjects([metadata parameterForKey:@"radius"][kFxParameterProperty_Default], @8);
	XCTAssertEqualObjects([metadata parameterWithID:2][kFxParameterProperty_Type], @"toggle");
	XCTAssertNil([metadata parameterForKey:@"missing"]);
	XCTAssertNil([metadata parameterWithID:3]);
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_Parameters], metadata.parameters);
}

/*! @abstract The body is JSON5: trailing commas and line comments parse. */
- (void)testTheBodyAcceptsJSON5
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderBlock(
		@"{\n"
		@"  // The blur radius.\n"
		@"  parameters: [ { id: 1, type: 'float', name: 'Radius', }, ],\n"
		@"}")];

	XCTAssertEqual(metadata.parameters.count, (NSUInteger)1);
}

/*! @abstract The opener may carry the HeaderDoc bang and indentation. */
- (void)testTheOpenerMayCarryTheBangAndIndentation
{
	FxGripShaderMetadata *metadata = [self scan:@"  /*!FxGripShader { \"parameters\": [] } */"];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)1);
}

/*! @abstract An opener that does not start its line is not a block. */
- (void)testAnOpenerThatDoesNotStartItsLineIsIgnored
{
	FxGripShaderMetadata *metadata = [self scan:
		@"float x = 1; /* FxGripShader { broken */\n"
		@"// /* FxGripShader { broken */\n"];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)0);
}

/*! @abstract The sentinel must be a whole word. */
- (void)testTheSentinelMustBeAWholeWord
{
	FxGripShaderMetadata *metadata = [self scan:@"/* FxGripShaders { broken */\n"];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)0);
}

/*! @abstract Several blocks concatenate their parameters in source order. */
- (void)testSeveralBlocksConcatenateTheirParameters
{
	NSString *source = [NSString stringWithFormat:@"%@float a;\n%@",
		FxGripShaderParameterBlock(@"{ \"id\": 5, \"type\": \"float\", \"name\": \"A\" }"),
		FxGripShaderParameterBlock(@"{ \"id\": 3, \"type\": \"float\", \"name\": \"B\" }")];

	FxGripShaderMetadata *metadata = [self scan:source];

	XCTAssertEqual(metadata.blockCount, (NSUInteger)2);
	XCTAssertEqualObjects([metadata.parameters valueForKey:kFxParameterProperty_Id], (@[@5, @3]));
}

/*! @abstract A top-level key other than parameters may appear in one block only. */
- (void)testATopLevelKeyInTwoBlocksIsInvalid
{
	NSString *colorSpace = FxGripShaderBlock(@"{ \"colorSpace\": { \"transfer\": \"linear\" } }");
	NSString *source = [colorSpace stringByAppendingString:colorSpace];

	NSError *error = [self invalidScanning:source];

	XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @4, @"the second block opens on line 4");
}

/*! @abstract Unrecognized top-level keys pass through in properties. */
- (void)testUnrecognizedTopLevelKeysPassThrough
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderBlock(@"{ \"passes\": [ \"blur\", \"composite\" ] }")];

	XCTAssertEqualObjects(metadata.properties[@"passes"], (@[@"blur", @"composite"]));
}

#pragma mark Malformed blocks

/*! @abstract A block without a comment close is malformed. */
- (void)testABlockWithoutACommentCloseIsMalformed
{
	[self failureScanning:@"/* FxGripShader { \"parameters\": [] }" code:kFxGripError_ShaderMetadataMalformed];
}

/*! @abstract Invalid JSON is malformed and reports the block line and the parser error. */
- (void)testInvalidJSONReportsTheBlockLineAndTheParserError
{
	NSString *source = [@"// one\n// two\n" stringByAppendingString:FxGripShaderBlock(@"{ \"parameters\": [ }")];

	NSError *error = [self failureScanning:source code:kFxGripError_ShaderMetadataMalformed];

	XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @3);
	XCTAssertNotNil(error.userInfo[NSUnderlyingErrorKey]);
	XCTAssertTrue([error.localizedDescription containsString:@"line 3"]);
}

/*! @abstract A block whose JSON is not an object is malformed. */
- (void)testABlockThatIsNotAnObjectIsMalformed
{
	[self failureScanning:FxGripShaderBlock(@"[ 1, 2 ]") code:kFxGripError_ShaderMetadataMalformed];
}

/*! @abstract An empty block is malformed. */
- (void)testAnEmptyBlockIsMalformed
{
	[self failureScanning:@"/* FxGripShader */" code:kFxGripError_ShaderMetadataMalformed];
}

#pragma mark Parameter records

/*! @abstract The parameters value must be an array. */
- (void)testParametersMustBeAnArray
{
	[self invalidScanning:FxGripShaderBlock(@"{ \"parameters\": { \"id\": 1 } }")];
}

/*! @abstract Each parameter must be an object. */
- (void)testEachParameterMustBeAnObject
{
	[self invalidScanning:FxGripShaderParameterBlock(@"7")];
}

/*! @abstract The ID must be an integer within the shader range. */
- (void)testTheIDMustBeAnIntegerWithinTheShaderRange
{
	NSArray<NSString *> *badIDs = @[@"", @"\"id\": 0,", @"\"id\": 9960,", @"\"id\": 1.5,", @"\"id\": true,", @"\"id\": \"1\","];
	for (NSString *badID in badIDs) {
		NSString *parameter = [NSString stringWithFormat:@"{ %@ \"type\": \"float\", \"name\": \"A\" }", badID];
		[self invalidScanning:FxGripShaderParameterBlock(parameter)];
	}
}

/*! @abstract The highest shader ID is accepted. */
- (void)testTheHighestShaderIDIsAccepted
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderParameterBlock(@"{ \"id\": 9959, \"type\": \"float\", \"name\": \"A\" }")];

	XCTAssertNotNil([metadata parameterWithID:kFxGripShaderParameterIdMaximum]);
}

/*! @abstract A repeated ID is invalid, across blocks as well. */
- (void)testARepeatedIDIsInvalidAcrossBlocks
{
	NSString *parameter = FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\" }");

	NSError *error = [self invalidScanning:[parameter stringByAppendingString:parameter]];

	XCTAssertTrue([error.localizedDescription containsString:@"parameter 1"]);
}

/*! @abstract The type must resolve to a parameter type; a type number is accepted. */
- (void)testTheTypeMustResolve
{
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"name\": \"A\" }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"slider\", \"name\": \"A\" }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"ñabc\", \"name\": \"A\" }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": true, \"name\": \"A\" }")];

	NSString *numbered = [NSString stringWithFormat:@"{ \"id\": 1, \"type\": %d, \"name\": \"A\" }", (int)FxParameterType_Float];
	XCTAssertNotNil([[self scan:FxGripShaderParameterBlock(numbered)] parameterWithID:1]);
}

/*! @abstract The resolver names a custom type at any depth, and the record holds its number. */
- (void)testTheResolverNamesACustomType
{
	NSString *source = FxGripShaderParameterBlock(@"{ id: 1, type: \"group\", name: \"G\", parameters: ["
												  @" { id: 2, type: \"huesaturation\", name: \"H\", flags: [\"customui\"] } ] },"
												  @"{ id: 3, type: \"huesaturation\", name: \"I\" }");
	NSError *error = nil;

	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithSource:source typeResolver:^FxParameterType(NSString *typeName) {
		return [typeName isEqualToString:@"huesaturation"] ? (FxParameterType)1000 : FxParameterType_None;
	} error:&error];

	XCTAssertNotNil(metadata, @"%@", error);
	XCTAssertEqualObjects([metadata parameterWithID:2][kFxParameterProperty_Type], @1000);
	XCTAssertEqualObjects([metadata parameterWithID:2][kFxParameterProperty_Flags], (@[@"customui"]));
	XCTAssertEqualObjects([metadata parameterWithID:3][kFxParameterProperty_Type], @1000);
	NSDictionary *child = [metadata.parameters.firstObject[kFxParameterProperty_GroupParameters] firstObject];
	XCTAssertEqualObjects(child, [metadata parameterWithID:2], @"the nested record is the indexed one");
}

/*! @abstract A name FxGrip defines does not reach the resolver, and a name the resolver refuses is invalid. */
- (void)testTheResolverAnswersOnlyUnknownNames
{
	NSMutableArray<NSString *> *asked = [NSMutableArray array];
	FxGripShaderTypeResolver resolver = ^FxParameterType(NSString *typeName) {
		[asked addObject:typeName];
		return FxParameterType_None;
	};
	NSError *error = nil;

	XCTAssertNotNil([FxGripShaderMetadata metadataWithSource:FxGripShaderParameterBlock(@"{ id: 1, type: \"Float\", name: \"A\" }")
												typeResolver:resolver error:&error], @"%@", error);
	XCTAssertEqualObjects(asked, @[]);
	XCTAssertNil([FxGripShaderMetadata metadataWithSource:FxGripShaderParameterBlock(@"{ id: 1, type: \"slider\", name: \"A\" }")
											 typeResolver:resolver error:&error]);

	XCTAssertEqualObjects(asked, (@[@"slider"]));
	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
	XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @1);
}

/*! @abstract A resolver leaves a malformed parameter list for the validator to refuse. */
- (void)testAResolverKeepsAMalformedListInvalid
{
	FxGripShaderTypeResolver resolver = ^FxParameterType(NSString *typeName) { return (FxParameterType)1000; };
	for (NSString *body in @[@"{ parameters: 4 }", @"{ parameters: [ 4 ] }",
							 @"{ parameters: [ { id: 1, type: \"group\", name: \"G\", parameters: {} } ] }"]) {
		NSError *error = nil;
		XCTAssertNil([FxGripShaderMetadata metadataWithSource:FxGripShaderBlock(body) typeResolver:resolver error:&error], @"%@", body);
		XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataInvalid, @"%@", body);
	}
}

/*! @abstract The name is required, because the parameter factory ignores a record without one. */
- (void)testTheNameIsRequired
{
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\" }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": 4 }")];
}

/*! @abstract The key must be a C identifier and unique. */
- (void)testTheKeyMustBeAUniqueCIdentifier
{
	for (NSString *badKey in @[@"\"1abc\"", @"\"a-b\"", @"\"\"", @"3"]) {
		NSString *parameter = [NSString stringWithFormat:@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\", \"key\": %@ }", badKey];
		[self invalidScanning:FxGripShaderParameterBlock(parameter)];
	}
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\", \"key\": \"radius\" },"
		@"{ \"id\": 2, \"type\": \"float\", \"name\": \"B\", \"key\": \"radius\" }")];

	FxGripShaderMetadata *metadata = [self scan:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\", \"key\": \"_radius2\" }")];
	XCTAssertNotNil([metadata parameterForKey:@"_radius2"]);
}

#pragma mark Function constants

/*! @abstract Values bind by key across blocks, in source order, and are no parameters. */
- (void)testValuesBindWithoutParameters
{
	FxGripShaderMetadata *metadata = [self scan:[NSString stringWithFormat:@"%@%@",
		FxGripShaderBlock(@"{ values: [ { key: \"tint\", type: \"rgb\" } ], parameters: [ { id: 1, type: \"float\", name: \"A\", key: \"radius\" } ] }"),
		FxGripShaderBlock(@"{ values: [ { key: \"STEPS\", type: \"integer\", constant: true } ] }")]];

	XCTAssertEqualObjects([metadata.values valueForKey:kFxGripShaderProperty_Key], (@[@"tint", @"STEPS"]));
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_Values], metadata.values);
	XCTAssertEqual(metadata.allParameters.count, (NSUInteger)1);
	XCTAssertNil([metadata parameterForKey:@"tint"]);
	XCTAssertEqualObjects([metadata bindingForKey:@"tint"], metadata.values.firstObject);
	XCTAssertEqualObjects([metadata bindingForKey:@"radius"], [metadata parameterWithID:1]);
	XCTAssertNil([metadata bindingForKey:@"missing"]);
	XCTAssertEqual([metadata bindingTypeForKey:@"tint"], (FxParameterType)FxParameterType_RGB);
	XCTAssertEqual([metadata bindingTypeForKey:@"radius"], (FxParameterType)FxParameterType_Float);
	XCTAssertEqual([metadata bindingTypeForKey:@"missing"], (FxParameterType)FxParameterType_None);
}

/*! @abstract A value needs a key of its own and a type that holds numbers, and follows the constant and pixel-unit rules. */
- (void)testValuesAreValidated
{
	for (NSString *values in @[@"4", @"[ 4 ]", @"[ { type: \"float\" } ]", @"[ { key: \"v\" } ]",
							   @"[ { key: 4, type: \"float\" } ]", @"[ { key: \"not one\", type: \"float\" } ]",
							   @"[ { key: \"v\", type: \"gradient\" } ]", @"[ { key: \"v\", type: \"string\" } ]",
							   @"[ { key: \"v\", type: \"float\" }, { key: \"v\", type: \"float\" } ]",
							   @"[ { key: \"v\", type: \"float\", constant: true } ]",
							   @"[ { key: \"v\", type: \"rgb\", pixelUnits: true } ]"]) {
		NSError *error = [self invalidScanning:FxGripShaderBlock([NSString stringWithFormat:@"{ values: %@ }", values])];
		XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @1, @"%@", values);
	}
}

/*! @abstract A value that takes a parameter's key is refused at the value's line, whichever block comes first. */
- (void)testAValueMayNotRepeatAParametersKey
{
	NSString *parameter = FxGripShaderParameterBlock(@"{ id: 1, type: \"float\", name: \"A\", key: \"radius\" }");
	NSString *value = FxGripShaderBlock(@"{ values: [ { key: \"radius\", type: \"float\" } ] }");

	NSError *last = [self invalidScanning:[parameter stringByAppendingString:value]];
	NSError *first = [self invalidScanning:[value stringByAppendingString:parameter]];

	XCTAssertEqualObjects(last.userInfo[FxGripShaderMetadataErrorLineKey], @4);
	XCTAssertEqualObjects(first.userInfo[FxGripShaderMetadataErrorLineKey], @1);
	XCTAssertTrue([last.localizedDescription containsString:@"radius"]);
}

/*! @abstract Frames join across blocks in source order, and are neither parameters nor bindings. */
- (void)testFramesJoinInSourceOrder
{
	FxGripShaderMetadata *metadata = [self scan:[NSString stringWithFormat:@"%@%@",
		FxGripShaderBlock(@"{ frames: [ { key: \"previous\", offset: -1, offsetParameter: \"width\" } ] }"),
		FxGripShaderBlock(@"{ frames: [ { key: \"next\", offset: 2 } ], parameters: [ { id: 1, type: \"integer\", name: \"A\", key: \"width\" } ] }")]];

	XCTAssertEqualObjects([metadata.frames valueForKey:kFxGripShaderProperty_Key], (@[@"previous", @"next"]));
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_Frames], metadata.frames);
	XCTAssertEqualObjects([metadata frameForKey:@"next"], metadata.frames.lastObject);
	XCTAssertNil([metadata frameForKey:@"width"]);
	XCTAssertNil([metadata parameterForKey:@"next"]);
	XCTAssertNil([metadata bindingForKey:@"next"]);
	XCTAssertEqualObjects([self scan:FxGripShaderBlock(@"{}")].frames, @[]);
}

/*! @abstract A frame needs a key of its own, a nonzero whole offset, and an integer record for its multiplier. */
- (void)testFramesAreValidated
{
	for (NSString *frames in @[@"4", @"[ 4 ]", @"[ { offset: 1 } ]", @"[ { key: \"f\" } ]",
							   @"[ { key: 4, offset: 1 } ]", @"[ { key: \"not one\", offset: 1 } ]",
							   @"[ { key: \"f\", offset: 0 } ]", @"[ { key: \"f\", offset: 0.5 } ]",
							   @"[ { key: \"f\", offset: \"1\" } ]", @"[ { key: \"f\", offset: 4294967296 } ]",
							   @"[ { key: \"f\", offset: 1, offsetparameter: \"count\" } ]",
							   @"[ { key: \"f\", offset: 1, offsetParameter: 4 } ]",
							   @"[ { key: \"f\", offset: 1, offsetParameter: \"missing\" } ]",
							   @"[ { key: \"f\", offset: 1, offsetParameter: \"gain\" } ]",
							   @"[ { key: \"f\", offset: 1 }, { key: \"f\", offset: 2 } ]",
							   @"[ { key: \"gain\", offset: 1 } ]", @"[ { key: \"count\", offset: 1 } ]"]) {
		NSError *error = [self invalidScanning:FxGripShaderBlock([NSString stringWithFormat:
			@"{ parameters: [ { id: 1, type: \"float\", name: \"A\", key: \"gain\" } ], values: [ { key: \"count\", type: \"integer\" } ], frames: %@ }", frames])];
		XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @1, @"%@", frames);
	}
}

/*! Metadata with one record of each type the placements and draw areas name, and a body of further keys. */
- (NSString *)geometryBlock:(NSString *)body
{
	return FxGripShaderBlock([NSString stringWithFormat:
		@"{ parameters: [ { id: 1, type: \"imageref\", name: \"I\", key: \"image\" }, { id: 2, type: \"point\", name: \"P\", key: \"point\" },"
		@"                { id: 3, type: \"percent\", name: \"S\", key: \"percent\" }, { id: 4, type: \"float\", name: \"F\", key: \"length\" },"
		@"                { id: 5, type: \"imageref\", name: \"J\", key: \"other\" } ],"
		@"  values: [ { key: \"computed\", type: \"point\" } ], %@ }", body]);
}

/*! @abstract Placements and draw areas join across blocks in source order and name parameters or values. */
- (void)testPlacementsAndDrawAreasJoinInSourceOrder
{
	NSArray<NSString *> *blocks = @[
		FxGripShaderBlock(@"{ placements: [ { image: \"image\", position: \"point\", scale: \"percent\" } ], drawAreas: [ { corners: [ \"point\", \"computed\" ] } ] }"),
		[self geometryBlock:@"placements: [ { image: \"other\", position: \"computed\" } ], drawAreas: [ { center: \"point\", radius: \"length\" } ]"]];
	FxGripShaderMetadata *metadata = [self scan:[blocks componentsJoinedByString:@"\n"]];

	NSArray *images = [metadata.placements valueForKey:kFxGripShaderProperty_Image];
	NSArray *expectedImages = @[ @"image", @"other" ];
	XCTAssertEqualObjects(images, expectedImages);
	XCTAssertEqual(metadata.drawAreas.count, (NSUInteger)2);
	XCTAssertEqualObjects(metadata.drawAreas.lastObject[kFxGripShaderProperty_Radius], @"length");
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_Placements], metadata.placements);
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_DrawAreas], metadata.drawAreas);
	XCTAssertEqualObjects([self scan:FxGripShaderBlock(@"{}")].placements, @[]);
	XCTAssertEqualObjects([self scan:FxGripShaderBlock(@"{}")].drawAreas, @[]);
}

/*! @abstract A placement names an image parameter once, a point, and an optional float or percent, and nothing else. */
- (void)testPlacementsAreValidated
{
	for (NSString *placements in @[@"4", @"[ 4 ]", @"[ {} ]", @"[ { image: \"image\" } ]", @"[ { position: \"point\" } ]",
								   @"[ { image: \"point\", position: \"point\" } ]", @"[ { image: \"missing\", position: \"point\" } ]",
								   @"[ { image: 1, position: \"point\" } ]", @"[ { image: \"image\", position: \"length\" } ]",
								   @"[ { image: \"image\", position: \"point\", scale: \"image\" } ]",
								   @"[ { image: \"image\", position: \"point\", size: \"length\" } ]",
								   @"[ { image: \"image\", position: \"point\" }, { image: \"image\", position: \"computed\" } ]"]) {
		NSError *error = [self invalidScanning:[self geometryBlock:[@"placements: " stringByAppendingString:placements]]];
		XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @1, @"%@", placements);
	}
}

/*! @abstract A draw area names two corner points, or a center point and a radius, and nothing else. */
- (void)testDrawAreasAreValidated
{
	for (NSString *areas in @[@"4", @"[ 4 ]", @"[ {} ]", @"[ { corners: \"point\" } ]", @"[ { corners: [ \"point\" ] } ]",
							  @"[ { corners: [ \"point\", \"length\" ] } ]", @"[ { corners: [ \"point\", \"computed\", \"point\" ] } ]",
							  @"[ { corners: [ \"point\", \"computed\" ], radius: \"length\" } ]",
							  @"[ { center: \"point\" } ]", @"[ { radius: \"length\" } ]", @"[ { center: \"length\", radius: \"length\" } ]",
							  @"[ { center: \"point\", radius: \"percent\" } ]", @"[ { center: \"point\", radius: 4 } ]"]) {
		NSError *error = [self invalidScanning:[self geometryBlock:[@"drawAreas: " stringByAppendingString:areas]]];
		XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @1, @"%@", areas);
	}
}

/*! @abstract A discrete type may be a constant. */
- (void)testADiscreteTypeMayBeAConstant
{
	for (NSString *type in @[@"integer", @"toggle", @"menu", @"switch"]) {
		NSString *parameter = [NSString stringWithFormat:@"{ \"id\": 1, \"type\": \"%@\", \"name\": \"A\", \"key\": \"K\", \"constant\": true }", type];
		XCTAssertNotNil([[self scan:FxGripShaderParameterBlock(parameter)] parameterForKey:@"K"], @"%@", type);
	}
}

/*! @abstract A constant needs a key to bind by name. */
- (void)testAConstantNeedsAKey
{
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"integer\", \"name\": \"A\", \"constant\": true }")];
}

/*! @abstract A continuous type is refused as a constant unless the record opts in. */
- (void)testAContinuousTypeNeedsTheOptInToBeAConstant
{
	for (NSString *type in @[@"float", @"percent", @"angle", @"rgb", @"rgba", @"point"]) {
		NSString *refused = [NSString stringWithFormat:@"{ \"id\": 1, \"type\": \"%@\", \"name\": \"A\", \"key\": \"K\", \"constant\": true }", type];
		NSError *error = [self invalidScanning:FxGripShaderParameterBlock(refused)];
		XCTAssertTrue([error.localizedDescription containsString:kFxGripShaderProperty_AllowContinuousConstant], @"%@", type);

		NSString *permitted = [NSString stringWithFormat:
			@"{ \"id\": 1, \"type\": \"%@\", \"name\": \"A\", \"key\": \"K\", \"constant\": true, \"allowContinuousConstant\": true }", type];
		XCTAssertNotNil([[self scan:FxGripShaderParameterBlock(permitted)] parameterForKey:@"K"], @"%@", type);
	}
}

/*! @abstract A type with no scalar value is never a constant, even with the opt-in. */
- (void)testATypeWithoutAScalarValueIsNeverAConstant
{
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 1, \"type\": \"gradient\", \"name\": \"A\", \"key\": \"K\", \"constant\": true, \"allowContinuousConstant\": true }")];
}

/*! @abstract The constant flags must be booleans. */
- (void)testTheConstantFlagsMustBeBooleans
{
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"integer\", \"name\": \"A\", \"key\": \"K\", \"constant\": 1 }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\", \"allowContinuousConstant\": \"yes\" }")];
}

/*! @abstract A false constant flag leaves the parameter a uniform. */
- (void)testAFalseConstantFlagNeedsNoKey
{
	XCTAssertNotNil([[self scan:FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\", \"constant\": false }")] parameterWithID:1]);
}

#pragma mark Pixel units

/*! @abstract A float, integer, or point record with a key may set pixelUnits. */
- (void)testAFloatOrIntegerMayUsePixelUnits
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderBlock(
		@"{ parameters: ["
		@"  { id: 1, type: \"float\", name: \"Radius\", key: \"radius\", pixelUnits: true },"
		@"  { id: 2, type: \"integer\", name: \"Taps\", key: \"TAPS\", constant: true, pixelUnits: true },"
		@"  { id: 3, type: \"rgb\", name: \"Tint\", key: \"tint\", pixelUnits: false },"
		@"] }")];

	XCTAssertEqualObjects([metadata parameterForKey:@"radius"][kFxGripShaderProperty_PixelUnits], @YES);
}

/*! @abstract pixelUnits must be a boolean, needs a key, and applies only to a float, integer, or point. */
- (void)testPixelUnitsIsValidated
{
	[self invalidScanning:FxGripShaderParameterBlock(@"{ id: 1, type: \"float\", name: \"R\", key: \"r\", pixelUnits: 1 }")];
	[self invalidScanning:FxGripShaderParameterBlock(@"{ id: 1, type: \"float\", name: \"R\", pixelUnits: true }")];
	NSError *error = [self invalidScanning:FxGripShaderParameterBlock(@"{ id: 1, type: \"rgb\", name: \"C\", key: \"c\", pixelUnits: true }")];

	XCTAssertTrue([error.localizedDescription containsString:@"pixelUnits"]);
}

#pragma mark Groups

/*! @abstract A group's nested parameters are validated and indexed, and stay nested in parameters. */
- (void)testAGroupsNestedParametersAreIndexed
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderParameterBlock(
		@"{ \"id\": 10, \"type\": \"group\", \"name\": \"Blur\", \"parameters\": ["
		@"    { \"id\": 11, \"type\": \"float\", \"name\": \"Radius\", \"key\": \"radius\" }"
		@"] },"
		@"{ \"id\": 12, \"type\": \"toggle\", \"name\": \"Invert\" }")];

	XCTAssertEqualObjects([metadata.parameters valueForKey:kFxParameterProperty_Id], (@[@10, @12]));
	XCTAssertEqualObjects([metadata.allParameters valueForKey:kFxParameterProperty_Id], (@[@10, @11, @12]));
	XCTAssertEqualObjects([metadata parameterForKey:@"radius"][kFxParameterProperty_Id], @11);
}

/*! @abstract Only a group nests parameters, and only in an array. */
- (void)testOnlyAGroupNestsParametersInAnArray
{
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 10, \"type\": \"float\", \"name\": \"A\", \"parameters\": [] }")];
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 10, \"type\": \"group\", \"name\": \"A\", \"parameters\": { \"x\": { \"id\": 11, \"type\": \"float\", \"name\": \"B\" } } }")];
}

/*! @abstract A nested child obeys the parameter rules, including ID uniqueness. */
- (void)testANestedChildObeysTheParameterRules
{
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 10, \"type\": \"group\", \"name\": \"A\", \"parameters\": [ { \"id\": 10, \"type\": \"float\", \"name\": \"B\" } ] }")];
	[self invalidScanning:FxGripShaderParameterBlock(
		@"{ \"id\": 10, \"type\": \"group\", \"name\": \"A\", \"parameters\": [ { \"id\": 11, \"type\": \"float\" } ] }")];
}

#pragma mark Color space and version

/*! @abstract The declared transfer and primaries are resolved. */
- (void)testTheDeclaredColorSpaceIsResolved
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderBlock(@"{ \"colorSpace\": { \"transfer\": \"gamma\", \"primaries\": \"rec2020\" } }")];

	XCTAssertEqual(metadata.processingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_GAMMA_VIDEO);
	XCTAssertEqual(metadata.primaries, FxGripShaderPrimariesRec2020);

	metadata = [self scan:FxGripShaderBlock(@"{ \"colorSpace\": { \"transfer\": \"linear\", \"primaries\": \"rec709\" } }")];
	XCTAssertEqual(metadata.processingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_LINEAR);
	XCTAssertEqual(metadata.primaries, FxGripShaderPrimariesRec709);
}

/*! @abstract An omitted color-space field keeps its default. */
- (void)testAnOmittedColorSpaceFieldKeepsItsDefault
{
	FxGripShaderMetadata *metadata = [self scan:FxGripShaderBlock(@"{ \"colorSpace\": { \"primaries\": \"host\" } }")];

	XCTAssertEqual(metadata.processingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_LINEAR);
	XCTAssertEqual(metadata.primaries, FxGripShaderPrimariesHost);
}

/*! @abstract An unknown color-space value or key is invalid. */
- (void)testAnUnknownColorSpaceValueOrKeyIsInvalid
{
	[self invalidScanning:FxGripShaderBlock(@"{ \"colorSpace\": \"linear\" }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"colorSpace\": { \"transfer\": \"sRGB\" } }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"colorSpace\": { \"transfer\": 0 } }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"colorSpace\": { \"primaries\": \"p3\" } }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"colorSpace\": { \"gamut\": \"rec709\" } }")];
}

/*! @abstract The version must be an integer this release reads. */
- (void)testTheVersionMustBeReadable
{
	XCTAssertNotNil([self scan:FxGripShaderBlock(@"{ \"version\": 1 }")]);
	[self invalidScanning:FxGripShaderBlock(@"{ \"version\": 2 }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"version\": 0 }")];
	[self invalidScanning:FxGripShaderBlock(@"{ \"version\": \"1\" }")];
}

#pragma mark Failure lines

/*! @abstract A parameter failure reports the line of the block that holds it. */
- (void)testAParameterFailureReportsItsBlocksLine
{
	NSString *source = [NSString stringWithFormat:@"%@\n\n%@",
		FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"A\" }"),
		FxGripShaderParameterBlock(@"{ \"id\": 2, \"type\": \"float\" }")];

	NSError *error = [self invalidScanning:source];

	XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @6);
	XCTAssertTrue([error.localizedDescription containsString:@"parameter 2"]);
}

#pragma mark Files

/*! @abstract A shader file is read as UTF-8 and scanned. */
- (void)testAShaderFileIsReadAndScanned
{
	NSURL *url = [NSFileManager.defaultManager.temporaryDirectory
		URLByAppendingPathComponent:[NSString stringWithFormat:@"FxGripShaderMetadataTests-%@.metal", NSUUID.UUID.UUIDString]];
	NSString *source = FxGripShaderParameterBlock(@"{ \"id\": 1, \"type\": \"float\", \"name\": \"Größe\" }");
	XCTAssertTrue([source writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
	[self addTeardownBlock:^{
		[NSFileManager.defaultManager removeItemAtURL:url error:NULL];
	}];

	NSError *error = nil;
	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithContentsOfURL:url error:&error];

	XCTAssertNil(error);
	XCTAssertEqualObjects([metadata parameterWithID:1][kFxParameterProperty_Name], @"Größe");
}

/*! @abstract A missing file returns nil with the read error. */
- (void)testAMissingFileReturnsTheReadError
{
	NSURL *url = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:@"FxGripShaderMetadataTests-missing.metal"];
	NSError *error = nil;

	XCTAssertNil([FxGripShaderMetadata metadataWithContentsOfURL:url error:&error]);
	XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
}

/*! @abstract The scan reads each part of the source once, and a late block still reports its own line. */
- (void)testManyBlocksScanInLinearTimeAndReportTheirLines
{
	const NSUInteger count = 6000;
	NSMutableString *source = [NSMutableString string];
	for (NSUInteger index = 0; index < count; index++) {
		[source appendString:@"float a;\nfloat b;\n"];
		[source appendString:FxGripShaderBlock(@"{ }")];
	}
	NSDate *start = NSDate.date;
	XCTAssertEqual([self scan:source].blockCount, count);
	XCTAssertLessThan(-start.timeIntervalSinceNow, 15.0, @"counting lines from the start each time takes about a minute");

	[source appendString:FxGripShaderBlock(@"{ broken")];
	NSError *error = [self failureScanning:source code:kFxGripError_ShaderMetadataMalformed];
	XCTAssertEqualObjects(error.userInfo[FxGripShaderMetadataErrorLineKey], @(count * 5 + 1));
}

#pragma mark Color defaults

- (NSDictionary *)defaultOfRecord:(NSString *)record
{
	NSError *error = nil;
	FxGripShaderMetadata *metadata = [FxGripShaderMetadata metadataWithSource:FxGripShaderParameterBlock(record) error:&error];
	XCTAssertNotNil(metadata, @"%@", error);
	return metadata.parameters.firstObject[kFxParameterProperty_Default];
}

/*! @abstract A color default written as an array, as text, or in the record itself gives the object the parameter reads. */
- (void)testAColorDefaultTakesEveryShapeOfAColor
{
	NSDictionary *orange = @{ kFxParameterProperty_Red: @1, kFxParameterProperty_Green: @0.5, kFxParameterProperty_Blue: @0 };
	for (NSString *color in @[ @"default: { red: 1, green: 0.5, blue: 0 }", @"default: [ 1, 0.5, 0 ]", @"default: \"1, 0.5 0\"", @"red: 1, green: 0.5, blue: 0" ]) {
		NSString *record = [NSString stringWithFormat:@"{ id: 1, type: \"rgb\", name: \"A\", %@ }", color];
		XCTAssertEqualObjects([self defaultOfRecord:record], orange, @"%@", color);
	}
	NSDictionary *clear = [self defaultOfRecord:@"{ id: 1, type: \"rgba\", name: \"A\", default: [ 1, 0.5, 0, 0.25 ] }"];
	XCTAssertEqualObjects(clear[kFxParameterProperty_Alpha], @0.25);
}

/*! @abstract A color default that is no color fails the scan and names the line. */
- (void)testAColorDefaultThatIsNoColorIsRefused
{
	for (NSString *color in @[ @"4", @"[]", @"[ 1, 2 ]", @"[ 1, 2, 3, 4, 5 ]", @"[ 1, \"a\", 0 ]", @"[ 1, true, 0 ]", @"\"red\"", @"{}", @"{ r: 1, g: 1, b: 1 }", @"{ red: \"1\" }" ]) {
		NSError *error = [self invalidScanning:FxGripShaderParameterBlock([NSString stringWithFormat:@"{ id: 1, type: \"rgb\", name: \"A\", default: %@ }", color])];
		XCTAssertNotNil(error.userInfo[FxGripShaderMetadataErrorLineKey], @"%@", color);
	}
}

#pragma mark Values

- (NSString *)bindingBlock:(NSString *)body
{
	return FxGripShaderBlock([NSString stringWithFormat:
		@"{ parameters: [ { id: 1, type: \"float\", name: \"X\", key: \"x\" }, { id: 2, type: \"float\", name: \"Y\", key: \"y\" },"
		@" { id: 3, type: \"imageref\", name: \"Well\", key: \"well\" }, { id: 4, type: \"toggle\", name: \"On\", key: \"on\" },"
		@" { id: 5, type: \"histogram\", name: \"Levels\", key: \"levels\" } ], %@ }", body]);
}

/*! @abstract An array value, a composed value, and a value that describes an image scan, and the element counts are known. */
- (void)testArrayComposedAndImageValuesScan
{
	FxGripShaderMetadata *metadata = [self scan:[self bindingBlock:
		@"values: [ { key: \"cells\", type: \"rgb\", count: 9 }, { key: \"pair\", type: \"point\", from: [ \"x\", \"y\" ] },"
		@" { key: \"both\", type: \"float\", count: 2, from: [ \"x\", \"y\" ] }, { key: \"hasWell\", type: \"toggle\", image: \"well\" },"
		@" { key: \"bounds\", type: \"rgba\", image: \"source\" } ], textures: [ \"curves\" ], buffers: [ \"points\" ]"]];

	XCTAssertEqual([metadata elementCountForKey:@"cells"], (NSUInteger)9);
	XCTAssertEqual([metadata elementCountForKey:@"pair"], (NSUInteger)0);
	XCTAssertEqual([metadata elementCountForKey:@"levels"], (NSUInteger)kFxGripShaderHistogramElementCount);
	XCTAssertEqual([metadata elementCountForKey:@"missing"], (NSUInteger)0);
	XCTAssertEqualObjects(metadata.textureKeys, @[ @"curves" ]);
	XCTAssertEqualObjects(metadata.bufferKeys, @[ @"points" ]);
	XCTAssertEqualObjects(metadata.properties[kFxGripShaderProperty_Textures], @[ @"curves" ]);
}

/*! @abstract Every new key is checked when the metadata is read. */
- (void)testTheNewKeysAreValidated
{
	for (NSString *body in @[
		@"values: [ { key: \"a\", type: \"rgb\", count: 0 } ]", @"values: [ { key: \"a\", type: \"rgb\", count: 1025 } ]",
		@"values: [ { key: \"a\", type: \"integer\", count: 2, constant: true } ]", @"values: [ { key: \"a\", type: \"float\", count: 2, pixelUnits: true } ]",
		@"values: [ { key: \"a\", type: \"point\", from: [ \"x\" ] } ]", @"values: [ { key: \"a\", type: \"point\", from: [ \"x\", \"missing\" ] } ]",
		@"values: [ { key: \"a\", type: \"float\", from: \"x\" } ]", @"values: [ { key: \"a\", type: \"float\", image: \"well\" } ]",
		@"values: [ { key: \"a\", type: \"toggle\", image: \"x\" } ]", @"values: [ { key: \"a\", type: \"toggle\", image: \"well\", count: 2 } ]",
		@"values: [ { key: \"w\", type: \"float\", image: \"a\" } ], frames: [ { key: \"a\", offset: \"x\" } ]",
		@"values: [ { key: \"w\", type: \"float\", image: \"a\" } ], frames: [ { key: \"a\", offset: 1 } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4 }, { key: \"w\", type: \"toggle\", image: \"a\", count: 3 } ], frames: [ { key: \"a\", offset: \"o\" } ]",
		@"values: [ { key: \"w\", type: \"toggle\", image: \"a\", count: 1 } ], frames: [ { key: \"a\", offset: \"x\" } ]",
		@"values: [ { key: \"o\", type: \"float\", shutter: { length: 1 } } ]", @"values: [ { key: \"o\", type: \"integer\", count: 4, shutter: { length: 1 } } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 2, from: [ \"x\", \"y\" ], shutter: { length: 1 } } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4, shutter: 1 } ]", @"values: [ { key: \"o\", type: \"float\", count: 4, shutter: {} } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4, shutter: { length: \"on\" } } ]", @"values: [ { key: \"o\", type: \"float\", count: 4, shutter: { length: true } } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4, shutter: { length: 1, samples: \"x\" } } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4, shutter: { length: 1, angle: 2 } } ]",
		@"marginPixels: -1", @"textures: [ \"x\" ]", @"textures: [ \"a\", \"a\" ]", @"buffers: [ 4 ]", @"textures: [ \"a\" ], buffers: [ \"a\" ]", @"textures: \"a\"",
		@"margin: -1", @"margin: true", @"margin: \"well\"", @"grow: \"missing\"", @"output: \"source\"", @"current: 1", @"current: false",
		@"mask: 4", @"mask: {}", @"mask: { image: \"x\" }", @"mask: { mix: \"on\" }", @"mask: { mix: \"x\", invert: \"x\" }", @"mask: { mix: \"x\", amount: \"y\" }",
		@"current: false, frames: [ { key: \"a\", offset: 1 } ], mask: { mix: \"x\" }",
		@"sampler: 4", @"sampler: {}", @"sampler: { address: \"mirror\" }", @"sampler: { address: \"repeat\", filter: \"nearest\" }",
		@"frames: [ { key: \"a\", offset: \"on\" } ]", @"frames: [ { key: \"a\", offset: \"missing\" } ]", @"frames: [ { key: \"a\", offset: \"x\", offsetParameter: \"x\" } ]",
		@"frames: [ { key: \"a\", offset: \"x\", round: \"off\" } ]", @"frames: [ { key: \"a\", offset: 1, round: \"up\" } ]", @"frames: [ { key: \"a\", offset: 0 } ]",
		@"frames: [ { key: \"a\", offset: 1, image: \"x\" } ]", @"values: [ { key: \"o\", type: \"float\", count: 65 } ], frames: [ { key: \"a\", offset: \"o\" } ]" ]) {
		[self invalidScanning:[self bindingBlock:body]];
	}
}

/*! @abstract The new keys scan in the forms the documentation gives. */
- (void)testTheNewKeysScan
{
	for (NSString *body in @[
		@"values: [ { key: \"w\", type: \"float\", image: \"a\" } ], frames: [ { key: \"a\", offset: \"x\", round: \"down\" } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4 }, { key: \"w\", type: \"toggle\", image: \"a\", count: 4 }, { key: \"b\", type: \"rgba\", image: \"a\" } ],"
		@" frames: [ { key: \"a\", offset: \"o\" } ]",
		@"values: [ { key: \"o\", type: \"float\", count: 4, shutter: { length: \"x\", phase: 1, offset: \"y\", samples: 3 } } ], frames: [ { key: \"a\", offset: \"o\" } ]",
		@"marginPixels: \"x\"", @"margin: 2", @"margin: \"x\"", @"grow: 0", @"output: \"clip\"", @"mask: { image: \"well\", invert: \"on\", mix: \"x\" }", @"mask: { mix: \"x\" }",
		@"sampler: { address: \"clampToZero\" }", @"frames: [ { key: \"a\", offset: \"x\", round: \"down\" }, { key: \"b\", offset: \"x\", round: \"up\" } ], current: false",
		@"frames: [ { key: \"a\", image: \"well\", offset: 0 } ]", @"values: [ { key: \"o\", type: \"float\", count: 64 } ], frames: [ { key: \"a\", offset: \"o\" } ]" ]) {
		XCTAssertNotNil([self scan:[self bindingBlock:body]], @"%@", body);
	}
}

@end
