/*!
	@file       FxGripMTLPipelineOptionsTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMTLPipelineOptionsTests
	@abstract   Tests the depth format and blending of cached render pipeline states.
	@discussion Introduced in FxGrip 0.1.0. The tests draw a half-transparent quad over a colored
	            target with each blend mode and compare the read-back color with the blend equation,
	            and confirm the cache keeps one state per set of options.
*/

#import <XCTest/XCTest.h>
#import <Metal/Metal.h>
#import <FxGrip/FxGripMTLDeviceCache.h>
#import <FxGrip/FxGripMTLPipelineOptions.h>

@interface FxGripMTLPipelineOptionsTests : XCTestCase
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) FxGripMTLDeviceCacheItem *item;
@property (nonatomic, strong) id<MTLLibrary> library;
@end

@implementation FxGripMTLPipelineOptionsTests

- (void)setUp
{
	[super setUp];
	self.device = MTLCreateSystemDefaultDevice();
	XCTSkipIf(self.device == nil, @"No Metal device.");
	self.item = [[FxGripMTLDeviceCacheItem alloc] initWithDevice:self.device pixelFormat:MTLPixelFormatRGBA32Float andPluginID:self.name];
	self.library = [self.device newDefaultLibraryWithBundle:[NSBundle bundleForClass:FxGripMTLDeviceCache.class] error:NULL];
	XCTAssertNotNil(self.library);
}

- (id<MTLRenderPipelineState>)stateWithOptions:(FxGripMTLPipelineOptions *)options
{
	return [self.item pipelineStateWithLibrary:self.library
								  vertexShader:@"fxGripOSCVertexShader"
								fragmentShader:@"fxGripOSCFragmentShader"
								constantValues:nil
							 specializedFormat:nil
									   options:options];
}

/*! Clears a target to background, draws fragment over it with the options, and reads the result back. */
- (simd_float4)colorOfFragment:(simd_float4)fragment over:(simd_float4)background options:(FxGripMTLPipelineOptions *)options
{
	MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float width:4 height:4 mipmapped:NO];
	descriptor.usage = MTLTextureUsageRenderTarget;
	descriptor.storageMode = MTLStorageModeManaged;
	id<MTLTexture> target = [self.device newTextureWithDescriptor:descriptor];

	MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
	pass.colorAttachments[0].texture = target;
	pass.colorAttachments[0].loadAction = MTLLoadActionClear;
	pass.colorAttachments[0].storeAction = MTLStoreActionStore;
	pass.colorAttachments[0].clearColor = MTLClearColorMake(background.x, background.y, background.z, background.w);
	pass.depthAttachment.texture = [FxGripMTLDeviceCache depthTexture:(FxRect){ 0, 0, 4, 4 }
														  pixelFormat:options.depthPixelFormat
															forDevice:self.device];

	id<MTLCommandBuffer> commandBuffer = [[self.device newCommandQueue] commandBuffer];
	id<MTLRenderCommandEncoder> encoder = [commandBuffer renderCommandEncoderWithDescriptor:pass];
	const vector_float2 corners[4] = { { 2.0f, -2.0f }, { -2.0f, -2.0f }, { 2.0f, 2.0f }, { -2.0f, 2.0f } };
	const vector_uint2 viewport = { 4, 4 };
	[encoder setRenderPipelineState:[self stateWithOptions:options]];
	[encoder setVertexBytes:corners length:sizeof(corners) atIndex:0];
	[encoder setVertexBytes:&viewport length:sizeof(viewport) atIndex:1];
	[encoder setFragmentBytes:&fragment length:sizeof(fragment) atIndex:0];
	[encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[encoder endEncoding];
	id<MTLBlitCommandEncoder> blit = [commandBuffer blitCommandEncoder];
	[blit synchronizeResource:target];
	[blit endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	XCTAssertEqual(commandBuffer.status, MTLCommandBufferStatusCompleted);

	simd_float4 color = { 0.0f, 0.0f, 0.0f, 0.0f };
	[target getBytes:&color bytesPerRow:sizeof(color) fromRegion:MTLRegionMake2D(2, 2, 1, 1) mipmapLevel:0];
	return color;
}

- (void)assertColor:(simd_float4)color equals:(simd_float4)expected
{
	for (int index = 0; index < 4; index++) {
		XCTAssertEqualWithAccuracy(color[index], expected[index], 1.0e-5, @"component %d", index);
	}
}

/*! @abstract New options hold the defaults of the methods without an options argument. */
- (void)testNewOptionsAreTheDefaults
{
	FxGripMTLPipelineOptions *options = [[FxGripMTLPipelineOptions alloc] init];
	XCTAssertEqual(options.depthPixelFormat, MTLPixelFormatDepth32Float);
	XCTAssertEqual(options.blendMode, FxGripBlendModeNone);
	XCTAssertEqual([FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeAdd].depthPixelFormat, MTLPixelFormatInvalid);
}

/*! @abstract Options compare and copy by value. */
- (void)testOptionsCompareAndCopyByValue
{
	FxGripMTLPipelineOptions *options = [FxGripMTLPipelineOptions optionsWithDepthPixelFormat:MTLPixelFormatDepth16Unorm blendMode:FxGripBlendModeAdd];
	FxGripMTLPipelineOptions *copy = [options copy];
	XCTAssertEqualObjects(copy, options);
	XCTAssertEqual(copy.hash, options.hash);
	copy.blendMode = FxGripBlendModeNone;
	XCTAssertNotEqualObjects(copy, options);
	XCTAssertNotEqualObjects(options, @"options");
}

/*! @abstract The defaults, nil, and a call without options share one state; every other set has its own. */
- (void)testTheCacheKeepsOneStatePerSetOfOptions
{
	id<MTLRenderPipelineState> plain = [self.item pipelineStateWithLibrary:self.library
															  vertexShader:@"fxGripOSCVertexShader"
															fragmentShader:@"fxGripOSCFragmentShader"
															constantValues:nil];
	XCTAssertNotNil(plain);
	XCTAssertTrue([self stateWithOptions:nil] == plain);
	XCTAssertTrue([self stateWithOptions:[[FxGripMTLPipelineOptions alloc] init]] == plain);
	XCTAssertEqual(self.item.pipelineStates.count, 1u);

	id<MTLRenderPipelineState> flat = [self stateWithOptions:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeNone]];
	id<MTLRenderPipelineState> over = [self stateWithOptions:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModePremultipliedOver]];
	XCTAssertNotNil(flat);
	XCTAssertNotNil(over);
	XCTAssertTrue(flat != plain && over != plain && over != flat);
	XCTAssertTrue([self stateWithOptions:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModePremultipliedOver]] == over);
	XCTAssertEqual(self.item.pipelineStates.count, 3u);
}

/*! @abstract Each blend mode gives the color of its blend equation. */
- (void)testBlendModesFollowTheirEquations
{
	const simd_float4 fragment = { 0.5f, 0.25f, 0.0f, 0.5f };
	const simd_float4 background = { 0.2f, 0.4f, 0.6f, 0.8f };

	[self assertColor:[self colorOfFragment:fragment over:background options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeNone]]
			   equals:fragment];
	[self assertColor:[self colorOfFragment:fragment over:background options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModePremultipliedOver]]
			   equals:(simd_float4){ 0.6f, 0.45f, 0.3f, 0.9f }];
	[self assertColor:[self colorOfFragment:fragment over:background options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeStraightOver]]
			   equals:(simd_float4){ 0.35f, 0.325f, 0.3f, 0.9f }];
	[self assertColor:[self colorOfFragment:fragment over:background options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeAdd]]
			   equals:(simd_float4){ 0.7f, 0.65f, 0.6f, 0.9f }];
	[self assertColor:[self colorOfFragment:fragment over:background options:[FxGripMTLPipelineOptions flatOptionsWithBlendMode:FxGripBlendModeMaximum]]
			   equals:simd_max(fragment, background)];
}

/*! @abstract A state with a depth format draws and blends in a pass whose depth texture has that format. */
- (void)testADepthFormatDrawsWithItsOwnDepthTexture
{
	for (NSNumber *format in @[ @(MTLPixelFormatDepth32Float), @(MTLPixelFormatDepth16Unorm) ]) {
		FxGripMTLPipelineOptions *options = [FxGripMTLPipelineOptions optionsWithDepthPixelFormat:format.unsignedIntegerValue
																						 blendMode:FxGripBlendModePremultipliedOver];
		[self assertColor:[self colorOfFragment:(simd_float4){ 0.5f, 0.0f, 0.0f, 0.5f } over:(simd_float4){ 0.0f, 1.0f, 0.0f, 1.0f } options:options]
				   equals:(simd_float4){ 0.5f, 0.5f, 0.0f, 1.0f }];
	}
}

/*! @abstract A depth texture has the requested format, and the invalid format yields none. */
- (void)testDepthTextureTakesAPixelFormat
{
	const FxRect bounds = { 0, 0, 8, 4 };
	XCTAssertEqual([FxGripMTLDeviceCache depthTexture:bounds pixelFormat:MTLPixelFormatDepth16Unorm forDevice:self.device].pixelFormat, MTLPixelFormatDepth16Unorm);
	XCTAssertNil([FxGripMTLDeviceCache depthTexture:bounds pixelFormat:MTLPixelFormatInvalid forDevice:self.device]);
}

@end
