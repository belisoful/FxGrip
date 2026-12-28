/*!
	@file       FxGripMLImageEffect.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripMLImageEffect
	@abstract   Implements the image-to-image template: source tile through a backend to destination tile.
	@discussion Introduced in FxGrip 0.1.0. renderMLFromSourceTile:toDestinationTile:atTime:error:
	            drives the pass. It reads the frame cache when enabled, runs the backend when it is
	            ready, and writes the output to the destination tile. When the backend is not ready,
	            the source is written unchanged. The default image representation is an id<MTLTexture>,
	            and the write seam blits it into the destination texture. An FxGripMLCache extension
	            loaded in loadExtensions holds the per-frame results.
*/

#import "FxGripMLImageEffect.h"
#import <IOSurface/IOSurfaceObjC.h>
#import "FxGripInferenceBridge.h"
#import "FxGripPassthroughBackend.h"
#import "FxGripInferenceRequest.h"
#import "FxGripInferenceResult.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripImageBuffer.h"
#import "FxGripFrameData.h"
#import "FxGripMLCache.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"
#import <CommonCrypto/CommonDigest.h>

static NSString *FxGripMLHexDigest(NSData *data)
{
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
	NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
	for (NSUInteger i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
		[hex appendFormat:@"%02x", digest[i]];
	}
	return hex;
}

/*! Appends a value so that two values with different content or type never read the same. Each text states
	its length, because a description leaves out where one text ends and shortens long data. */
static void FxGripMLAppendSignature(NSMutableString *signature, id value)
{
	if ([value isKindOfClass:NSString.class]) {
		[signature appendFormat:@"s%lu:%@", (unsigned long)[(NSString *)value length], value];
	} else if ([value isKindOfClass:NSNumber.class]) {
		NSNumber *number = value;
		if (CFGetTypeID((__bridge CFTypeRef)number) == CFBooleanGetTypeID()) {
			[signature appendString:number.boolValue ? @"b1;" : @"b0;"];
		} else if (CFNumberIsFloatType((__bridge CFNumberRef)number)) {
			[signature appendFormat:@"d%a;", number.doubleValue];
		} else {
			[signature appendFormat:@"i%@;", number.stringValue];
		}
	} else if ([value isKindOfClass:NSData.class]) {
		[signature appendFormat:@"x%lu:%@;", (unsigned long)[(NSData *)value length], FxGripMLHexDigest(value)];
	} else if ([value isKindOfClass:NSDate.class]) {
		[signature appendFormat:@"t%a;", [(NSDate *)value timeIntervalSinceReferenceDate]];
	} else if ([value isKindOfClass:NSArray.class]) {
		[signature appendFormat:@"a%lu(", (unsigned long)[(NSArray *)value count]];
		for (id entry in (NSArray *)value) {
			FxGripMLAppendSignature(signature, entry);
		}
		[signature appendString:@")"];
	} else if ([value isKindOfClass:NSDictionary.class]) {
		NSMutableArray<NSString *> *entries = [NSMutableArray array];
		[(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id entry, BOOL *stop) {
			NSMutableString *text = [NSMutableString string];
			FxGripMLAppendSignature(text, key);
			FxGripMLAppendSignature(text, entry);
			[entries addObject:text];
		}];
		[entries sortUsingSelector:@selector(compare:)];
		[signature appendFormat:@"m%lu(%@)", (unsigned long)entries.count, [entries componentsJoinedByString:@""]];
	} else {
		NSData *archive = nil;
		if ([value conformsToProtocol:@protocol(NSSecureCoding)]) {
			@try {
				archive = [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:NULL];
			} @catch (NSException *exception) {
				archive = nil;
			}
		}
		NSString *content = archive != nil ? FxGripMLHexDigest(archive) : [value description];
		[signature appendFormat:@"o%@:%lu:%@", NSStringFromClass([value class]), (unsigned long)content.length, content];
	}
}

static NSString * const FxGripMLCacheSignatureKey = @"__mlCacheSignature";
static NSString * const FxGripMLCacheSourceKeyPrefix = @"__mlCacheSource.";

/*! The cache key a frame's source fingerprint is stored under, beside the frame's record. */
static NSString *FxGripMLCacheSourceKey(NSInteger frameIndex)
{
	return [FxGripMLCacheSourceKeyPrefix stringByAppendingFormat:@"%ld", (long)frameIndex];
}

/*! One step of a fingerprint. Two states, or two words, that differ still differ after it. */
static inline uint64_t FxGripMLFingerprintStep(uint64_t state, uint64_t word)
{
	uint64_t product = (state ^ word) * 0x9E3779B97F4A7C15ull;
	return product ^ (product >> 32);
}

/*! A 64-bit fingerprint of rows of bytes. The gap after each row takes no part. */
static uint64_t FxGripMLFingerprintRows(uint64_t head, const uint8_t *base, size_t rowBytes, size_t stride, size_t rows)
{
	// Four lanes, because one step waits for the step before it in its lane.
	uint64_t lanes[4] = { head, head + 1, head + 2, head + 3 };
	uint64_t words[4];
	for (size_t row = 0; row < rows; row++) {
		const uint8_t *bytes = base + row * stride;
		size_t offset = 0;
		for (; offset + sizeof(words) <= rowBytes; offset += sizeof(words)) {
			memcpy(words, bytes + offset, sizeof(words));
			for (int lane = 0; lane < 4; lane++) {
				lanes[lane] = FxGripMLFingerprintStep(lanes[lane], words[lane]);
			}
		}
		if (offset < rowBytes) {
			memset(words, 0, sizeof(words));
			memcpy(words, bytes + offset, rowBytes - offset);
			for (int lane = 0; lane < 4; lane++) {
				lanes[lane] = FxGripMLFingerprintStep(lanes[lane], words[lane]);
			}
		}
	}
	for (int lane = 0; lane < 4; lane++) {
		head = FxGripMLFingerprintStep(head, lanes[lane]);
	}
	return head;
}

/*!
	@abstract	The tileable-effect template that renders one source image through an inference backend.
	@discussion	Introduced in FxGrip 0.1.0. The backend defaults to an FxGripPassthroughBackend. The
				per-frame cache stores each result so a slow model runs once per frame.
*/
@implementation FxGripMLImageEffect
{
	id<FxGripInferenceBackend> _inferenceBackend;
	NSObject *_cacheLock;
}

- (instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager
{
	self = [super initWithAPIManager:apiManager];
	if (self != nil) {
		_cacheEnabled = YES;
		_cacheLock = [NSObject.alloc init];
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_inferenceBackend);
	NARC_RELEASE(_cacheLock);
	SUPER_DEALLOC();
}

/*! Adds the FxGripMLCache extension to the inherited extensions that holds per-frame results. */
- (NSMutableArray<id<FxGripExtension>> *)loadExtensions
{
	NSMutableArray<id<FxGripExtension>> *extensions = [super loadExtensions];
	[extensions addObject:(id<FxGripExtension>)[self newMLCacheExtension]];
	return extensions;
}

#pragma mark Backend

- (id<FxGripInferenceBackend>)inferenceBackend
{
	@synchronized (self) {
		if (_inferenceBackend == nil) {
			_inferenceBackend = NARC_RETAIN([self defaultInferenceBackend]);
		}
		return NARC_RETAIN_AUTORELEASE(_inferenceBackend);
	}
}

/*! The backend used when none is set: an FxGripPassthroughBackend. A subclass overrides this. */
- (id<FxGripInferenceBackend>)defaultInferenceBackend
{
	return [FxGripPassthroughBackend backend];
}

- (void)setInferenceBackend:(nullable id<FxGripInferenceBackend>)inferenceBackend
{
	@synchronized (self) {
		if (_inferenceBackend != inferenceBackend) {
			NARC_RELEASE(_inferenceBackend);
			_inferenceBackend = NARC_RETAIN(inferenceBackend);
		}
	}
}

/*! Bridges an InferKit backend and installs it as inferenceBackend; NO leaves the backend unchanged. */
- (BOOL)useInferKitBackend:(id)inferKitBackend
{
	id<FxGripInferenceBackend> bridged = [FxGripInferenceBridge backendBridgingInferKitBackend:inferKitBackend];
	if (bridged == nil) {
		return NO;
	}
	self.inferenceBackend = bridged;
	return YES;
}

#pragma mark Overridable declarations

- (NSString *)inputImageName
{
	return @"image";
}

- (NSString *)outputImageName
{
	return @"image";
}

- (NSDictionary<NSString *, id> *)inferenceParametersAtTime:(CMTime)time
{
	return @{};
}

#pragma mark Orchestration

/*!
	@method		runInferenceForImageInput:atTime:error:
	@abstract	Builds the request from the image input and parameters, runs the backend, returns its result.
	@discussion	Introduced in FxGrip 0.1.0. Returns nil with an error when the backend is not ready. */
- (nullable FxGripInferenceResult *)runInferenceForImageInput:(id)imageInput
													  atTime:(CMTime)time
													   error:(NSError * _Nullable *)outError
{
	id<FxGripInferenceBackend> backend = self.inferenceBackend;
	if (!backend.isReady) {
		[self setError:outError code:kFxGripError_InferenceNotReady reason:@"the inference backend is not ready"];
		return nil;
	}
	NSDictionary<NSString *, id> *inputs = @{ self.inputImageName: imageInput };
	NSDictionary<NSString *, id> *parameters = [self inferenceParametersAtTime:time] ?: @{};
	FxGripInferenceRequest *request = [FxGripInferenceRequest requestWithInputs:inputs parameters:parameters];
	return [backend runInferenceForRequest:request error:outError];
}

/*!
	@method		renderMLFromSourceTile:toDestinationTile:atTime:error:
	@abstract	The full pass: source tile to image input to backend to image output to destination tile.
	@discussion	Introduced in FxGrip 0.1.0. When cacheEnabled, an output stored for the frame and the
				same source pixels is written and the pass returns. When the backend is ready, its
				output is written and cached. When the backend is not ready, the source image is
				written unchanged. */
- (BOOL)renderMLFromSourceTile:(nullable FxImageTile *)sourceTile
			 toDestinationTile:(nullable FxImageTile *)destinationTile
						atTime:(CMTime)time
						 error:(NSError * _Nullable *)outError
{
	id imageInput = [self imageInputForSourceTile:sourceTile atTime:time error:outError];
	if (imageInput == nil) {
		return NO;
	}

	NSInteger frameIndex = 0;
	NSString *source = self.cacheEnabled ? [self cacheSourceFingerprintForTile:sourceTile] : nil;
	if (source != nil) {
		frameIndex = [self cacheFrameIndexForTime:time];
		[self invalidateCacheIfSignatureChanged:[self cacheSignatureForParametersAtTime:time]];
		id<MTLDevice> device = [self renderDeviceForTile:destinationTile imageInput:imageInput];
		id cached = [self cachedOutputForFrameIndex:frameIndex source:source device:device];
		if (cached != nil) {
			return [self writeImageOutput:cached toDestinationTile:destinationTile atTime:time error:outError];
		}
	}

	id output = nil;
	BOOL ranInference = NO;
	if (self.inferenceBackend.isReady) {
		FxGripInferenceResult *result = [self runInferenceForImageInput:imageInput atTime:time error:outError];
		if (result == nil) {
			return NO;
		}
		output = [result outputForKey:self.outputImageName];
		if (output == nil) {
			NSString *reason = [NSString stringWithFormat:@"the backend produced no '%@' output", self.outputImageName];
			[self setError:outError code:kFxGripError_InferenceBackendFailure reason:reason];
			return NO;
		}
		ranInference = YES;
	} else {
		// The model is not ready; show the source unchanged rather than failing the render.
		output = imageInput;
	}

	if (source != nil && ranInference) {
		[self storeOutput:output forFrameIndex:frameIndex source:source];
	}
	return [self writeImageOutput:output toDestinationTile:destinationTile atTime:time error:outError];
}

/*! The device a cached output is reconstructed for: the tile's device, else the input texture's. */
- (nullable id<MTLDevice>)renderDeviceForTile:(nullable FxImageTile *)tile imageInput:(id)imageInput
{
	if (tile != nil && tile.device != nil) {
		return tile.device;
	}
	if ([imageInput conformsToProtocol:@protocol(MTLTexture)]) {
		return [(id<MTLTexture>)imageInput device];
	}
	return nil;
}

#pragma mark Cache seams

/*! The cache key for a frame: the render time normalized to a 600 timescale. Invalid time maps to 0. */
- (NSInteger)cacheFrameIndexForTime:(CMTime)time
{
	if (!CMTIME_IS_VALID(time)) {
		return 0;
	}
	CMTime canonical = CMTimeConvertScale(time, 600, kCMTimeRoundingMethod_Default);
	return (NSInteger)canonical.value;
}

/*! The cache-validity signature: the backend identifier and the frame's parameters. Numbers keep their exact
	value, and data and coded objects count by a digest of their content. */
- (NSString *)cacheSignatureForParametersAtTime:(CMTime)time
{
	NSDictionary<NSString *, id> *parameters = [self inferenceParametersAtTime:time] ?: @{};
	NSMutableString *signature = [NSMutableString stringWithFormat:@"%@|", self.inferenceBackend.backendIdentifier];
	FxGripMLAppendSignature(signature, parameters);
	return signature;
}

/*! A fingerprint of the tile's bounds, layout, and pixels: empty without a tile, nil for a tile the
	CPU cannot read. */
- (nullable NSString *)cacheSourceFingerprintForTile:(nullable FxImageTile *)tile
{
	if (tile == nil) {
		return @"";
	}
	IOSurface *surface = tile.ioSurface;
	if (surface == nil || surface.planeCount > 1 || surface.elementWidth != 1 || surface.elementHeight != 1) {
		return nil;
	}
	FxRect image = tile.imagePixelBounds;
	FxRect part = tile.tilePixelBounds;
	const int64_t layout[] = {
		surface.width, surface.height, surface.pixelFormat,
		image.left, image.bottom, image.right, image.top,
		part.left, part.bottom, part.right, part.top,
	};
	uint64_t head = 1;
	for (size_t i = 0; i < sizeof(layout) / sizeof(layout[0]); i++) {
		head = FxGripMLFingerprintStep(head, (uint64_t)layout[i]);
	}
	if ([surface lockWithOptions:kIOSurfaceLockReadOnly seed:NULL] != kIOReturnSuccess) {
		return nil;
	}
	head = FxGripMLFingerprintRows(head, surface.baseAddress, (size_t)(surface.width * surface.bytesPerElement),
								   (size_t)surface.bytesPerRow, (size_t)surface.height);
	[surface unlockWithOptions:kIOSurfaceLockReadOnly seed:NULL];
	return [NSString stringWithFormat:@"%016llx", (unsigned long long)head];
}

/*! The output cached for a frame when it was made from this source, else nil. A record with no
	fingerprint comes from an older FxGrip and is a miss for a render with a source. */
- (nullable id)cachedOutputForFrameIndex:(NSInteger)index source:(NSString *)source device:(nullable id<MTLDevice>)device
{
	// The first read of the store may call the host, so it comes before the lock.
	FxGripFrameData *cache = self.mlCacheData;
	@synchronized (_cacheLock) {
		NSString *stored = [cache objectForKey:FxGripMLCacheSourceKey(index)] ?: @"";
		if (![stored isEqual:source]) {
			return nil;
		}
		return [self cachedOutputForFrameIndex:index device:device];
	}
}

/*! Stores a frame's output with the fingerprint of its source. The two change together, so a render
	of another source at the same frame never finds one with the other. */
- (void)storeOutput:(id)output forFrameIndex:(NSInteger)index source:(NSString *)source
{
	FxGripFrameData *cache = self.mlCacheData;
	NSString *key = FxGripMLCacheSourceKey(index);
	@synchronized (_cacheLock) {
		[cache removeRecordAtIndex:index];
		[self storeOutput:output forFrameIndex:index];
		if (source.length > 0) {
			[cache setObject:source forKey:key];
		} else {
			[cache removeObjectForKey:key];
		}
	}
}

/*! The cached output for a frame rebuilt as a texture for device, or nil on a miss. */
- (nullable id)cachedOutputForFrameIndex:(NSInteger)index device:(nullable id<MTLDevice>)device
{
	if (device == nil) {
		return nil;
	}
	NSObject<NSSecureCoding, NSCopying> *record = [self.mlCacheData recordAtIndex:index];
	if (![record isKindOfClass:FxGripImageBuffer.class]) {
		return nil;
	}
	return [(FxGripImageBuffer *)record newTextureWithDevice:device];
}

/*! Stores an output texture for a frame as an FxGripImageBuffer copy in the cache. */
- (void)storeOutput:(id)output forFrameIndex:(NSInteger)index
{
	if (![output conformsToProtocol:@protocol(MTLTexture)]) {
		return;
	}
	FxGripFrameData *cache = self.mlCacheData;
	if (cache == nil) {
		return;
	}
	FxGripImageBuffer *buffer = [FxGripImageBuffer bufferWithTexture:(id<MTLTexture>)output
														compression:FxGripCompressionNone];
	if (buffer != nil) {
		[cache setRecord:buffer atIndex:index];
	}
}

/*! Clears every cached frame when signature differs from the stored one, then records signature. */
- (void)invalidateCacheIfSignatureChanged:(NSString *)signature
{
	FxGripFrameData *cache = self.mlCacheData;
	if (cache == nil) {
		return;
	}
	NSString *stored = [cache objectForKey:FxGripMLCacheSignatureKey];
	if (stored != nil && [stored isEqualToString:signature]) {
		return;
	}
	for (NSNumber *frameIndex in [cache.frameIndexes copy]) {
		[cache removeRecordAtIndex:frameIndex.integerValue];
		[cache removeObjectForKey:FxGripMLCacheSourceKey(frameIndex.integerValue)];
	}
	[cache setObject:signature forKey:FxGripMLCacheSignatureKey];
}

#pragma mark Coder state

/*! The ML pass encodes no state of its own. */
- (BOOL)pluginCoder:(NSCoder * _Nonnull)coder
			 atTime:(CMTime)renderTime
			quality:(FxQuality)qualityLevel
			  error:(NSError * _Nullable *)outError
{
	return YES;
}

/*! Keeps the base's bounds, the union of the sources. */
- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
				sourceImages:(NSArray<FxImageTile *> *)sourceImages
			destinationImage:(nonnull FxImageTile *)destinationImage
				 pluginCoder:(NSCoder * _Nonnull)pluginCoder
					  atTime:(CMTime)renderTime
					   error:(NSError * _Nullable *)outError
{
	return YES;
}

/*! Keeps the base's region, which matches the destination tile. */
- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
	  sourceImageIndex:(NSUInteger)sourceImageIndex
		  sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
	  destinationImage:(FxImageTile *)destinationImage
		   pluginCoder:(NSCoder * _Nonnull)pluginCoder
				atTime:(CMTime)renderTime
				 error:(NSError * _Nullable *)outError
{
	return YES;
}

/*! The FxGrip render entry point. Runs the ML pass on the first source tile. */
- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
				  sourceImages:(NSArray<FxImageTile *> *)sourceImages
				   pluginCoder:(NSCoder *)pluginCoder
						atTime:(CMTime)renderTime
						 error:(NSError * _Nullable *)outError
{
	return [self renderMLFromSourceTile:sourceImages.firstObject
					 toDestinationTile:destinationImage
								atTime:renderTime
								 error:outError];
}

#pragma mark Metal pre/post seams

/*! The backend's image input from the source tile: the tile's Metal texture. nil on failure. */
- (nullable id)imageInputForSourceTile:(nullable FxImageTile *)sourceTile
								atTime:(CMTime)time
								 error:(NSError * _Nullable *)outError
{
	if (sourceTile == nil) {
		[self setError:outError code:kFxGripError_InferenceMissingInput reason:@"no source tile to read"];
		return nil;
	}
	id<MTLTexture> texture = [sourceTile metalTextureForDevice:sourceTile.device];
	if (texture == nil) {
		[self setError:outError code:kFxGripError_InferenceBackendFailure reason:@"the source tile has no Metal texture"];
		return nil;
	}
	return texture;
}

/*!
	@method		writeImageOutput:toDestinationTile:atTime:error:
	@abstract	Blits the output Metal texture into the destination tile's texture.
	@discussion	Introduced in FxGrip 0.1.0. Returns NO with an error when the output is not a Metal
				texture, the destination tile is missing, or no command queue is available. When the
				output and destination textures are the same, the write is a no-op. */
- (BOOL)writeImageOutput:(id)output
	   toDestinationTile:(nullable FxImageTile *)destinationTile
				  atTime:(CMTime)time
				   error:(NSError * _Nullable *)outError
{
	if (![output conformsToProtocol:@protocol(MTLTexture)]) {
		[self setError:outError code:kFxGripError_InferenceBackendFailure reason:@"the output is not a Metal texture"];
		return NO;
	}
	if (destinationTile == nil) {
		[self setError:outError code:kFxGripError_InferenceMissingInput reason:@"no destination tile to write"];
		return NO;
	}
	id<MTLTexture> outputTexture = (id<MTLTexture>)output;
	id<MTLTexture> destinationTexture = [destinationTile metalTextureForDevice:destinationTile.device];
	if (destinationTexture == nil) {
		[self setError:outError code:kFxGripError_InferenceBackendFailure reason:@"the destination tile has no Metal texture"];
		return NO;
	}
	if (outputTexture == destinationTexture) {
		return YES;
	}

	FxGripMTLDeviceCache *deviceCache = FxGripMTLDeviceCache.deviceCache;
	id<MTLCommandQueue> commandQueue = [FxGripMTLDeviceCache commandQueueForImageTile:destinationTile
																			 pluginID:self.pluginUUID];
	if (commandQueue == nil) {
		[self setError:outError code:kFxGripError_InferenceBackendFailure reason:@"no command queue for the destination tile"];
		return NO;
	}
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	id<MTLBlitCommandEncoder> blit = [commandBuffer blitCommandEncoder];
	MTLSize size = MTLSizeMake(MIN(outputTexture.width, destinationTexture.width),
							   MIN(outputTexture.height, destinationTexture.height),
							   1);
	[blit copyFromTexture:outputTexture
			  sourceSlice:0
			  sourceLevel:0
			 sourceOrigin:MTLOriginMake(0, 0, 0)
			   sourceSize:size
				toTexture:destinationTexture
		 destinationSlice:0
		 destinationLevel:0
		destinationOrigin:MTLOriginMake(0, 0, 0)];
	[blit endEncoding];
	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	[deviceCache returnCommandQueueToCache:commandQueue];
	return YES;
}

#pragma mark Helpers

/*! Fills outError with an FxGrip-domain error carrying code and reason. */
- (void)setError:(NSError * _Nullable *)outError code:(NSInteger)code reason:(NSString *)reason
{
	if (outError != NULL) {
		*outError = [NSError errorWithDomain:FxGripPlugErrorDomain
										code:code
									userInfo:@{ NSLocalizedDescriptionKey: reason }];
	}
}

@end
