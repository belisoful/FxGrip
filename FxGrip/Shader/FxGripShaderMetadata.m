/*!
	@file       FxGripShaderMetadata.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-29
	@header     FxGripShaderMetadata
	@abstract   Implements the shader metadata scanner: block discovery, JSON5 parsing, and validation.
	@discussion Introduced in FxGrip 0.1.0. The scanner locates each sentinel block, parses its body,
	            and hands the object to a private validator. The validator merges the blocks, checks
	            each parameter record, indexes the records by ID and by key, and resolves the color
	            space. The first failure stops the scan and reports the failing block's line.
*/

#import "FxGripShaderMetadata.h"
#import "FxGripShaderPipeline.h"
#import "FxGripParameterUtility.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

NSString * const FxGripShaderMetadataErrorLineKey = @"FxGripShaderMetadataErrorLine";

static NSError *FxGripShaderMetadataError(NSInteger code, NSUInteger line, NSString *reason, NSError *underlying)
{
	NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
	userInfo[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"Shader metadata at line %lu: %@", (unsigned long)line, reason];
	userInfo[NSLocalizedFailureReasonErrorKey] = reason;
	userInfo[FxGripShaderMetadataErrorLineKey] = @(line);
	if (underlying != nil) {
		userInfo[NSUnderlyingErrorKey] = underlying;
	}
	return [NSError errorWithDomain:FxGripPlugErrorDomain code:code userInfo:userInfo];
}

static NSRegularExpression *FxGripShaderBlockOpener(void)
{
	static NSRegularExpression *opener = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *pattern = [NSString stringWithFormat:@"^[ \\t]*/\\*!?[ \\t]*%@\\b", kFxGripShaderBlockSentinel];
		opener = NARC_RETAIN([NSRegularExpression regularExpressionWithPattern:pattern
																	   options:NSRegularExpressionAnchorsMatchLines
																		 error:NULL]);
	});
	return opener;
}

static NSRegularExpression *FxGripShaderIdentifierPattern(void)
{
	static NSRegularExpression *identifier = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		identifier = NARC_RETAIN([NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z_][A-Za-z0-9_]*$"
																		  options:0
																			error:NULL]);
	});
	return identifier;
}

/*! The number of line breaks from one location to a later one. */
static NSUInteger FxGripShaderLineBreaks(NSString *source, NSUInteger from, NSUInteger to)
{
	NSUInteger count = 0;
	NSRange search = NSMakeRange(from, to - from);
	NSRange found = [source rangeOfString:@"\n" options:NSLiteralSearch range:search];
	while (found.location != NSNotFound) {
		count += 1;
		search = NSMakeRange(NSMaxRange(found), to - NSMaxRange(found));
		found = [source rangeOfString:@"\n" options:NSLiteralSearch range:search];
	}
	return count;
}

static BOOL FxGripShaderIsBoolean(id value)
{
	return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID();
}

static BOOL FxGripShaderIntegerValue(id value, long long *outValue)
{
	if (![value isKindOfClass:NSNumber.class] || FxGripShaderIsBoolean(value)) {
		return NO;
	}
	double number = [(NSNumber *)value doubleValue];
	if (!isfinite(number) || number != floor(number)) {
		return NO;
	}
	*outValue = [(NSNumber *)value longLongValue];
	return YES;
}

static FxParameterType FxGripShaderResolvedType(id value)
{
	if (FxGripShaderIsBoolean(value)) {
		return FxParameterType_None;
	}
	if ([value isKindOfClass:NSNumber.class]) {
		return [(NSNumber *)value intValue];
	}
	if ([value isKindOfClass:NSString.class]) {
		return [FxGripParameterUtility parameterTypeFromString:value];
	}
	return FxParameterType_None;
}

/*! The numbers of a color default written as an array, or as text with spaces or commas; nil for any other value. */
static NSArray<NSNumber *> *FxGripShaderColorNumbers(id value)
{
	NSArray *entries = value;
	if ([value isKindOfClass:NSString.class]) {
		NSMutableCharacterSet *separators = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
		[separators addCharactersInString:@","];
		NSMutableArray<NSNumber *> *numbers = [NSMutableArray array];
		for (NSString *part in [(NSString *)value componentsSeparatedByCharactersInSet:separators]) {
			double number = 0.0;
			NSScanner *scanner = [NSScanner scannerWithString:part];
			if (part.length == 0) {
				continue;
			}
			if (![scanner scanDouble:&number] || !scanner.atEnd) {
				return nil;
			}
			[numbers addObject:@(number)];
		}
		entries = numbers;
	}
	if (![entries isKindOfClass:NSArray.class] || entries.count < 3 || entries.count > 4) {
		return nil;
	}
	for (id entry in entries) {
		if (![entry isKindOfClass:NSNumber.class] || FxGripShaderIsBoolean(entry)) {
			return nil;
		}
	}
	return entries;
}

/*! Gives an rgb or rgba record written with an array, with text, or with the channels in the record itself the
	default object the parameter classes read. Any other record stays as it is. */
static void FxGripShaderResolveColorDefault(NSMutableDictionary *record)
{
	FxParameterType type = FxGripShaderResolvedType(record[kFxParameterProperty_Type]);
	if (type != FxParameterType_RGB && type != FxParameterType_RGBA) {
		return;
	}
	NSArray<NSString *> *channels = @[kFxParameterProperty_Red, kFxParameterProperty_Green, kFxParameterProperty_Blue, kFxParameterProperty_Alpha];
	NSMutableDictionary *color = [NSMutableDictionary dictionary];
	id declared = record[kFxParameterProperty_Default];
	if (declared == nil) {
		for (NSString *channel in channels) {
			color[channel] = record[channel];
			[record removeObjectForKey:channel];
		}
	} else {
		NSArray<NSNumber *> *numbers = FxGripShaderColorNumbers(declared);
		for (NSUInteger index = 0; index < numbers.count; index++) {
			color[channels[index]] = numbers[index];
		}
	}
	if (color.count == 0) {
		return;
	}
	if (record[kFxParameterProperty_ColorSpace] != nil) {
		color[kFxParameterProperty_ColorSpace] = record[kFxParameterProperty_ColorSpace];
	}
	record[kFxParameterProperty_Default] = NARC_AUTORELEASE([color copy]);
}

/*! The records with each name the resolver answers replaced by its type number and each color default as an
	object, at every depth. An entry the validator refuses stays as it is. */
static id FxGripShaderResolvedRecords(id records, FxGripShaderTypeResolver resolver)
{
	if (![records isKindOfClass:NSArray.class]) {
		return records;
	}
	NSMutableArray *resolved = [NSMutableArray arrayWithCapacity:[(NSArray *)records count]];
	for (id entry in (NSArray *)records) {
		if (![entry isKindOfClass:NSDictionary.class]) {
			[resolved addObject:entry];
			continue;
		}
		NSMutableDictionary *record = NARC_AUTORELEASE([(NSDictionary *)entry mutableCopy]);
		NSString *name = record[kFxParameterProperty_Type];
		if (resolver != nil && [name isKindOfClass:NSString.class] && FxGripParameterUtility.parameterTypes[name.lowercaseString] == nil) {
			FxParameterType type = resolver(name);
			if (type != FxParameterType_None) {
				record[kFxParameterProperty_Type] = @(type);
			}
		}
		FxGripShaderResolveColorDefault(record);
		id children = record[kFxParameterProperty_GroupParameters];
		if (children != nil) {
			record[kFxParameterProperty_GroupParameters] = FxGripShaderResolvedRecords(children, resolver);
		}
		[resolved addObject:NARC_AUTORELEASE([record copy])];
	}
	return resolved;
}

static BOOL FxGripShaderTypeIsDiscrete(FxParameterType type)
{
	switch (type) {
		case FxParameterType_Int:
		case FxParameterType_Toggle:
		case FxParameterType_Menu:
		case FxParameterType_Switch:
			return YES;
		default:
			return NO;
	}
}

static BOOL FxGripShaderTypeIsContinuous(FxParameterType type)
{
	switch (type) {
		case FxParameterType_Float:
		case FxParameterType_Percent:
		case FxParameterType_Angle:
		case FxParameterType_RGB:
		case FxParameterType_RGBA:
		case FxParameterType_Point:
			return YES;
		default:
			return NO;
	}
}

#pragma mark - Validator

/*! Merges metadata blocks and validates them, accumulating the parameter indexes. */
@interface FxGripShaderMetadataValidator : NSObject
@property (nonatomic, readonly) NSMutableDictionary<NSString *, id> *properties;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSNumber *> *propertyLines;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *parameters;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *allParameters;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *values;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSDictionary *> *valuesByKey;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *valueLines;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *frames;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSDictionary *> *framesByKey;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *frameLines;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *placements;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *placementLines;
@property (nonatomic, readonly) NSMutableArray<NSDictionary *> *drawAreas;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *drawAreaLines;
@property (nonatomic, readonly) NSMutableArray<NSString *> *textureKeys;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *textureLines;
@property (nonatomic, readonly) NSMutableArray<NSString *> *bufferKeys;
@property (nonatomic, readonly) NSMutableArray<NSNumber *> *bufferLines;
@property (nonatomic, readonly) NSMutableSet<NSString *> *resourceKeys;
@property (nonatomic, readonly) NSMutableDictionary<NSNumber *, NSDictionary *> *parametersByID;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSDictionary *> *parametersByKey;
@property (nonatomic, assign) FxImageColorInfo processingColorInfo;
@property (nonatomic, assign) FxGripShaderPrimaries primaries;
@end

@implementation FxGripShaderMetadataValidator

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_properties = [NSMutableDictionary new];
		_propertyLines = [NSMutableDictionary new];
		_parameters = [NSMutableArray new];
		_allParameters = [NSMutableArray new];
		_values = [NSMutableArray new];
		_valuesByKey = [NSMutableDictionary new];
		_valueLines = [NSMutableArray new];
		_frames = [NSMutableArray new];
		_framesByKey = [NSMutableDictionary new];
		_frameLines = [NSMutableArray new];
		_placements = [NSMutableArray new];
		_placementLines = [NSMutableArray new];
		_drawAreas = [NSMutableArray new];
		_drawAreaLines = [NSMutableArray new];
		_textureKeys = [NSMutableArray new];
		_textureLines = [NSMutableArray new];
		_bufferKeys = [NSMutableArray new];
		_bufferLines = [NSMutableArray new];
		_resourceKeys = [NSMutableSet new];
		_parametersByID = [NSMutableDictionary new];
		_parametersByKey = [NSMutableDictionary new];
		_processingColorInfo = kFxImageColorInfo_RGB_LINEAR;
		_primaries = FxGripShaderPrimariesHost;
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_properties);
	NARC_RELEASE(_propertyLines);
	NARC_RELEASE(_parameters);
	NARC_RELEASE(_allParameters);
	NARC_RELEASE(_values);
	NARC_RELEASE(_valuesByKey);
	NARC_RELEASE(_valueLines);
	NARC_RELEASE(_frames);
	NARC_RELEASE(_framesByKey);
	NARC_RELEASE(_frameLines);
	NARC_RELEASE(_placements);
	NARC_RELEASE(_placementLines);
	NARC_RELEASE(_drawAreas);
	NARC_RELEASE(_drawAreaLines);
	NARC_RELEASE(_textureKeys);
	NARC_RELEASE(_textureLines);
	NARC_RELEASE(_bufferKeys);
	NARC_RELEASE(_bufferLines);
	NARC_RELEASE(_resourceKeys);
	NARC_RELEASE(_parametersByID);
	NARC_RELEASE(_parametersByKey);
	SUPER_DEALLOC();
}

- (nullable NSError *)addBlock:(NSDictionary<NSString *, id> *)block
				  typeResolver:(nullable FxGripShaderTypeResolver)typeResolver
						  line:(NSUInteger)line
{
	NSDictionary<NSString *, NSArray<NSMutableArray *> *> *lists = @{
		kFxGripShaderProperty_Values: @[self.values, self.valueLines],
		kFxGripShaderProperty_Frames: @[self.frames, self.frameLines],
		kFxGripShaderProperty_Placements: @[self.placements, self.placementLines],
		kFxGripShaderProperty_DrawAreas: @[self.drawAreas, self.drawAreaLines],
		kFxGripShaderProperty_Textures: @[self.textureKeys, self.textureLines],
		kFxGripShaderProperty_Buffers: @[self.bufferKeys, self.bufferLines],
	};
	for (NSString *name in block) {
		id value = block[name];
		if ([name isEqualToString:kFxGripShaderProperty_Parameters]) {
			NSError *failure = [self addParameterList:FxGripShaderResolvedRecords(value, typeResolver)
											   toList:self.parameters
												 line:line];
			if (failure != nil) {
				return failure;
			}
			continue;
		}
		// These records are checked against the parameters and values of every block, so they wait for the last one.
		NSArray<NSMutableArray *> *list = lists[name];
		if (list != nil) {
			if (![value isKindOfClass:NSArray.class]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"\"%@\" must be an array.", name]];
			}
			for (id entry in (NSArray *)value) {
				[list[0] addObject:entry];
				[list[1] addObject:@(line)];
			}
			continue;
		}
		if (self.properties[name] != nil) {
			return FxGripShaderMetadataError(kFxGripError_ShaderMetadataInvalid, line,
				[NSString stringWithFormat:@"\"%@\" is declared in more than one block.", name], nil);
		}
		self.properties[name] = value;
		self.propertyLines[name] = @(line);
	}
	return nil;
}

- (nullable NSError *)addParameterList:(id)list toList:(nullable NSMutableArray *)destination line:(NSUInteger)line
{
	if (![list isKindOfClass:NSArray.class]) {
		return FxGripShaderMetadataError(kFxGripError_ShaderMetadataInvalid, line, @"\"parameters\" must be an array.", nil);
	}
	NSUInteger index = 0;
	for (id entry in (NSArray *)list) {
		NSError *failure = [self addParameter:entry index:index line:line];
		if (failure != nil) {
			return failure;
		}
		[destination addObject:entry];
		index += 1;
	}
	return nil;
}

- (nullable NSError *)addParameter:(id)entry index:(NSUInteger)index line:(NSUInteger)line
{
	if (![entry isKindOfClass:NSDictionary.class]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the parameter at index %lu is not an object.", (unsigned long)index]];
	}
	NSDictionary *parameter = entry;

	long long parameterID = 0;
	if (!FxGripShaderIntegerValue(parameter[kFxParameterProperty_Id], &parameterID)
		|| parameterID < 1 || parameterID > kFxGripShaderParameterIdMaximum) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the parameter at index %lu needs an integer \"id\" from 1 through %d.",
												(unsigned long)index, kFxGripShaderParameterIdMaximum]];
	}
	NSString *label = [NSString stringWithFormat:@"parameter %lld", parameterID];
	if (self.parametersByID[@(parameterID)] != nil) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ repeats an \"id\".", label]];
	}

	FxParameterType type = FxGripShaderResolvedType(parameter[kFxParameterProperty_Type]);
	if (type == FxParameterType_None) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"type\" that names a parameter type.", label]];
	}
	if (![parameter[kFxParameterProperty_Name] isKindOfClass:NSString.class]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a string \"name\".", label]];
	}

	NSError *failure = [self validateBindingOfParameter:parameter type:type label:label line:line];
	if (failure == nil) {
		failure = [self validateColorDefaultOfParameter:parameter type:type label:label line:line];
	}
	if (failure != nil) {
		return failure;
	}

	self.parametersByID[@(parameterID)] = parameter;
	NSString *key = parameter[kFxGripShaderProperty_Key];
	if (key != nil) {
		self.parametersByKey[key] = parameter;
	}
	[self.allParameters addObject:parameter];

	return [self addChildrenOfParameter:parameter type:type label:label line:line];
}

/*! Checks the values of every block once all the parameter keys are known. */
- (nullable NSError *)validateValues
{
	NSUInteger index = 0;
	for (id entry in self.values) {
		NSUInteger line = self.valueLines[index].unsignedIntegerValue;
		if (![entry isKindOfClass:NSDictionary.class]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the value at index %lu is not an object.", (unsigned long)index]];
		}
		NSDictionary *value = entry;
		NSString *key = value[kFxGripShaderProperty_Key];
		if (key == nil) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the value at index %lu needs a \"key\".", (unsigned long)index]];
		}
		NSString *label = [NSString stringWithFormat:@"value \"%@\"", key];
		FxParameterType type = FxGripShaderResolvedType(value[kFxParameterProperty_Type]);
		if (FxGripShaderComponentCountForType(type) == 0) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"type\" that holds numbers.", label]];
		}
		NSError *failure = [self validateBindingOfParameter:value type:type label:label line:line];
		if (failure == nil) {
			failure = [self validateCountOfValue:value label:label line:line];
		}
		if (failure != nil) {
			return failure;
		}
		self.valuesByKey[key] = value;
		index += 1;
	}
	return nil;
}

- (nullable NSError *)validateCountOfValue:(NSDictionary *)value label:(NSString *)label line:(NSUInteger)line
{
	id count = value[kFxGripShaderProperty_Count];
	if (count == nil) {
		return nil;
	}
	long long number = 0;
	if (!FxGripShaderIntegerValue(count, &number) || number < 1 || number > kFxGripShaderElementLimit) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"count\" that is an integer from 1 through %d.", label, kFxGripShaderElementLimit]];
	}
	if ([value[kFxGripShaderProperty_Constant] boolValue] || [value[kFxGripShaderProperty_PixelUnits] boolValue]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ is an array, which takes neither \"constant\" nor \"pixelUnits\".", label]];
	}
	return nil;
}

/*! Checks the shutter of an array value. */
- (nullable NSError *)validateShutterOfValue:(NSDictionary *)value label:(NSString *)label line:(NSUInteger)line
{
	id shutter = value[kFxGripShaderProperty_Shutter];
	if (shutter == nil) {
		return nil;
	}
	if (FxGripShaderResolvedType(value[kFxParameterProperty_Type]) != FxParameterType_Float || value[kFxGripShaderProperty_Count] == nil
		|| value[kFxGripShaderProperty_From] != nil || value[kFxGripShaderProperty_Image] != nil) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:
			@"%@ has a \"shutter\", so it is a float with a \"count\" and takes no \"from\" or \"image\".", label]];
	}
	NSDictionary<NSString *, NSArray<NSNumber *> *> *types = @{
		kFxGripShaderProperty_Length: @[@(FxParameterType_Float), @(FxParameterType_Angle)],
		kFxGripShaderProperty_Phase: @[@(FxParameterType_Menu), @(FxParameterType_Int)],
		kFxGripShaderProperty_Offset: @[@(FxParameterType_Float)],
		kFxGripShaderProperty_Samples: @[@(FxParameterType_Int)],
	};
	NSError *failure = [self validateRecord:shutter names:types.allKeys label:[NSString stringWithFormat:@"the shutter of %@", label] line:line];
	if (failure != nil) {
		return failure;
	}
	for (NSString *name in types) {
		id setting = shutter[name];
		BOOL isOptional = ![name isEqualToString:kFxGripShaderProperty_Length];
		BOOL isNumber = [setting isKindOfClass:NSNumber.class] && !FxGripShaderIsBoolean(setting);
		if (!isNumber && ![self isKey:setting ofType:types[name]] && !(setting == nil && isOptional)) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:
				@"the shutter of %@ needs a \"%@\" that is a number or the key of a parameter or value of its type.", label, name]];
		}
	}
	return nil;
}

/*! Checks what fills each value, once the keys of all the records are known. */
- (nullable NSError *)validateValueSources
{
	NSUInteger index = 0;
	for (NSDictionary *value in self.values) {
		NSUInteger line = self.valueLines[index].unsignedIntegerValue;
		NSString *label = [NSString stringWithFormat:@"value \"%@\"", value[kFxGripShaderProperty_Key]];
		FxParameterType type = FxGripShaderResolvedType(value[kFxParameterProperty_Type]);
		id image = value[kFxGripShaderProperty_Image];
		id sources = value[kFxGripShaderProperty_From];
		NSError *failure = [self validateShutterOfValue:value label:label line:line];
		if (failure != nil) {
			return failure;
		}
		if (image != nil) {
			if (![self isImage:image] && self.framesByKey[image] == nil) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs an \"image\" that is \"source\" or the key of an image parameter or frame.", label]];
			}
			if ((type != FxParameterType_Toggle && type != FxParameterType_RGBA && type != FxParameterType_Float) || sources != nil) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:
					@"%@ describes an image, so its type is toggle, rgba, or float and it takes no \"from\".", label]];
			}
			NSString *rounding = self.framesByKey[image][kFxGripShaderProperty_Round];
			if (type == FxParameterType_Float && ![@[kFxGripShaderRound_Down, kFxGripShaderRound_Up] containsObject:rounding ?: @""]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:
					@"%@ is the weight of an image, which needs a frame with a \"round\" of \"down\" or \"up\".", label]];
			}
			id offset = self.framesByKey[image][kFxGripShaderProperty_Offset];
			NSUInteger frames = [offset isKindOfClass:NSString.class] ? [self.valuesByKey[offset][kFxGripShaderProperty_Count] unsignedIntegerValue] : 0;
			if (value[kFxGripShaderProperty_Count] != nil && [value[kFxGripShaderProperty_Count] unsignedIntegerValue] != frames) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:
					@"%@ describes an image, so its \"count\" is that of the array the frame takes its offsets from.", label]];
			}
		}
		if (sources != nil) {
			NSUInteger components = 0;
			BOOL named = [sources isKindOfClass:NSArray.class];
			for (id source in (named ? sources : @[])) {
				NSDictionary *record = [source isKindOfClass:NSString.class] ? (self.parametersByKey[source] ?: self.valuesByKey[source]) : nil;
				NSUInteger count = FxGripShaderComponentCountForType(FxGripShaderResolvedType(record[kFxParameterProperty_Type]));
				named = named && count > 0 && record[kFxGripShaderProperty_Count] == nil && record[kFxGripShaderProperty_From] == nil;
				components += count;
			}
			NSUInteger needed = FxGripShaderComponentCountForType(type) * MAX([value[kFxGripShaderProperty_Count] unsignedIntegerValue], 1);
			if (!named || components != needed) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:
					@"%@ needs a \"from\" that holds the keys of parameters or values with %lu components in all.", label, (unsigned long)needed]];
			}
		}
		index += 1;
	}
	return nil;
}

/*! Checks the names of the textures and buffers the effect makes. */
- (nullable NSError *)validateResources
{
	for (NSArray<NSArray *> *list in @[@[self.textureKeys, self.textureLines], @[self.bufferKeys, self.bufferLines]]) {
		NSUInteger index = 0;
		for (id key in list[0]) {
			NSError *failure = [self validateKey:key label:[NSString stringWithFormat:@"\"%@\"", key] line:[list[1][index] unsignedIntegerValue]];
			if (failure != nil) {
				return failure;
			}
			[self.resourceKeys addObject:key];
			index += 1;
		}
	}
	return nil;
}

/*! Checks the frames of every block once all the parameter and value keys are known. */
- (nullable NSError *)validateFrames
{
	NSSet<NSString *> *names = [NSSet setWithObjects:kFxGripShaderProperty_Key, kFxGripShaderProperty_Image, kFxGripShaderProperty_Offset,
								kFxGripShaderProperty_OffsetParameter, kFxGripShaderProperty_Round, nil];
	NSUInteger index = 0;
	for (id entry in self.frames) {
		NSUInteger line = self.frameLines[index].unsignedIntegerValue;
		if (![entry isKindOfClass:NSDictionary.class]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the frame at index %lu is not an object.", (unsigned long)index]];
		}
		NSDictionary *frame = entry;
		id key = frame[kFxGripShaderProperty_Key];
		if (key == nil) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"the frame at index %lu needs a \"key\".", (unsigned long)index]];
		}
		NSString *label = [NSString stringWithFormat:@"frame \"%@\"", key];
		NSError *failure = [self validateKey:key label:label line:line];
		if (failure != nil) {
			return failure;
		}
		for (NSString *name in frame) {
			if (![names containsObject:name]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has the unknown key \"%@\".", label, name]];
			}
		}
		id image = frame[kFxGripShaderProperty_Image];
		if (image != nil && ![self isKey:image ofType:@[@(FxParameterType_ImageRef)]]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs an \"image\" that is the key of an image parameter.", label]];
		}
		id multiplier = frame[kFxGripShaderProperty_OffsetParameter];
		id rounding = frame[kFxGripShaderProperty_Round];
		if ([frame[kFxGripShaderProperty_Offset] isKindOfClass:NSString.class]) {
			NSString *offsetKey = frame[kFxGripShaderProperty_Offset];
			NSArray<NSNumber *> *numbers = @[@(FxParameterType_Float), @(FxParameterType_Int)];
			BOOL isNumber = [self isKey:offsetKey ofType:numbers]
				|| [numbers containsObject:@(FxGripShaderResolvedType(self.valuesByKey[offsetKey][kFxParameterProperty_Type]))];
			if (!isNumber || multiplier != nil) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:
					@"%@ names its \"offset\", so it needs the key of a float or integer parameter or value and no \"offsetParameter\".", label]];
			}
			if (rounding != nil && ![@[kFxGripShaderRound_Nearest, kFxGripShaderRound_Down, kFxGripShaderRound_Up] containsObject:rounding]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"round\" that is \"nearest\", \"down\", or \"up\".", label]];
			}
			if ([self.valuesByKey[frame[kFxGripShaderProperty_Offset]][kFxGripShaderProperty_Count] integerValue] > kFxGripShaderFrameElementLimit) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ takes its offsets from an array of more than %d elements.", label, kFxGripShaderFrameElementLimit]];
			}
			self.framesByKey[key] = frame;
			index += 1;
			continue;
		}
		if (rounding != nil) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a \"round\", which needs an \"offset\" that is a key.", label]];
		}
		long long offset = 0;
		if (!FxGripShaderIntegerValue(frame[kFxGripShaderProperty_Offset], &offset) || (offset == 0 && image == nil) || offset < INT32_MIN || offset > INT32_MAX) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs an \"offset\" that is a nonzero 32-bit integer.", label]];
		}
		if (multiplier != nil) {
			NSDictionary *record = [multiplier isKindOfClass:NSString.class] ? (self.parametersByKey[multiplier] ?: self.valuesByKey[multiplier]) : nil;
			if (FxGripShaderResolvedType(record[kFxParameterProperty_Type]) != FxParameterType_Int) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs an \"offsetParameter\" that is the key of an integer parameter or value.", label]];
			}
		}
		self.framesByKey[key] = frame;
		index += 1;
	}
	return nil;
}

/*! Checks that a record is an object whose keys are all among the names. */
- (nullable NSError *)validateRecord:(id)entry names:(NSArray<NSString *> *)names label:(NSString *)label line:(NSUInteger)line
{
	if (![entry isKindOfClass:NSDictionary.class]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ is not an object.", label]];
	}
	for (NSString *name in (NSDictionary *)entry) {
		if (![names containsObject:name]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has the unknown key \"%@\".", label, name]];
		}
	}
	return nil;
}

/*! YES when a name is the key of a parameter, or of a value that is no array, of one of the types. */
- (BOOL)isKey:(id)name ofType:(NSArray<NSNumber *> *)types
{
	if (![name isKindOfClass:NSString.class]) {
		return NO;
	}
	NSDictionary *value = self.valuesByKey[name];
	NSDictionary *record = self.parametersByKey[name] ?: value;
	return record != nil && value[kFxGripShaderProperty_Count] == nil && [types containsObject:@(FxGripShaderResolvedType(record[kFxParameterProperty_Type]))];
}

/*! YES when a name is `source` or the key of an image parameter. */
- (BOOL)isImage:(id)name
{
	return [name isEqual:kFxGripShaderImage_Source] || [self isKey:name ofType:@[@(FxParameterType_ImageRef)]];
}

/*! Checks the placements of every block once all the parameter and value keys are known. */
- (nullable NSError *)validatePlacements
{
	NSArray<NSString *> *names = @[kFxGripShaderProperty_Image, kFxGripShaderProperty_Position, kFxGripShaderProperty_Scale, kFxGripShaderProperty_Anchor,
								   kFxGripShaderProperty_Translation, kFxGripShaderProperty_Rotation, kFxGripShaderProperty_Skew, kFxGripShaderProperty_Grows];
	NSArray<NSNumber *> *points = @[@(FxParameterType_Point)];
	NSMutableSet<NSString *> *placed = [NSMutableSet set];
	NSUInteger index = 0;
	for (id entry in self.placements) {
		NSUInteger line = self.placementLines[index].unsignedIntegerValue;
		NSString *label = [NSString stringWithFormat:@"the placement at index %lu", (unsigned long)index];
		NSError *failure = [self validateRecord:entry names:names label:label line:line];
		if (failure != nil) {
			return failure;
		}
		NSDictionary *placement = entry;
		NSString *image = placement[kFxGripShaderProperty_Image];
		if (![self isImage:image]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs an \"image\" that is \"source\" or the key of an image parameter.", label]];
		}
		if ([placed containsObject:image]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ repeats the \"image\" \"%@\".", label, image]];
		}
		[placed addObject:image];
		if (![self isKey:placement[kFxGripShaderProperty_Position] ofType:@[@(FxParameterType_Point)]]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"position\" that is the key of a point parameter or value.", label]];
		}
		id scale = placement[kFxGripShaderProperty_Scale];
		if (scale != nil && ![self isKey:scale ofType:@[@(FxParameterType_Float), @(FxParameterType_Percent), @(FxParameterType_Point)]]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"scale\" that is the key of a float, percent, or point parameter or value.", label]];
		}
		for (NSString *name in @[kFxGripShaderProperty_Anchor, kFxGripShaderProperty_Translation, kFxGripShaderProperty_Skew]) {
			if (placement[name] != nil && ![self isKey:placement[name] ofType:points]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"%@\" that is the key of a point parameter or value.", label, name]];
			}
		}
		id rotation = placement[kFxGripShaderProperty_Rotation];
		if (rotation != nil && ![self isKey:rotation ofType:@[@(FxParameterType_Angle)]]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs a \"rotation\" that is the key of an angle parameter or value.", label]];
		}
		id grows = placement[kFxGripShaderProperty_Grows];
		if (grows != nil && !FxGripShaderIsBoolean(grows)) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a \"grows\" that is not a boolean.", label]];
		}
		index += 1;
	}
	return nil;
}

/*! Checks the draw areas of every block once all the parameter and value keys are known. */
- (nullable NSError *)validateDrawAreas
{
	NSArray<NSNumber *> *points = @[@(FxParameterType_Point)];
	NSArray<NSNumber *> *lengths = @[@(FxParameterType_Float), @(FxParameterType_Int)];
	NSUInteger index = 0;
	for (id entry in self.drawAreas) {
		NSUInteger line = self.drawAreaLines[index].unsignedIntegerValue;
		NSString *label = [NSString stringWithFormat:@"the draw area at index %lu", (unsigned long)index];
		BOOL isRectangle = [entry isKindOfClass:NSDictionary.class] && entry[kFxGripShaderProperty_Corners] != nil;
		NSArray<NSString *> *names = isRectangle ? @[kFxGripShaderProperty_Corners] : @[kFxGripShaderProperty_Center, kFxGripShaderProperty_Radius];
		NSError *failure = [self validateRecord:entry names:names label:label line:line];
		if (failure != nil) {
			return failure;
		}
		NSDictionary *area = entry;
		if (isRectangle) {
			NSArray *corners = area[kFxGripShaderProperty_Corners];
			if (![corners isKindOfClass:NSArray.class] || corners.count != 2
				|| ![self isKey:corners[0] ofType:points] || ![self isKey:corners[1] ofType:points]) {
				return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ needs \"corners\" that hold the keys of two point parameters or values.", label]];
			}
		} else if (![self isKey:area[kFxGripShaderProperty_Center] ofType:points] || ![self isKey:area[kFxGripShaderProperty_Radius] ofType:lengths]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:
				@"%@ needs \"corners\", or a \"center\" that is the key of a point and a \"radius\" that is the key of a float or integer.", label]];
		}
		index += 1;
	}
	return nil;
}

/*! Checks that a key is a C identifier no other record has. */
- (nullable NSError *)validateKey:(id)key label:(NSString *)label line:(NSUInteger)line
{
	if (![key isKindOfClass:NSString.class]
		|| [FxGripShaderIdentifierPattern() numberOfMatchesInString:key options:0 range:NSMakeRange(0, [(NSString *)key length])] == 0) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a \"key\" that is not a C identifier.", label]];
	}
	if (self.parametersByKey[key] != nil || self.valuesByKey[key] != nil || self.framesByKey[key] != nil || [self.resourceKeys containsObject:key]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ repeats the \"key\" \"%@\".", label, key]];
	}
	return nil;
}

- (nullable NSError *)validateBindingOfParameter:(NSDictionary *)parameter
											type:(FxParameterType)type
										   label:(NSString *)label
											line:(NSUInteger)line
{
	id key = parameter[kFxGripShaderProperty_Key];
	if (key != nil) {
		NSError *keyFailure = [self validateKey:key label:label line:line];
		if (keyFailure != nil) {
			return keyFailure;
		}
	}

	NSError *failure = [self validatePixelUnitsOfParameter:parameter type:type label:label line:line];
	if (failure != nil) {
		return failure;
	}

	id constant = parameter[kFxGripShaderProperty_Constant];
	id allowContinuous = parameter[kFxGripShaderProperty_AllowContinuousConstant];
	if (constant != nil && !FxGripShaderIsBoolean(constant)) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a \"constant\" that is not a boolean.", label]];
	}
	if (allowContinuous != nil && !FxGripShaderIsBoolean(allowContinuous)) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has an \"allowContinuousConstant\" that is not a boolean.", label]];
	}
	if (![constant boolValue]) {
		return nil;
	}
	if (key == nil) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ is a constant and needs a \"key\".", label]];
	}
	if (FxGripShaderTypeIsDiscrete(type)) {
		return nil;
	}
	if (FxGripShaderTypeIsContinuous(type)) {
		if ([allowContinuous boolValue]) {
			return nil;
		}
		return [self invalidAtLine:line reason:[NSString stringWithFormat:
			@"%@ is a continuous type and compiles a pipeline for each value as a constant. Set \"allowContinuousConstant\" to permit it.", label]];
	}
	return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a type that cannot be a constant.", label]];
}

/*! Checks that the default of an rgb or rgba record is an object of channels; the other forms are resolved to one before. */
- (nullable NSError *)validateColorDefaultOfParameter:(NSDictionary *)parameter
												 type:(FxParameterType)type
												label:(NSString *)label
												 line:(NSUInteger)line
{
	id declared = parameter[kFxParameterProperty_Default];
	if (declared == nil || (type != FxParameterType_RGB && type != FxParameterType_RGBA)) {
		return nil;
	}
	NSArray<NSString *> *channels = @[kFxParameterProperty_Red, kFxParameterProperty_Green, kFxParameterProperty_Blue, kFxParameterProperty_Alpha];
	BOOL isColor = [declared isKindOfClass:NSDictionary.class] && [(NSDictionary *)declared count] > 0;
	for (id name in (isColor ? declared : @{})) {
		id component = declared[name];
		BOOL isChannel = [channels containsObject:name] && [component isKindOfClass:NSNumber.class] && !FxGripShaderIsBoolean(component);
		isColor = isColor && (isChannel || [name isEqual:kFxParameterProperty_ColorSpace]);
	}
	if (!isColor) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:
			@"%@ needs a \"default\" that is an object with \"red\", \"green\", \"blue\", and \"alpha\" numbers, or an array of three or four numbers.", label]];
	}
	return nil;
}

- (nullable NSError *)validatePixelUnitsOfParameter:(NSDictionary *)parameter
											   type:(FxParameterType)type
											  label:(NSString *)label
											   line:(NSUInteger)line
{
	id pixelUnits = parameter[kFxGripShaderProperty_PixelUnits];
	if (pixelUnits == nil) {
		return nil;
	}
	if (!FxGripShaderIsBoolean(pixelUnits)) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ has a \"pixelUnits\" that is not a boolean.", label]];
	}
	if (![pixelUnits boolValue]) {
		return nil;
	}
	if (parameter[kFxGripShaderProperty_Key] == nil) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ sets \"pixelUnits\" and needs a \"key\".", label]];
	}
	if (type != FxParameterType_Float && type != FxParameterType_Int && type != FxParameterType_Point) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ sets \"pixelUnits\" on a type that is not float, integer, or point.", label]];
	}
	return nil;
}

- (nullable NSError *)addChildrenOfParameter:(NSDictionary *)parameter
										type:(FxParameterType)type
									   label:(NSString *)label
										line:(NSUInteger)line
{
	id children = parameter[kFxParameterProperty_GroupParameters];
	if (children == nil) {
		return nil;
	}
	if (type != FxParameterType_Group) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ nests parameters and is not a group.", label]];
	}
	// Group children must be ordered; the configuration flattener also accepts an unordered dictionary.
	if (![children isKindOfClass:NSArray.class]) {
		return [self invalidAtLine:line reason:[NSString stringWithFormat:@"%@ nests parameters in a value that is not an array.", label]];
	}
	return [self addParameterList:children toList:nil line:line];
}

- (nullable NSError *)finish
{
	NSError *failure = [self validateVersion];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateValues];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateFrames];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateResources];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateValueSources];
	if (failure != nil) {
		return failure;
	}
	failure = [self validatePlacements];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateDrawAreas];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateBounds];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateMask];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateSampler];
	if (failure != nil) {
		return failure;
	}
	failure = [self validateColorSpace];
	if (failure != nil) {
		return failure;
	}
	if (self.parameters.count > 0) {
		self.properties[kFxGripShaderProperty_Parameters] = self.parameters.copy;
	}
	if (self.values.count > 0) {
		self.properties[kFxGripShaderProperty_Values] = NARC_AUTORELEASE([self.values copy]);
	}
	if (self.frames.count > 0) {
		self.properties[kFxGripShaderProperty_Frames] = NARC_AUTORELEASE([self.frames copy]);
	}
	if (self.placements.count > 0) {
		self.properties[kFxGripShaderProperty_Placements] = NARC_AUTORELEASE([self.placements copy]);
	}
	if (self.drawAreas.count > 0) {
		self.properties[kFxGripShaderProperty_DrawAreas] = NARC_AUTORELEASE([self.drawAreas copy]);
	}
	if (self.textureKeys.count > 0) {
		self.properties[kFxGripShaderProperty_Textures] = NARC_AUTORELEASE([self.textureKeys copy]);
	}
	if (self.bufferKeys.count > 0) {
		self.properties[kFxGripShaderProperty_Buffers] = NARC_AUTORELEASE([self.bufferKeys copy]);
	}
	return nil;
}

- (nullable NSError *)validateVersion
{
	id version = self.properties[kFxGripShaderProperty_Version];
	if (version == nil) {
		return nil;
	}
	long long number = 0;
	if (!FxGripShaderIntegerValue(version, &number) || number < 1 || number > kFxGripShaderMetadataVersion) {
		return [self invalidAtLine:[self lineOfProperty:kFxGripShaderProperty_Version]
							reason:[NSString stringWithFormat:@"\"version\" must be an integer from 1 through %d.", kFxGripShaderMetadataVersion]];
	}
	return nil;
}

/*! Checks the margin, the border, the output, and the current frame. */
- (nullable NSError *)validateBounds
{
	for (NSString *name in @[kFxGripShaderProperty_Margin, kFxGripShaderProperty_MarginPixels, kFxGripShaderProperty_Grow]) {
		id length = self.properties[name];
		BOOL isNumber = [length isKindOfClass:NSNumber.class] && !FxGripShaderIsBoolean(length) && [length doubleValue] >= 0.0 && isfinite([length doubleValue]);
		if (length != nil && !isNumber && ![self isKey:length ofType:@[@(FxParameterType_Float), @(FxParameterType_Int)]]) {
			return [self invalidAtLine:[self lineOfProperty:name] reason:[NSString stringWithFormat:
				@"\"%@\" must be a number of 0 or more, or the key of a float or integer parameter or value.", name]];
		}
	}
	id output = self.properties[kFxGripShaderProperty_Output];
	if (output != nil && ![output isEqual:kFxGripShaderOutput_Clip]) {
		return [self invalidAtLine:[self lineOfProperty:kFxGripShaderProperty_Output] reason:@"\"output\" must be \"clip\"."];
	}
	id current = self.properties[kFxGripShaderProperty_Current];
	if (current != nil && (!FxGripShaderIsBoolean(current) || (![current boolValue] && self.frames.count == 0))) {
		return [self invalidAtLine:[self lineOfProperty:kFxGripShaderProperty_Current]
							reason:@"\"current\" must be a boolean, and false needs \"frames\" to render in its place."];
	}
	return nil;
}

- (nullable NSError *)validateMask
{
	id mask = self.properties[kFxGripShaderProperty_Mask];
	if (mask == nil) {
		return nil;
	}
	NSUInteger line = [self lineOfProperty:kFxGripShaderProperty_Mask];
	NSError *failure = [self validateRecord:mask names:@[kFxGripShaderProperty_Image, kFxGripShaderProperty_Invert, kFxGripShaderProperty_Mix]
									  label:@"\"mask\"" line:line];
	if (failure != nil) {
		return failure;
	}
	id current = self.properties[kFxGripShaderProperty_Current];
	if (current != nil && ![current boolValue]) {
		return [self invalidAtLine:line reason:@"\"mask\" blends with the frame at the render time, which \"current\" leaves out."];
	}
	id image = mask[kFxGripShaderProperty_Image], invert = mask[kFxGripShaderProperty_Invert], mix = mask[kFxGripShaderProperty_Mix];
	if ((image == nil && mix == nil) || (image != nil && ![self isKey:image ofType:@[@(FxParameterType_ImageRef)]])) {
		return [self invalidAtLine:line reason:@"\"mask\" needs an \"image\" that is the key of an image parameter, or a \"mix\"."];
	}
	if (invert != nil && ![self isKey:invert ofType:@[@(FxParameterType_Toggle)]]) {
		return [self invalidAtLine:line reason:@"\"mask\" needs an \"invert\" that is the key of a toggle parameter or value."];
	}
	if (mix != nil && ![self isKey:mix ofType:@[@(FxParameterType_Float), @(FxParameterType_Percent)]]) {
		return [self invalidAtLine:line reason:@"\"mask\" needs a \"mix\" that is the key of a float or percent parameter or value."];
	}
	return nil;
}

- (nullable NSError *)validateSampler
{
	id sampler = self.properties[kFxGripShaderProperty_Sampler];
	if (sampler == nil) {
		return nil;
	}
	NSUInteger line = [self lineOfProperty:kFxGripShaderProperty_Sampler];
	NSError *failure = [self validateRecord:sampler names:@[kFxGripShaderProperty_Address] label:@"\"sampler\"" line:line];
	if (failure != nil) {
		return failure;
	}
	NSArray<NSString *> *addresses = @[kFxGripShaderAddress_ClampToEdge, kFxGripShaderAddress_ClampToZero, kFxGripShaderAddress_Repeat];
	id address = sampler[kFxGripShaderProperty_Address];
	if (address == nil || ![addresses containsObject:address]) {
		return [self invalidAtLine:line reason:@"\"sampler\" needs an \"address\" that is \"clampToEdge\", \"clampToZero\", or \"repeat\"."];
	}
	return nil;
}

- (nullable NSError *)validateColorSpace
{
	id colorSpace = self.properties[kFxGripShaderProperty_ColorSpace];
	if (colorSpace == nil) {
		return nil;
	}
	NSUInteger line = [self lineOfProperty:kFxGripShaderProperty_ColorSpace];
	if (![colorSpace isKindOfClass:NSDictionary.class]) {
		return [self invalidAtLine:line reason:@"\"colorSpace\" must be an object."];
	}
	for (NSString *name in (NSDictionary *)colorSpace) {
		if (![name isEqualToString:kFxGripShaderProperty_Transfer] && ![name isEqualToString:kFxGripShaderProperty_Primaries]) {
			return [self invalidAtLine:line reason:[NSString stringWithFormat:@"\"colorSpace\" has the unknown key \"%@\".", name]];
		}
	}

	NSDictionary<NSString *, NSNumber *> *transfers = @{
		kFxGripShaderTransfer_Linear: @(kFxImageColorInfo_RGB_LINEAR),
		kFxGripShaderTransfer_Gamma: @(kFxImageColorInfo_RGB_GAMMA_VIDEO),
	};
	id transfer = colorSpace[kFxGripShaderProperty_Transfer];
	if (transfer != nil) {
		NSNumber *colorInfo = [transfer isKindOfClass:NSString.class] ? transfers[transfer] : nil;
		if (colorInfo == nil) {
			return [self invalidAtLine:line reason:@"\"transfer\" must be \"linear\" or \"gamma\"."];
		}
		self.processingColorInfo = colorInfo.unsignedIntegerValue;
	}

	NSDictionary<NSString *, NSNumber *> *primarySets = @{
		kFxGripShaderPrimaries_Host: @(FxGripShaderPrimariesHost),
		kFxGripShaderPrimaries_Rec709: @(FxGripShaderPrimariesRec709),
		kFxGripShaderPrimaries_Rec2020: @(FxGripShaderPrimariesRec2020),
	};
	id primaries = colorSpace[kFxGripShaderProperty_Primaries];
	if (primaries != nil) {
		NSNumber *primarySet = [primaries isKindOfClass:NSString.class] ? primarySets[primaries] : nil;
		if (primarySet == nil) {
			return [self invalidAtLine:line reason:@"\"primaries\" must be \"host\", \"rec709\", or \"rec2020\"."];
		}
		self.primaries = primarySet.integerValue;
	}
	return nil;
}

- (NSUInteger)lineOfProperty:(NSString *)name
{
	return self.propertyLines[name].unsignedIntegerValue;
}

- (NSError *)invalidAtLine:(NSUInteger)line reason:(NSString *)reason
{
	return FxGripShaderMetadataError(kFxGripError_ShaderMetadataInvalid, line, reason, nil);
}

@end

#pragma mark - Metadata

/*!
	@abstract	The parsed and validated metadata blocks of one shader source.
	@discussion	Introduced in FxGrip 0.1.0. The metadata is immutable once scanned.
*/
@implementation FxGripShaderMetadata
{
	NSDictionary<NSNumber *, NSDictionary *> *_parametersByID;
	NSDictionary<NSString *, NSDictionary *> *_parametersByKey;
	NSDictionary<NSString *, NSDictionary *> *_valuesByKey;
	NSDictionary<NSString *, NSDictionary *> *_framesByKey;
}

+ (nullable instancetype)metadataWithSource:(NSString *)source error:(NSError * _Nullable *)error
{
	return [self metadataWithSource:source typeResolver:nil error:error];
}

+ (nullable instancetype)metadataWithSource:(NSString *)source
							   typeResolver:(nullable FxGripShaderTypeResolver NS_NOESCAPE)typeResolver
									  error:(NSError * _Nullable *)error
{
	FxGripShaderMetadataValidator *validator = NARC_AUTORELEASE([FxGripShaderMetadataValidator new]);
	NSUInteger blockCount = 0;
	NSError *failure = nil;

	NSUInteger searchStart = 0;
	NSUInteger line = 1;
	NSUInteger lineLocation = 0;
	while (failure == nil && searchStart < source.length) {
		NSTextCheckingResult *opener = [FxGripShaderBlockOpener() firstMatchInString:source options:0
																			 range:NSMakeRange(searchStart, source.length - searchStart)];
		if (opener == nil) {
			break;
		}
		line += FxGripShaderLineBreaks(source, lineLocation, opener.range.location);
		lineLocation = opener.range.location;
		NSUInteger bodyStart = NSMaxRange(opener.range);
		NSRange close = [source rangeOfString:@"*/" options:NSLiteralSearch range:NSMakeRange(bodyStart, source.length - bodyStart)];
		if (close.location == NSNotFound) {
			failure = FxGripShaderMetadataError(kFxGripError_ShaderMetadataMalformed, line, @"the block has no comment close.", nil);
			break;
		}
		NSString *body = [source substringWithRange:NSMakeRange(bodyStart, close.location - bodyStart)];
		NSDictionary *block = [self blockFromBody:body line:line error:&failure];
		if (block != nil) {
			failure = [validator addBlock:block typeResolver:typeResolver line:line];
			blockCount += 1;
		}
		searchStart = NSMaxRange(close);
	}

	if (failure == nil) {
		failure = [validator finish];
	}
	if (failure != nil) {
		if (error != NULL) {
			*error = failure;
		}
		return nil;
	}
	return NARC_AUTORELEASE([[self alloc] initWithValidator:validator blockCount:blockCount]);
}

+ (nullable instancetype)metadataWithContentsOfURL:(NSURL *)url error:(NSError * _Nullable *)error
{
	NSString *source = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:error];
	if (source == nil) {
		return nil;
	}
	return [self metadataWithSource:source error:error];
}

+ (nullable NSDictionary *)blockFromBody:(NSString *)body line:(NSUInteger)line error:(NSError **)error
{
	NSData *data = [body dataUsingEncoding:NSUTF8StringEncoding];
	NSError *parseError = nil;
	id object = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingJSON5Allowed error:&parseError];
	if (object == nil) {
		*error = FxGripShaderMetadataError(kFxGripError_ShaderMetadataMalformed, line, @"the block is not valid JSON5.", parseError);
		return nil;
	}
	if (![object isKindOfClass:NSDictionary.class]) {
		*error = FxGripShaderMetadataError(kFxGripError_ShaderMetadataMalformed, line, @"the block is not a JSON object.", nil);
		return nil;
	}
	return object;
}

- (instancetype)initWithValidator:(FxGripShaderMetadataValidator *)validator blockCount:(NSUInteger)blockCount
{
	self = [super init];
	if (self != nil) {
		_parameters = [validator.parameters copy];
		_allParameters = [validator.allParameters copy];
		_values = [validator.values copy];
		_valuesByKey = [validator.valuesByKey copy];
		_frames = [validator.frames copy];
		_framesByKey = [validator.framesByKey copy];
		_placements = [validator.placements copy];
		_drawAreas = [validator.drawAreas copy];
		_textureKeys = [validator.textureKeys copy];
		_bufferKeys = [validator.bufferKeys copy];
		_properties = [validator.properties copy];
		_parametersByID = [validator.parametersByID copy];
		_parametersByKey = [validator.parametersByKey copy];
		_blockCount = blockCount;
		_processingColorInfo = validator.processingColorInfo;
		_primaries = validator.primaries;
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_parameters);
	NARC_RELEASE(_allParameters);
	NARC_RELEASE(_values);
	NARC_RELEASE(_valuesByKey);
	NARC_RELEASE(_frames);
	NARC_RELEASE(_framesByKey);
	NARC_RELEASE(_placements);
	NARC_RELEASE(_drawAreas);
	NARC_RELEASE(_textureKeys);
	NARC_RELEASE(_bufferKeys);
	NARC_RELEASE(_properties);
	NARC_RELEASE(_parametersByID);
	NARC_RELEASE(_parametersByKey);
	SUPER_DEALLOC();
}

- (nullable NSDictionary<NSString *, id> *)frameForKey:(NSString *)key
{
	return _framesByKey[key];
}

- (nullable NSDictionary<NSString *, id> *)parameterForKey:(NSString *)key
{
	return _parametersByKey[key];
}

- (nullable NSDictionary<NSString *, id> *)bindingForKey:(NSString *)key
{
	return _parametersByKey[key] ?: _valuesByKey[key];
}

- (FxParameterType)bindingTypeForKey:(NSString *)key
{
	return FxGripShaderResolvedType([self bindingForKey:key][kFxParameterProperty_Type]);
}

- (NSUInteger)elementCountForKey:(NSString *)key
{
	NSDictionary *record = [self bindingForKey:key];
	if (record.count > 0 && FxGripShaderResolvedType(record[kFxParameterProperty_Type]) == FxParameterType_Histogram) {
		return kFxGripShaderHistogramElementCount;
	}
	return _valuesByKey[key] != nil ? [record[kFxGripShaderProperty_Count] unsignedIntegerValue] : 0;
}

- (nullable NSDictionary<NSString *, id> *)parameterWithID:(FxParameterId)parameterID
{
	return _parametersByID[@(parameterID)];
}

@end
