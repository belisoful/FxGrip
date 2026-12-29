/*!
	@file       FxGripShaderEffectTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-29
	@header     FxGripShaderEffectTests
	@abstract   Verifies the bridge from shader metadata to the effect's parameters, color space, and render.
	@discussion Introduced in FxGrip 0.1.0. A test effect stages its shader source, registration
	            record, API manager, and host primaries. The tests confirm the lazy single scan, the
	            appended parameter configuration, the processing color info written to the
	            properties, the refusals for a failed scan, an ID collision, and an unregistered type,
	            the lookup of a created parameter by its shader key, the values read from the bound
	            parameters, the plugin state, and the render through the host entry points.
*/

#import <XCTest/XCTest.h>
#import "FxPlugStub.h"
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripRect.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripShaderEffect.h>
#import <FxGrip/FxGripTileableEffect+Parameters.h>
#import <FxGrip/FxGripAPINotifications.h>
#import <FxGrip/FxGripDictionary.h>
#import <FxGrip/FxGripCustomParameter.h>
#import <FxGrip/NSDictionary+FxGripTileableEffect.h>
#import <FxGrip/NSCoder+FxPlug.h>
#import <BEFoundation/NSCoder+AtIndex.h>
#import "FxGripParameterClassTestSupport.h"
#import "FxGripShaderTestSupport.h"

static NSString *FxGripShaderEffectTestSource(NSString *body)
{
	return [NSString stringWithFormat:@"/* FxGripShader\n%@\n*/\nfragment float4 shade() { return 0; }\n", body];
}

/*! A custom parameter class with a type of its own, as a plug-in registers one. */
@interface FxGripShaderTestCustomParameter : FxGripCustomParameter
@end

@implementation FxGripShaderTestCustomParameter

+ (nullable NSString *)parameterTypeString
{
	return @"shadertestcustom";
}

+ (FxParameterType)parameterType
{
	return (FxParameterType)7001;
}

@end

/*! Stages the shader source and the registration record, and counts source reads. */
@interface FxGripShaderTestEffect : FxGripShaderEffect
@property (nonatomic, strong) NSNotificationCenter *privateNotifier;
@property (nonatomic, copy, nullable) NSString *stagedSource;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, id> *stubPluginProperties;
@property (nonatomic, assign) BOOL stubEffectPropertiesInInfo;
@property (nonatomic, assign) NSUInteger sourceReads;
@property (nonatomic, strong, nullable) FxGripParamClassTestAPIManager *stubAPIManager;
@property (nonatomic, assign) FxColorPrimaries stubColorPrimaries;
@property (nonatomic, assign) CMTime stubFrameDuration;
@property (nonatomic, assign) CMTime stubInputStart;
@property (nonatomic, assign) CMTime stubInputDuration;
@end

@implementation FxGripShaderTestEffect

- (id)effectBase
{
	return self;
}

- (NSPriorityNotificationCenter *)notifier
{
	if (!_privateNotifier) {
		_privateNotifier = (NSNotificationCenter *)FxGripParamClassTestMakePriorityCenter();
	}
	return (NSPriorityNotificationCenter *)_privateNotifier;
}

- (NSDictionary<NSString *, id> *)pluginProperties
{
	if (_stubPluginProperties) {
		return _stubPluginProperties;
	}
	return [super pluginProperties];
}

- (BOOL)isEffectPropertiesInInfo
{
	return _stubEffectPropertiesInInfo;
}

- (NSString *)shaderSource
{
	self.sourceReads += 1;
	return self.stagedSource;
}

- (id<FxGripAPIAccessing>)apiManager
{
	if (_stubAPIManager) {
		return (id<FxGripAPIAccessing>)_stubAPIManager;
	}
	return [super apiManager];
}

- (FxColorPrimaries)colorPrimaries
{
	return self.stubColorPrimaries;
}

- (CMTime)frameDuration
{
	return self.stubFrameDuration;
}

- (CMTime)inputStartTime
{
	return self.stubInputStart;
}

- (CMTime)inputDurationTime
{
	return self.stubInputDuration;
}

@end

/*! Schedules the declared frames and one request of its own. */
@interface FxGripShaderSchedulingTestEffect : FxGripShaderTestEffect
@end

@implementation FxGripShaderSchedulingTestEffect

- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest *> * _Nullable *)inputImageRequests
		   pluginCoder:(NSCoder *)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)error
{
	FxImageTileRequest *own = [[FxImageTileRequest alloc] initWithSource:kFxImageTileRequestSourceEffectClip time:FxGripParamClassTestTime(0, 24)
														  includeFilters:NO parameterID:0];
	*inputImageRequests = [[self shaderInputRequestsWithPluginCoder:pluginCoder atTime:renderTime] arrayByAddingObject:own];
	return YES;
}

@end

/*! Sets the offsets its frames take from a value. */
@interface FxGripShaderOffsetsTestEffect : FxGripShaderTestEffect
@property (nonatomic, copy) NSArray<NSNumber *> *stagedOffsets;
@end

@implementation FxGripShaderOffsetsTestEffect

- (FxGripShaderValues *)shaderValuesAtTime:(CMTime)renderTime
{
	FxGripShaderValues *values = [super shaderValuesAtTime:renderTime];
	[values setArrayComponents:self.stagedOffsets forKey:@"offsets"];
	return values;
}

@end

/*! Renders the function its staged source names `shade`. */
@interface FxGripShaderIncludingTestEffect : FxGripShaderTestEffect
@end

@implementation FxGripShaderIncludingTestEffect

- (NSString *)shaderFragmentFunctionName
{
	return @"shade";
}

@end

/*! Sets the width of its source while it renders. */
@interface FxGripShaderPreparingTestEffect : FxGripShaderTestEffect
@property (nonatomic, strong, nullable) NSError *stagedFailure;
@end

@implementation FxGripShaderPreparingTestEffect

- (BOOL)prepareShaderValues:(FxGripShaderValues *)values
		   destinationImage:(FxImageTile *)destinationImage
			   sourceImages:(NSArray<FxImageTile *> *)sourceImages
				pluginCoder:(NSCoder *)pluginCoder
					 atTime:(CMTime)renderTime
					  error:(NSError * _Nullable *)outError
{
	[values setDouble:sourceImages.firstObject.tilePixelBounds.right forKey:@"width"];
	if (self.stagedFailure != nil && outError != NULL) {
		*outError = self.stagedFailure;
	}
	return self.stagedFailure == nil;
}

@end

/*! Names a shader file in the test bundle. */
@interface FxGripShaderResourceTestEffect : FxGripShaderEffect
@property (nonatomic, copy, nullable) NSString *stagedResourceName;
@end

@implementation FxGripShaderResourceTestEffect

- (NSString *)shaderResourceName
{
	return self.stagedResourceName;
}

@end

@interface FxGripShaderEffectTests : XCTestCase
@end

@implementation FxGripShaderEffectTests

- (FxGripShaderTestEffect *)effectWithSource:(nullable NSString *)source
{
	FxGripShaderTestEffect *effect = [[FxGripShaderTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = source;
	return effect;
}

- (NSMutableDictionary *)pluginPropertiesDictionary
{
	return [NSMutableDictionary dictionaryWithDictionary:@{
		kProPlugPlugIn_UuidProperty: @"AAAABBBB-CCCC-DDDD-EEEE-FFFF00004444",
		kProPlugPlugIn_ClassNameProperty: @"FxGripShaderTestEffect",
		kProPlugPlugIn_GroupUUIDProperty: @"44440000-FFFF-EEEE-DDDD-CCCCBBBBAAAA",
	}];
}

/*! Posts the creation notification for every record, as the creation API does once the host has created each parameter. */
- (void)createShaderParametersOfEffect:(FxGripShaderTestEffect *)effect
{
	for (NSDictionary *record in effect.shaderMetadata.allParameters) {
		[effect.notifier postNotificationName:FxGripNotifyAPI_ParameterAddName object:effect userInfo:record];
	}
}

- (FxGripParamClassTestRetrievalAPI *)stageRetrievalOnEffect:(FxGripShaderTestEffect *)effect
{
	FxGripParamClassTestAPIManager *manager = [FxGripParamClassTestAPIManager new];
	manager.paramGetAPIv6 = [FxGripParamClassTestRetrievalAPI new];
	manager.paramGetAPIv6.succeeds = YES;
	effect.stubAPIManager = manager;
	return manager.paramGetAPIv6;
}

- (NSString *)gainSource
{
	return FxGripShaderTestSource(
		@"{ parameters: [ { id: 1, type: \"float\", name: \"Gain\", key: \"gain\" } ] }",
		@"struct Uniforms { float gain; };\n"
		@"fragment float4 fxGripShaderFragment(FxGripShaderVertexOut in [[stage_in]],\n"
		@"                                     texture2d<float> source [[texture(0)]],\n"
		@"                                     constant Uniforms &uniforms [[buffer(0)]])\n"
		@"{\n"
		@"    constexpr sampler nearest(filter::nearest);\n"
		@"    float4 color = source.sample(nearest, in.texCoord);\n"
		@"    return float4(color.rgb * uniforms.gain, color.a);\n"
		@"}\n");
}

- (nullable NSData *)pluginStateOfEffect:(FxGripShaderTestEffect *)effect
{
	NSData *state = nil;
	NSError *error = nil;
	XCTAssertTrue([effect pluginState:&state atTime:FxGripParamClassTestTime(0, 1) quality:kFxQuality_HIGH error:&error], @"%@", error);
	return state;
}

- (NSString *)radiusSource
{
	return FxGripShaderEffectTestSource(
		@"{ \"colorSpace\": { \"transfer\": \"gamma\" },"
		@"  \"parameters\": [ { \"id\": 20, \"type\": \"float\", \"name\": \"Radius\", \"key\": \"radius\", \"default\": 4 } ] }");
}

#pragma mark Metadata

/*! @abstract A nil source gives no metadata, no error, and no shader parameters. */
- (void)testANilSourceGivesNoShaderParameters
{
	FxGripShaderTestEffect *effect = [self effectWithSource:nil];

	XCTAssertNil(effect.shaderMetadata);
	XCTAssertNil(effect.shaderMetadataError);
	XCTAssertEqual([effect parametersConfiguration].count, (NSUInteger)0);
	XCTAssertNil([effect shaderParameterForKey:@"radius"]);
}

/*! @abstract The base class supplies no shader source. */
- (void)testTheBaseClassSuppliesNoSource
{
	FxGripShaderEffect *effect = [[FxGripShaderEffect alloc] initWithAPIManager:(id _Nonnull)nil];

	XCTAssertNil([effect shaderResourceName]);
	XCTAssertNil([effect shaderSource]);
	XCTAssertNil(effect.shaderMetadata);
	XCTAssertNil(effect.shaderMetadataError);
}

/*! @abstract A resource name loads the shader file from the bundle that holds the subclass. */
- (void)testAResourceNameLoadsTheShaderFile
{
	FxGripShaderResourceTestEffect *effect = [[FxGripShaderResourceTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedResourceName = @"ShaderTint";

	XCTAssertTrue([[effect shaderSource] containsString:@"fragment float4 fxGripShaderFragment"]);
	XCTAssertEqualObjects([effect.shaderMetadata.parameters valueForKey:kFxGripShaderProperty_Key], (@[@"gain"]), @"%@", effect.shaderMetadataError);
	XCTAssertNotNil(effect.shaderPipeline);
}

/*! @abstract A resource name with no file reports the name and refuses parameter creation. */
- (void)testAResourceNameWithoutAFileFailsParameterCreation
{
	FxGripShaderResourceTestEffect *effect = [[FxGripShaderResourceTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedResourceName = @"NoSuchShader";
	NSError *error = nil;

	XCTAssertNil(effect.shaderMetadata);
	XCTAssertEqual(effect.shaderMetadataError.code, (NSInteger)kFxGripError_ShaderCompileFailed);
	XCTAssertTrue([effect.shaderMetadataError.localizedDescription containsString:@"NoSuchShader"]);
	XCTAssertFalse([effect addParametersWithError:&error]);
	XCTAssertEqualObjects(error, effect.shaderMetadataError);
}

/*! @abstract The source is scanned once and the metadata is reused. */
- (void)testTheSourceIsScannedOnce
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];

	FxGripShaderMetadata *first = effect.shaderMetadata;
	FxGripShaderMetadata *second = effect.shaderMetadata;
	[effect parametersConfiguration];

	XCTAssertNotNil(first);
	XCTAssertEqual(first, second);
	XCTAssertEqual(effect.sourceReads, (NSUInteger)1);
}

/*! @abstract A source that fails to scan keeps the error and gives no metadata. */
- (void)testAFailedScanKeepsItsError
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(@"{ \"parameters\": [ { \"id\": 0 } ] }")];

	XCTAssertNil(effect.shaderMetadata);
	XCTAssertEqual(effect.shaderMetadataError.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
	XCTAssertEqual([effect parametersConfiguration].count, (NSUInteger)0);
}

#pragma mark Configuration

/*! @abstract The shader parameters follow the parameters the registration record declares. */
- (void)testShaderParametersFollowTheDeclaredParameters
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	NSMutableDictionary *properties = [self pluginPropertiesDictionary];
	properties[kProPlugPlugInX_ParametersProperty] = @[@{
		kFxParameterProperty_Id: @1,
		kFxParameterProperty_Type: kFxParameterType_Toggle,
		kFxParameterProperty_Name: @"Enabled",
	}];
	effect.stubPluginProperties = properties;

	NSArray<NSDictionary *> *configuration = [effect parametersConfiguration];

	XCTAssertEqualObjects([configuration valueForKey:kFxParameterProperty_Id], (@[@1, @20]));
}

/*! @abstract A clean configuration creates the shader parameters. */
- (void)testACleanConfigurationCreatesTheShaderParameters
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	NSError *error = nil;

	[effect addParametersWithError:&error];

	XCTAssertNil(error);
	XCTAssertEqualObjects([effect configurationForParameter:20][kFxGripShaderProperty_Key], @"radius");
}

/*! @abstract A failed scan refuses parameter creation with the scan error. */
- (void)testAFailedScanRefusesParameterCreation
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(@"{ \"parameters\": [ }")];
	NSError *error = nil;

	XCTAssertFalse([effect addParametersWithError:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataMalformed);
	XCTAssertEqualObjects(error, effect.shaderMetadataError);
}

/*! @abstract A shader ID that repeats a declared plugin parameter refuses creation. */
- (void)testAnIDCollisionRefusesParameterCreation
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	NSMutableDictionary *properties = [self pluginPropertiesDictionary];
	properties[kProPlugPlugInX_ParametersProperty] = @[@{
		kFxParameterProperty_Id: @2,
		kFxParameterProperty_Type: kFxParameterType_Group,
		kFxParameterProperty_Name: @"Group",
		kFxParameterProperty_GroupParameters: @[@{
			kFxParameterProperty_Id: @20,
			kFxParameterProperty_Type: kFxParameterType_Float,
			kFxParameterProperty_Name: @"Nested",
		}],
	}];
	effect.stubPluginProperties = properties;
	NSError *error = nil;

	XCTAssertFalse([effect addParametersWithError:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
	XCTAssertTrue([error.localizedDescription containsString:@"20"]);
}

/*! @abstract A shader type with no registered parameter class refuses creation. */
- (void)testAnUnregisteredTypeRefusesParameterCreation
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ \"parameters\": [ { \"id\": 30, \"type\": \"zzzz\", \"name\": \"Unknown\" } ] }")];
	NSError *error = nil;

	XCTAssertNotNil(effect.shaderMetadata, @"a four-character type passes the hostless scan");
	XCTAssertFalse([effect addParametersWithError:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
}

/*! @abstract A shader names a registered parameter class by its type string. */
- (void)testARegisteredClassIsNamedByItsTypeString
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 30, type: \"shadertestcustom\", name: \"Custom\" } ] }")];
	[effect registerParameterType:FxGripShaderTestCustomParameter.class];
	NSError *error = nil;

	[effect addParametersWithError:&error];

	XCTAssertNil(error);
	XCTAssertEqual([effect configurationForParameter:30].parameterType, (FxParameterType)7001);
	[self createShaderParametersOfEffect:effect];
	XCTAssertTrue([(id)effect[30] isKindOfClass:FxGripShaderTestCustomParameter.class]);
}

/*! @abstract A type string no class registers fails the scan. */
- (void)testAnUnregisteredTypeStringFailsTheScan
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 30, type: \"shadertestcustom\", name: \"Custom\" } ] }")];

	XCTAssertNil(effect.shaderMetadata);
	XCTAssertEqual(effect.shaderMetadataError.code, (NSInteger)kFxGripError_ShaderMetadataInvalid);
}

#pragma mark Color space

/*! @abstract The declared transfer becomes the processing color info in the properties. */
- (void)testTheDeclaredTransferBecomesTheProcessingColorInfo
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	NSDictionary *properties = nil;
	NSError *error = nil;

	XCTAssertTrue([effect properties:&properties error:&error]);

	XCTAssertEqual(effect.desiredProcessingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_GAMMA_VIDEO);
	XCTAssertEqualObjects(properties[kFxPropertyKey_DesiredProcessingColorInfo], @(kFxImageColorInfo_RGB_GAMMA_VIDEO));
}

/*! @abstract An effect property in the registration record takes precedence over the shader. */
- (void)testTheRegistrationRecordTakesPrecedenceOverTheShader
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	NSMutableDictionary *pluginProperties = [self pluginPropertiesDictionary];
	pluginProperties[kProPlugPlugInX_EffectPropertiesProperty] = @{
		kFxPropertyKey_DesiredProcessingColorInfo: @(kFxImageColorInfo_RGB_LINEAR),
	};
	effect.stubPluginProperties = pluginProperties;
	effect.stubEffectPropertiesInInfo = YES;
	NSDictionary *properties = nil;
	NSError *error = nil;

	XCTAssertTrue([effect properties:&properties error:&error]);

	XCTAssertEqual(effect.desiredProcessingColorInfo, (FxImageColorInfo)kFxImageColorInfo_RGB_LINEAR);
}

#pragma mark Parameter lookup

/*! @abstract A created parameter is found by its shader key. */
- (void)testACreatedParameterIsFoundByItsShaderKey
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self radiusSource]];
	XCTAssertNil([effect shaderParameterForKey:@"radius"], @"no parameter exists before the host creates it");
	// The creation API posts this notification once the host has created the parameter.
	[effect.notifier postNotificationName:FxGripNotifyAPI_ParameterAddName
								   object:effect
								 userInfo:[effect.shaderMetadata parameterForKey:@"radius"]];

	id<FxGripParameter> parameter = [effect shaderParameterForKey:@"radius"];

	XCTAssertNotNil(parameter);
	XCTAssertEqual(parameter.parameterID, (FxParameterId)20);
	XCTAssertNil([effect shaderParameterForKey:@"missing"]);
}

#pragma mark Pipeline

/*! @abstract The effect adopts the coder-state render path. */
- (void)testTheEffectAdoptsTheCoderStateRenderPath
{
	FxGripShaderTestEffect *effect = [self effectWithSource:nil];

	XCTAssertTrue([effect conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]);
	XCTAssertEqualObjects([effect shaderFragmentFunctionName], kFxGripShaderFragmentFunctionName);
}

/*! @abstract Instances with the same source share one pipeline, and no metadata gives no pipeline. */
- (void)testInstancesShareOnePipelinePerSource
{
	FxGripShaderTestEffect *first = [self effectWithSource:[self gainSource]];
	FxGripShaderTestEffect *second = [self effectWithSource:[self gainSource]];

	XCTAssertNotNil(first.shaderPipeline);
	XCTAssertEqual(first.shaderPipeline, second.shaderPipeline);
	XCTAssertEqualObjects(first.shaderPipeline.fragmentFunctionName, kFxGripShaderFragmentFunctionName);
	XCTAssertNil([self effectWithSource:nil].shaderPipeline);
	XCTAssertNil([self effectWithSource:FxGripShaderEffectTestSource(@"{ \"parameters\": [ }")].shaderPipeline);
}

#pragma mark Values

/*! @abstract A value declared for the render creates no parameter and contributes nothing until a subclass sets it. */
- (void)testADeclaredValueIsNoParameter
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 1, type: \"float\", name: \"Gain\", key: \"gain\" } ], values: [ { key: \"tint\", type: \"rgb\" } ] }")];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].floatValue = 2;

	XCTAssertEqualObjects([[effect parametersConfiguration] valueForKey:kFxParameterProperty_Id], (@[@1]));
	XCTAssertNil([effect shaderParameterForKey:@"tint"]);
	XCTAssertEqualObjects([effect shaderValuesAtTime:FxGripParamClassTestTime(0, 1)].keys, (@[@"gain"]));
}

/*! @abstract Each created keyed parameter contributes its value, and a type with no scalar value contributes none. */
- (void)testEachCreatedParameterContributesItsValue
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: ["
		@"  { id: 1, type: \"float\", name: \"Gain\", key: \"gain\" },"
		@"  { id: 2, type: \"integer\", name: \"Mode\", key: \"MODE\", constant: true },"
		@"  { id: 3, type: \"toggle\", name: \"Invert\", key: \"invert\" },"
		@"  { id: 4, type: \"point\", name: \"Center\", key: \"center\" },"
		@"  { id: 5, type: \"rgb\", name: \"Tint\", key: \"tint\" },"
		@"  { id: 6, type: \"rgba\", name: \"Fill\", key: \"fill\" },"
		@"  { id: 7, type: \"switch\", name: \"Enabled\", key: \"enabled\" },"
		@"  { id: 8, type: \"string\", name: \"Label\", key: \"label\" },"
		@"  { id: 9, type: \"float\", name: \"Unbound\" },"
		@"] }")];
	[self createShaderParametersOfEffect:effect];
	// A custom parameter answers its value only once the host has reported its creation.
	[[effect shaderParameterForKey:@"enabled"] createdWithFlags:0 parentID:0];
	FxGripParamClassTestRetrievalAPI *retrieval = [self stageRetrievalOnEffect:effect];
	retrieval.floatValue = 2.5;
	retrieval.intValue = 7;
	retrieval.boolValue = YES;
	retrieval.x = 5;
	retrieval.y = 6;
	retrieval.red = 0.25;
	retrieval.green = 0.5;
	retrieval.blue = 0.75;
	retrieval.alpha = 1;
	retrieval.customValue = [FxGripDictionary dictionaryWithDictionary:@{ kCustomAPI_BoolKey: @YES }];

	FxGripShaderValues *values = [effect shaderValuesAtTime:FxGripParamClassTestTime(0, 1)];

	XCTAssertEqualObjects(values.keys, (@[@"MODE", @"center", @"enabled", @"fill", @"gain", @"invert", @"tint"]));
	XCTAssertEqualObjects([values componentsForKey:@"gain"], (@[@2.5]));
	XCTAssertEqualObjects([values componentsForKey:@"MODE"], (@[@7]));
	XCTAssertEqualObjects([values componentsForKey:@"invert"], (@[@1]));
	XCTAssertEqualObjects([values componentsForKey:@"center"], (@[@5, @6]));
	XCTAssertEqualObjects([values componentsForKey:@"tint"], (@[@0.25, @0.5, @0.75]));
	XCTAssertEqualObjects([values componentsForKey:@"fill"], (@[@0.25, @0.5, @0.75, @1]));
	XCTAssertEqualObjects([values componentsForKey:@"enabled"], (@[@1]));
}

/*! @abstract A parameter the host has not created contributes no value. */
- (void)testAnUncreatedParameterContributesNoValue
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self gainSource]];

	XCTAssertEqualObjects([effect shaderValuesAtTime:FxGripParamClassTestTime(0, 1)].keys, @[]);
}

/*! @abstract The plugin state carries the values, the host primaries, and the processing color info. */
- (void)testThePluginStateCarriesTheValuesAndColorSpace
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self gainSource]];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].floatValue = 3;
	effect.stubColorPrimaries = kFxColorPrimaries_Rec2020;
	effect.desiredProcessingColorInfo = kFxImageColorInfo_RGB_GAMMA_VIDEO;

	NSData *state = [self pluginStateOfEffect:effect];
	NSKeyedUnarchiver *unarchiver = [[NSKeyedUnarchiver alloc] initForReadingFromData:state error:NULL];
	FxGripShaderValues *values = [unarchiver decodeObjectOfClass:FxGripShaderValues.class forKey:kFxGripShaderValuesCoderKey];

	XCTAssertEqualObjects([values componentsForKey:@"gain"], (@[@3]));
	XCTAssertEqual([unarchiver decodeIntegerForKey:kFxGripShaderHostPrimariesCoderKey], (NSInteger)kFxColorPrimaries_Rec2020);
	XCTAssertEqual([unarchiver decodeIntegerForKey:kFxGripShaderColorInfoCoderKey], (NSInteger)kFxImageColorInfo_RGB_GAMMA_VIDEO);
}

#pragma mark Frames

/*! Metadata with a frame at a fixed offset, two that follow the Width control, and an image parameter. */
- (NSString *)framesSource
{
	return FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 1, type: \"integer\", name: \"Width\", key: \"width\" },"
		@"                { id: 2, type: \"imageref\", name: \"Matte\", key: \"matte\" } ],"
		@"  frames: [ { key: \"previous\", offset: -1 },"
		@"            { key: \"before\", offset: -2, offsetParameter: \"width\" },"
		@"            { key: \"after\", offset: 1, offsetParameter: \"width\" } ] }");
}

- (NSArray<FxImageTileRequest *> *)requestsOfEffect:(FxGripShaderTestEffect *)effect atFrame:(int64_t)frame
{
	NSData *state = nil;
	NSArray<FxImageTileRequest *> *requests = nil;
	NSError *error = nil;
	CMTime time = FxGripParamClassTestTime(frame, 24);
	XCTAssertTrue([effect pluginState:&state atTime:time quality:kFxQuality_HIGH error:&error], @"%@", error);
	XCTAssertTrue([effect scheduleInputs:&requests withPluginState:state atTime:time error:&error], @"%@", error);
	return requests;
}

- (NSArray<NSNumber *> *)framesOfRequests:(NSArray<FxImageTileRequest *> *)requests
{
	NSMutableArray<NSNumber *> *frames = [NSMutableArray array];
	for (FxImageTileRequest *request in requests) {
		[frames addObject:@(CMTimeGetSeconds(request.requestTime) * 24.0)];
	}
	return frames;
}

/*! @abstract The current frame, the declared frames, and the image parameters are requested in that order, at their times. */
- (void)testDeclaredFramesAreScheduledAfterTheCurrentFrame
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self framesSource]];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].intValue = 3;
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);

	NSArray<FxImageTileRequest *> *requests = [self requestsOfEffect:effect atFrame:10];

	NSArray<NSNumber *> *frames = [self framesOfRequests:requests];
	NSArray<NSNumber *> *expected = @[@10, @9, @4, @13, @10];
	XCTAssertEqual(frames.count, expected.count);
	for (NSUInteger index = 0; index < MIN(frames.count, expected.count); index++) {
		XCTAssertEqualWithAccuracy(frames[index].doubleValue, expected[index].doubleValue, 1e-9);
		BOOL isMatte = (index == 4);
		XCTAssertEqual(requests[index].parameterID, (UInt32)(isMatte ? 2 : 0));
		XCTAssertEqual(requests[index].source, isMatte ? kFxImageTileRequestSourceParameter : kFxImageTileRequestSourceEffectClip);
		XCTAssertTrue(isMatte || requests[index].includeLeadingFilters);
	}
}

/*! @abstract A shader that declares no frames keeps the host's default inputs. */
- (void)testAShaderWithoutFramesSchedulesNoInputs
{
	FxGripShaderTestEffect *effect = [self effectWithSource:[self gainSource]];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].floatValue = 1;

	XCTAssertNil([self requestsOfEffect:effect atFrame:10]);
}

/*! @abstract A subclass that schedules its own inputs starts from the declared frames. */
- (void)testASubclassExtendsTheDeclaredFrames
{
	FxGripShaderSchedulingTestEffect *effect = [[FxGripShaderSchedulingTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = FxGripShaderEffectTestSource(@"{ frames: [ { key: \"next\", offset: 1 } ] }");
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);

	NSArray<NSNumber *> *frames = [self framesOfRequests:[self requestsOfEffect:effect atFrame:10]];

	XCTAssertEqual(frames.count, (NSUInteger)3);
	XCTAssertEqualWithAccuracy(frames[1].doubleValue, 11.0, 1e-9);
	XCTAssertEqualWithAccuracy(frames[2].doubleValue, 0.0, 1e-9);
}

/*! @abstract Declared frames with no frame duration from the host fail the plugin state. */
- (void)testDeclaredFramesNeedAFrameDuration
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(@"{ frames: [ { key: \"next\", offset: 1 } ] }")];
	effect.stubFrameDuration = kCMTimeInvalid;
	NSData *state = nil;
	NSError *error = nil;

	XCTAssertFalse([effect pluginState:&state atTime:FxGripParamClassTestTime(0, 24) quality:kFxQuality_HIGH error:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderRenderFailed);
}

#pragma mark Render

/*! @abstract The host render entry point draws through the shader with the encoded values. */
- (void)testTheHostRenderDrawsThroughTheShader
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:[self gainSource]];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].floatValue = 2;
	NSData *state = [self pluginStateOfEffect:effect];
	FxRect bounds = { 0, 0, 2, 2 };
	FxImageTile *source = FxGripShaderTestFloatTile(bounds, simd_make_float4(0.25f, 0.125f, 0.5f, 1.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSError *error = nil;

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source] pluginState:state
										  atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);

	simd_float4 pixel = FxGripShaderTestPixel(destination, 1, 1);
	XCTAssertEqualWithAccuracy(pixel.x, 0.5f, 1e-6f);
	XCTAssertEqualWithAccuracy(pixel.y, 0.25f, 1e-6f);
	XCTAssertEqualWithAccuracy(pixel.z, 1.0f, 1e-6f);
	XCTAssertEqualWithAccuracy(pixel.w, 1.0f, 1e-6f);
}

/*! @abstract An effect with no shader source passes its first source image through. */
- (void)testAnEffectWithoutASourcePassesItsInputThrough
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:nil];
	NSData *state = [self pluginStateOfEffect:effect];
	FxRect bounds = { 0, 0, 2, 2 };
	FxImageTile *source = FxGripShaderTestFloatTile(bounds, simd_make_float4(0.25f, 0.125f, 0.5f, 1.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile(bounds, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSError *error = nil;

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[source] pluginState:state
										  atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);

	XCTAssertEqualWithAccuracy(FxGripShaderTestPixel(destination, 0, 0).z, 0.5f, 1e-6f);
}

/*! @abstract A shader that fails to build fails the host render with the pipeline's error. */
- (void)testAShaderThatFailsToBuildFailsTheHostRender
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(@"{}")];
	NSData *state = [self pluginStateOfEffect:effect];
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 2, 2 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSError *error = nil;

	XCTAssertFalse([effect renderDestinationImage:destination sourceImages:@[] pluginState:state
										   atTime:FxGripParamClassTestTime(0, 1) error:&error]);

	XCTAssertEqual(error.code, (NSInteger)kFxGripError_ShaderCompileFailed);
}

/*! @abstract The render binds a keyed gradient decoded from the plugin state the gradient parameter encodes. */
- (void)testTheRenderBindsAGradientFromThePluginState
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 7, type: \"gradient\", name: \"Ramp\", key: \"ramp\" } ] }")];
	effect.stagedSource = [effect.stagedSource stringByAppendingString:
		@"fragment float4 fxGripShaderFragment(texture2d<float> ramp [[texture(0)]]) { return ramp.read(uint2(1, 0)); }\n"];
	CMTime time = FxGripParamClassTestTime(0, 1);
	NSMutableData *gradient = [NSMutableData dataWithLength:sizeof(FxGripGradientHeader) + 2 * sizeof(simd_float4)];
	FxGripGradientFloat *samples = gradient.mutableBytes;
	samples->count = 2;
	samples->depth = kFxDepth_FLOAT32;
	samples->samples[1] = (FxGripFloat4){ .r = 0.25f, .g = 0.5f, .b = 0.75f, .a = 1.0f };
	NSKeyedArchiver *archiver = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
	archiver.renderTime = time;
	[archiver encodeObject:[FxGripShaderValues new] forKey:kFxGripShaderValuesCoderKey];
	[archiver encodeBytes:gradient.bytes length:gradient.length atIndex:7];
	[archiver finishEncoding];
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 2, 2 }, simd_make_float4(0.0f, 0.0f, 0.0f, 0.0f));
	NSError *error = nil;

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[] pluginState:archiver.encodedData
										  atTime:time error:&error], @"%@", error);

	simd_float4 pixel = FxGripShaderTestPixel(destination, 0, 0);
	XCTAssertEqualWithAccuracy(pixel.x, 0.25f, 1e-6f);
	XCTAssertEqualWithAccuracy(pixel.z, 0.75f, 1e-6f);
}

#pragma mark Frames by value

/*! @abstract Offsets from values give the two neighbors of a fractional offset, share equal requests, and leave the current frame out. */
- (void)testFramesTakeTheirOffsetsFromValues
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 1, type: \"float\", name: \"Offset\", key: \"offset\" } ], current: false,"
		@"  frames: [ { key: \"before\", offset: \"offset\", round: \"down\" }, { key: \"after\", offset: \"offset\", round: \"up\" }, { key: \"nearest\", offset: \"offset\" } ] }")];
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);
	[self createShaderParametersOfEffect:effect];
	FxGripParamClassTestRetrievalAPI *retrieval = [self stageRetrievalOnEffect:effect];
	effect.stubInputStart = FxGripParamClassTestTime(0, 24);
	effect.stubInputDuration = FxGripParamClassTestTime(100, 24);

	retrieval.floatValue = -2.25;
	XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:10]], (@[ @7, @8 ]));
	retrieval.floatValue = 3.0;
	XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:10]], (@[ @13 ]));
}

/*! @abstract A shutter requests the frame nearest to each of its samples, once, and an angle counts a turn as one frame. */
- (void)testAShutterFillsTheOffsetsOfTheFrames
{
	const struct { NSString *__unsafe_unretained type; NSString *__unsafe_unretained shutter; double length; NSArray *__unsafe_unretained frames; } cases[] = {
		{ @"float", @"samples: 4", 4.0, @[ @10, @9, @11, @12 ] },
		{ @"float", @"samples: 4, phase: 1", 4.0, @[ @10, @11, @12, @13, @14 ] },
		{ @"float", @"samples: 4, phase: 2", 4.0, @[ @10, @7, @8, @9 ] },
		{ @"float", @"samples: 4, phase: 3, offset: -1", 4.0, @[ @10, @11, @12, @13 ] },
		{ @"float", @"samples: 20", 2.0, @[ @10, @9, @11 ] },
		{ @"float", @"phase: 1", 8.0, @[ @10, @11, @12, @13, @14, @15, @16, @17, @18 ] },
		{ @"float", @"samples: 4", 0.0, @[ @10 ] },
		{ @"angle", @"samples: 2, phase: 1", 4.0 * M_PI, @[ @10, @11, @12 ] },
	};
	for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
		FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(([NSString stringWithFormat:
			@"{ parameters: [ { id: 1, type: \"%@\", name: \"Shutter\", key: \"open\" } ],"
			@"  values: [ { key: \"times\", type: \"float\", count: 8, shutter: { length: \"open\", %@ } } ],"
			@"  frames: [ { key: \"trail\", offset: \"times\" } ] }", cases[index].type, cases[index].shutter]))];
		XCTAssertNil(effect.shaderMetadataError);
		effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);
		[self createShaderParametersOfEffect:effect];
		[self stageRetrievalOnEffect:effect].floatValue = cases[index].length;
		XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:10]], cases[index].frames, @"case %zu", index);
	}
}

/*! @abstract With every frame outside the clip, the output keeps the clip's size from a request that loads no pixels. */
- (void)testFramesOutsideTheClipKeepTheSizeOfTheOutput
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderTestSource(
		@"{ parameters: [ { id: 1, type: \"float\", name: \"Offset\", key: \"offset\" } ], current: false,"
		@"  frames: [ { key: \"before\", offset: \"offset\", round: \"down\" }, { key: \"after\", offset: \"offset\", round: \"up\" } ] }",
		@"fragment float4 fxGripShaderFragment(texture2d<float> before [[texture(0)]]) { return before.read(uint2(0)) + float4(0.5); }\n")];
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);
	effect.stubInputStart = FxGripParamClassTestTime(48, 24);
	effect.stubInputDuration = FxGripParamClassTestTime(24, 24);
	[self createShaderParametersOfEffect:effect];
	FxGripParamClassTestRetrievalAPI *retrieval = [self stageRetrievalOnEffect:effect];

	// The clip holds the frames 48 through 71.
	const struct { double offset; NSArray *__unsafe_unretained frames; } cases[] = {
		{ -1.5, @[ @48, @49 ] }, { -2.5, @[ @47, @48 ] }, { -3.5, @[ @46, @47, @50 ] }, { 21.0, @[ @71 ] }, { 22.0, @[ @72, @50 ] },
	};
	for (size_t index = 0; index < sizeof(cases) / sizeof(cases[0]); index++) {
		retrieval.floatValue = cases[index].offset;
		XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:50]], cases[index].frames, @"offset %f", cases[index].offset);
	}

	retrieval.floatValue = -3.5;
	NSData *state = nil;
	NSError *error = nil;
	CMTime time = FxGripParamClassTestTime(50, 24);
	XCTAssertTrue([effect pluginState:&state atTime:time quality:kFxQuality_HIGH error:&error], @"%@", error);
	FxRect bounds = { 0, 0, 6, 4 };
	FxImageTile *absent = [FxImageTile stubTileWithPixelBounds:kFxRect_Empty];
	absent.imagePixelBounds = kFxRect_Empty;
	FxImageTile *clip = FxGripShaderTestFloatTile(bounds, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile(bounds, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	NSArray *sources = @[ absent, absent, clip ], *nothing = @[ absent, absent, absent ];
	FxRect rect = kFxRect_Empty;
	XCTAssertTrue([effect destinationImageRect:&rect sourceImages:sources destinationImage:destination pluginState:state atTime:time error:&error], @"%@", error);
	XCTAssertTrue(FxGripRectEqualToRect(rect, bounds), @"%d %d %d %d", rect.left, rect.bottom, rect.right, rect.top);
	XCTAssertTrue([effect sourceTileRect:&rect sourceImageIndex:2 sourceImages:sources destinationTileRect:bounds destinationImage:destination
							 pluginState:state atTime:time error:&error], @"%@", error);
	XCTAssertTrue(FxGripRectIsEmpty(rect), @"the frame is loaded for nothing");
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:nothing pluginState:state atTime:time error:&error], @"%@", error);
	XCTAssertEqual(FxGripShaderTestPixel(destination, 5, 3).x, 0.5f);

	// A host that states no times for the clip gets the request too.
	effect.stubInputDuration = kCMTimeInvalid;
	retrieval.floatValue = -1.0;
	XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:50]], (@[ @49, @50 ]));
}

- (NSArray<NSNumber *> *)wholeFramesOfRequests:(NSArray<FxImageTileRequest *> *)requests
{
	NSMutableArray<NSNumber *> *frames = [NSMutableArray array];
	for (NSNumber *frame in [self framesOfRequests:requests]) {
		[frames addObject:@(lround(frame.doubleValue))];
	}
	return frames;
}

/*! @abstract The number of offsets a value holds is the number of frames requested, and each reaches its element of the texture array. */
- (void)testAFrameCountComesFromAnArray
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderOffsetsTestEffect *effect = [[FxGripShaderOffsetsTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = FxGripShaderTestSource(
		@"{ values: [ { key: \"offsets\", type: \"float\", count: 4 } ], frames: [ { key: \"trail\", offset: \"offsets\" } ] }",
		@"fragment float4 fxGripShaderFragment(array<texture2d<float>, 4> trail [[texture(1)]])\n"
		@"{ return float4(trail[0].read(uint2(0)).r, trail[1].read(uint2(0)).r, trail[2].read(uint2(0)).r, trail[3].read(uint2(0)).r); }\n");
	XCTAssertNotNil(effect.shaderMetadata, @"%@", effect.shaderMetadataError);
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);
	effect.stagedOffsets = @[ @-3, @0, @-1 ];

	// The offset of 0 shares the request of the current frame.
	XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:10]], (@[ @10, @7, @9 ]));

	FxRect bounds = { 0, 0, 1, 1 };
	NSArray *sources = @[ FxGripShaderTestFloatTile(bounds, simd_make_float4(0.5f, 0.0f, 0.0f, 1.0f)),
						  FxGripShaderTestFloatTile(bounds, simd_make_float4(0.25f, 0.0f, 0.0f, 1.0f)),
						  FxGripShaderTestFloatTile(bounds, simd_make_float4(0.125f, 0.0f, 0.0f, 1.0f)) ];
	FxImageTile *destination = FxGripShaderTestFloatTile(bounds, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	NSError *error = nil;
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:sources pluginState:[self pluginStateOfEffect:effect]
										  atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
	XCTAssertTrue(simd_all(FxGripShaderTestPixel(destination, 0, 0) == simd_make_float4(0.25f, 0.5f, 0.125f, 0.0f)));

	effect.stagedOffsets = @[];
	XCTAssertEqualObjects([self wholeFramesOfRequests:[self requestsOfEffect:effect atFrame:10]], (@[ @10 ]));
}

/*! @abstract A frame of an image well replaces the well's request at the render time, in an effect and in a generator. */
- (void)testAFrameOfAnImageWellReplacesItsRequest
{
	NSString *source = FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 4, type: \"imageref\", name: \"Well\", key: \"well\" }, { id: 5, type: \"imageref\", name: \"Other\", key: \"other\" } ],"
		@"  frames: [ { key: \"then\", offset: -2, image: \"well\" } ] }");
	FxGripShaderTestEffect *effect = [self effectWithSource:source];
	effect.stubFrameDuration = FxGripParamClassTestTime(1, 24);
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect];
	NSArray<FxImageTileRequest *> *requests = [self requestsOfEffect:effect atFrame:10];
	XCTAssertEqualObjects([self wholeFramesOfRequests:requests], (@[ @10, @8, @10 ]));
	XCTAssertEqualObjects([requests valueForKey:@"parameterID"], (@[ @0, @4, @5 ]));

	FxGripShaderMetadata *metadata = effect.shaderMetadata;
	XCTAssertEqualObjects([metadata.frames.firstObject valueForKey:kFxGripShaderProperty_Image], @"well");
}

#pragma mark Values of a render

/*! @abstract The hook sees the tiles, its values reach the shader, and its failure fails the render. */
- (void)testPrepareShaderValuesRunsBeforeTheDraw
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderPreparingTestEffect *effect = [[FxGripShaderPreparingTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = FxGripShaderTestSource(
		@"{ values: [ { key: \"width\", type: \"float\" }, { key: \"both\", type: \"point\", from: [ \"width\", \"width\" ] } ] }",
		@"struct Uniforms { float width; float2 both; };\n"
		@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return float4(u.width, u.both, 1.0); }\n");
	FxImageTile *source = FxGripShaderTestFloatTile((FxRect){ 0, 0, 6, 2 }, simd_make_float4(0.5f, 0.0f, 0.0f, 1.0f));
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 1, 1 }, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	NSError *error = nil;
	NSData *state = [self pluginStateOfEffect:effect];

	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
	XCTAssertEqual(FxGripShaderTestPixel(destination, 0, 0).x, 6.0f);

	effect.stagedFailure = [NSError errorWithDomain:@"test" code:7 userInfo:nil];
	XCTAssertFalse([effect renderDestinationImage:destination sourceImages:@[ source ] pluginState:state atTime:FxGripParamClassTestTime(0, 1) error:&error]);
	XCTAssertEqual(error.code, (NSInteger)7);
}

/*! @abstract A value with a from list is composed in the plug-in state from the parameters it names. */
- (void)testAValueIsComposedFromParameters
{
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderEffectTestSource(
		@"{ parameters: [ { id: 1, type: \"float\", name: \"X\", key: \"x\" }, { id: 2, type: \"float\", name: \"Y\", key: \"y\" } ],"
		@"  values: [ { key: \"pair\", type: \"point\", from: [ \"x\", \"y\" ] }, { key: \"list\", type: \"float\", count: 2, from: [ \"x\", \"y\" ] } ] }")];
	[self createShaderParametersOfEffect:effect];
	[self stageRetrievalOnEffect:effect].floatValue = 3;
	NSKeyedUnarchiver *coder = [[NSKeyedUnarchiver alloc] initForReadingFromData:[self pluginStateOfEffect:effect] error:NULL];
	FxGripShaderValues *values = [coder decodeObjectOfClass:FxGripShaderValues.class forKey:kFxGripShaderValuesCoderKey];

	XCTAssertEqualObjects([values componentsForKey:@"pair"], (@[ @3, @3 ]));
	XCTAssertEqualObjects([values arrayComponentsForKey:@"list"], (@[ @3, @3 ]));
}

/*! @abstract A quoted include takes in a file of the bundle once, keeps the line numbers, and leaves a missing file to the compiler. */
- (void)testAShaderIncludesAFileOfItsBundle
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	NSString *(^including)(NSString *, NSString *) = ^(NSString *lines, NSString *result) {
		return [NSString stringWithFormat:@"/* FxGripShader\n{} */ /*\n#include \"ShaderTint.metal\"\n*/\n%@\nfragment float4 shade() { TintUniforms tint = { 0.5 }; return %@; }\n", lines, result];
	};
	FxGripShaderIncludingTestEffect *effect = [[FxGripShaderIncludingTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	effect.stagedSource = including(@"#include \"ShaderTint.metal\"\n  #  include \"ShaderTint.metal\"", @"tint.gain");
	NSError *error = nil;
	XCTAssertNotNil([effect.shaderPipeline libraryForDevice:FxGripShaderTestDevice() error:&error], @"%@", error);
	XCTAssertEqual(effect.shaderMetadata.parameters.count, (NSUInteger)0);

	FxGripShaderIncludingTestEffect *broken = [[FxGripShaderIncludingTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	broken.stagedSource = including(@"#include \"ShaderTint.metal\"", @"missing");
	XCTAssertNil([broken.shaderPipeline libraryForDevice:FxGripShaderTestDevice() error:&error]);
	XCTAssertTrue([error.localizedDescription containsString:@"program_source:6:"], @"%@", error);

	FxGripShaderIncludingTestEffect *absent = [[FxGripShaderIncludingTestEffect alloc] initWithAPIManager:(id _Nonnull)nil];
	absent.stagedSource = including(@"#include \"NoSuchFile.metal\"", @"0");
	XCTAssertNil([absent.shaderPipeline libraryForDevice:FxGripShaderTestDevice() error:&error]);
	XCTAssertTrue([error.localizedDescription containsString:@"NoSuchFile.metal"], @"%@", error);
}

/*! @abstract A histogram parameter binds ten vectors of levels that the prelude applies. */
- (void)testAHistogramBindsItsLevels
{
	XCTSkipIf(FxGripShaderTestDevice() == nil, @"No Metal device.");
	FxGripShaderTestEffect *effect = [self effectWithSource:FxGripShaderTestSource(
		@"{ parameters: [ { id: 1, type: \"histogram\", name: \"Levels\", key: \"levels\" } ] }",
		@"struct Uniforms { float4 levels[10]; };\n"
		@"fragment float4 fxGripShaderFragment(constant Uniforms &u [[buffer(0)]]) { return fxGripShaderLevels(float4(0.25, 0.5, 0.75, 1.0), u.levels); }\n")];
	[self createShaderParametersOfEffect:effect];
	FxImageTile *destination = FxGripShaderTestFloatTile((FxRect){ 0, 0, 1, 1 }, simd_make_float4(9.0f, 9.0f, 9.0f, 9.0f));
	NSError *error = nil;

	// No API answers, so every channel keeps its neutral levels.
	XCTAssertTrue([effect renderDestinationImage:destination sourceImages:@[] pluginState:[self pluginStateOfEffect:effect] atTime:FxGripParamClassTestTime(0, 1) error:&error], @"%@", error);
	simd_float4 pixel = FxGripShaderTestPixel(destination, 0, 0);
	XCTAssertLessThan(simd_length(pixel - simd_make_float4(0.25f, 0.5f, 0.75f, 1.0f)), 1e-5f);
}

@end
