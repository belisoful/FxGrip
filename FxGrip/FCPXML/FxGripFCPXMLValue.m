/*!
	@file       FxGripFCPXMLValue.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLValue
	@abstract   Encodes FxPlug parameter values as FCPXML `param` value strings, and back.
	@discussion Introduced in FxGrip 0.1.0. See FxGripFCPXMLValue.h.
*/

#import <FxGrip/FxGripFCPXMLValue.h>

NSString *const FxGripFCPXMLValueArchiveParamName = @"archive";
NSString *const FxGripFCPXMLValueArchiveMarker = @"NSKeyedArchiver";
NSString *const FxGripFCPXMLMotionDocumentVersion = @"5.15";
const unsigned long long FxGripFCPXMLMotionDefaultChannelFlags = 12884901904ULL;

// The keys of the archives an FxPlug host stores a custom parameter value in.
static NSString *const kFxGripFCPXMLBlindDataKey = @"BlindDataObject";
static NSString *const kFxGripFCPXMLDataIsLegacyKey = @"DataIsLegacy";
static NSString *const kFxGripFCPXMLCustomDataKey = @"Custom Data";

// Motion's text encoding of data: six bits a character, after a nine-byte header.
static const char kFxGripFCPXMLMotionAlphabet[] = "*-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
static const uint8_t kFxGripFCPXMLMotionDataMarker = 0x2A;
static const NSUInteger kFxGripFCPXMLMotionHeaderLength = 9;

/*! The classes a custom value may contain when the caller names none. */
static NSSet<Class> *FxGripFCPXMLPropertyListClasses(void)
{
	return [NSSet setWithArray:@[NSDictionary.class, NSArray.class, NSString.class,
								 NSNumber.class, NSData.class, NSDate.class, NSNull.class]];
}

@implementation FxGripFCPXMLValue

#pragma mark - Numbers

+ (NSString *)stringForDouble:(double)value
{
	if (value == (double)(long long)value && fabs(value) < 1e15) {
		return [NSString stringWithFormat:@"%lld", (long long)value];
	}
	return [NSString stringWithFormat:@"%.15g", value];
}

+ (NSString *)stringForNumbers:(NSArray<NSNumber *> *)numbers
{
	NSMutableArray *tokens = [NSMutableArray arrayWithCapacity:numbers.count];
	for (NSNumber *number in numbers) {
		[tokens addObject:[self stringForDouble:number.doubleValue]];
	}
	return [tokens componentsJoinedByString:@" "];
}

+ (NSArray<NSNumber *> *)numbersForString:(NSString *)string
{
	if (![string isKindOfClass:NSString.class]) {
		return @[];
	}
	NSMutableArray *numbers = [NSMutableArray array];
	NSLocale *posix = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	for (NSString *token in [string componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
		if (token.length == 0) {
			continue;
		}
		NSScanner *scanner = [NSScanner scannerWithString:token];
		scanner.locale = posix;
		double value = 0;
		if (![scanner scanDouble:&value] || !scanner.isAtEnd) {
			return @[];
		}
		[numbers addObject:@(value)];
	}
	return numbers;
}

+ (NSString *)stringForRed:(double)red green:(double)green blue:(double)blue alpha:(double)alpha
{
	if (isnan(alpha)) {
		return [self stringForNumbers:@[@(red), @(green), @(blue)]];
	}
	return [self stringForNumbers:@[@(red), @(green), @(blue), @(alpha)]];
}

+ (NSString *)stringForX:(double)x y:(double)y
{
	return [self stringForNumbers:@[@(x), @(y)]];
}

#pragma mark - Shapes

+ (FxParameterType)inferredTypeForValue:(id)value
{
	if ([value isKindOfClass:NSString.class]) {
		return FxParameterType_String;
	}
	if ([value isKindOfClass:NSDictionary.class]) {
		NSDictionary *dictionary = value;
		if (dictionary[kFxParameterProperty_Red] != nil) {
			return dictionary[kFxParameterProperty_Alpha] != nil ? FxParameterType_RGBA : FxParameterType_RGB;
		}
		if (dictionary[kFxParameterProperty_X] != nil) {
			return FxParameterType_Point;
		}
		return FxParameterType_Custom;
	}
	if ([value isKindOfClass:NSNumber.class]) {
		return FxParameterType_Float;
	}
	return FxParameterType_None;
}

static double FxGripFCPXMLComponent(NSDictionary *dictionary, NSString *key)
{
	id value = dictionary[key];
	return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
}

+ (NSString *)stringForValue:(id)value type:(FxParameterType)type
{
	if (value == nil) {
		return nil;
	}
	if (type == FxParameterType_None) {
		type = [self inferredTypeForValue:value];
	}
	switch (type) {
		case FxParameterType_RGBA:
		case FxParameterType_RGB: {
			if (![value isKindOfClass:NSDictionary.class]) {
				return nil;
			}
			NSDictionary *color = value;
			double alpha = NAN;
			if (type == FxParameterType_RGBA || color[kFxParameterProperty_Alpha] != nil) {
				alpha = color[kFxParameterProperty_Alpha] ? FxGripFCPXMLComponent(color, kFxParameterProperty_Alpha) : 1;
			}
			return [self stringForRed:FxGripFCPXMLComponent(color, kFxParameterProperty_Red)
								green:FxGripFCPXMLComponent(color, kFxParameterProperty_Green)
								 blue:FxGripFCPXMLComponent(color, kFxParameterProperty_Blue)
								alpha:alpha];
		}
		case FxParameterType_Point: {
			if (![value isKindOfClass:NSDictionary.class]) {
				return nil;
			}
			return [self stringForX:FxGripFCPXMLComponent(value, kFxParameterProperty_X)
								  y:FxGripFCPXMLComponent(value, kFxParameterProperty_Y)];
		}
		case FxParameterType_String:
		case FxParameterType_FontMenu:
			return [value isKindOfClass:NSString.class] ? value : [value description];
		case FxParameterType_Toggle:
			return [value isKindOfClass:NSNumber.class] ? ([value boolValue] ? @"1" : @"0") : nil;
		case FxParameterType_Int:
		case FxParameterType_Menu:
			return [value isKindOfClass:NSNumber.class] ? [NSString stringWithFormat:@"%lld", [value longLongValue]] : nil;
		case FxParameterType_Custom:
			return nil;
		default:
			if ([value isKindOfClass:NSNumber.class]) {
				return [self stringForDouble:[value doubleValue]];
			}
			if ([value isKindOfClass:NSString.class]) {
				return value;
			}
			return nil;
	}
}

+ (id)valueForString:(NSString *)string type:(FxParameterType)type
{
	if (![string isKindOfClass:NSString.class] || string.length == 0) {
		return nil;
	}
	NSArray<NSNumber *> *numbers = [self numbersForString:string];
	if (type == FxParameterType_None) {
		switch (numbers.count) {
			case 1: type = FxParameterType_Float; break;
			case 2: type = FxParameterType_Point; break;
			case 3: type = FxParameterType_RGB; break;
			case 4: type = FxParameterType_RGBA; break;
			default: type = FxParameterType_String; break;
		}
	}
	switch (type) {
		case FxParameterType_RGBA:
		case FxParameterType_RGB: {
			if (numbers.count < 3) {
				return nil;
			}
			NSMutableDictionary *color = [NSMutableDictionary dictionaryWithDictionary:@{
				kFxParameterProperty_Red: numbers[0], kFxParameterProperty_Green: numbers[1],
				kFxParameterProperty_Blue: numbers[2]}];
			if (type == FxParameterType_RGBA) {
				color[kFxParameterProperty_Alpha] = numbers.count > 3 ? numbers[3] : @1;
			} else if (numbers.count > 3) {
				color[kFxParameterProperty_Alpha] = numbers[3];
			}
			return color;
		}
		case FxParameterType_Point:
			if (numbers.count < 2) {
				return nil;
			}
			return @{kFxParameterProperty_X: numbers[0], kFxParameterProperty_Y: numbers[1]};
		case FxParameterType_String:
		case FxParameterType_FontMenu:
			return string;
		case FxParameterType_Toggle: {
			if (numbers.count == 1) {
				return @(numbers[0].doubleValue != 0);
			}
			if ([string caseInsensitiveCompare:@"true"] == NSOrderedSame || [string caseInsensitiveCompare:@"yes"] == NSOrderedSame) {
				return @YES;
			}
			if ([string caseInsensitiveCompare:@"false"] == NSOrderedSame || [string caseInsensitiveCompare:@"no"] == NSOrderedSame) {
				return @NO;
			}
			return nil;
		}
		case FxParameterType_Int:
		case FxParameterType_Menu:
			return numbers.count == 1 ? @((int)llround(numbers[0].doubleValue)) : nil;
		case FxParameterType_Custom:
			return nil;
		default:
			return numbers.count == 1 ? numbers[0] : nil;
	}
}

#pragma mark - Final Cut Pro's form

+ (double)sRGBEncodedValueForLinearValue:(double)linear
{
	double magnitude = fabs(linear);
	double encoded = magnitude <= 0.0031308 ? magnitude * 12.92 : 1.055 * pow(magnitude, 1.0 / 2.4) - 0.055;
	return linear < 0 ? -encoded : encoded;
}

+ (double)linearValueForSRGBEncodedValue:(double)encoded
{
	double magnitude = fabs(encoded);
	double linear = magnitude <= 0.04045 ? magnitude / 12.92 : pow((magnitude + 0.055) / 1.055, 2.4);
	return encoded < 0 ? -linear : linear;
}

+ (NSString *)stringForValue:(id)value type:(FxParameterType)type form:(FxGripFCPXMLValueForm)form
{
	if (form != FxGripFCPXMLValueFormFinalCutPro || value == nil) {
		return [self stringForValue:value type:type];
	}
	FxParameterType resolved = type == FxParameterType_None ? [self inferredTypeForValue:value] : type;
	if (resolved != FxParameterType_RGB && resolved != FxParameterType_RGBA) {
		return [self stringForValue:value type:type];
	}
	if (![value isKindOfClass:NSDictionary.class]) {
		return nil;
	}
	// Three sRGB-encoded components; the form carries no alpha.
	NSDictionary *color = value;
	return [self stringForRed:[self sRGBEncodedValueForLinearValue:FxGripFCPXMLComponent(color, kFxParameterProperty_Red)]
						green:[self sRGBEncodedValueForLinearValue:FxGripFCPXMLComponent(color, kFxParameterProperty_Green)]
						 blue:[self sRGBEncodedValueForLinearValue:FxGripFCPXMLComponent(color, kFxParameterProperty_Blue)]
						alpha:NAN];
}

+ (id)valueForString:(NSString *)string type:(FxParameterType)type form:(FxGripFCPXMLValueForm)form
{
	if (form != FxGripFCPXMLValueFormFinalCutPro || ![string isKindOfClass:NSString.class] || string.length == 0) {
		return [self valueForString:string type:type];
	}
	NSArray<NSNumber *> *numbers = [self numbersForString:string];
	FxParameterType resolved = type;
	if (resolved == FxParameterType_None && (numbers.count == 3 || numbers.count == 4)) {
		resolved = FxParameterType_RGB;
	}
	if (resolved != FxParameterType_RGB && resolved != FxParameterType_RGBA) {
		return [self valueForString:string type:type];
	}
	if (numbers.count < 3) {
		return nil;
	}
	NSMutableDictionary *color = [NSMutableDictionary dictionaryWithDictionary:@{
		kFxParameterProperty_Red: @([self linearValueForSRGBEncodedValue:numbers[0].doubleValue]),
		kFxParameterProperty_Green: @([self linearValueForSRGBEncodedValue:numbers[1].doubleValue]),
		kFxParameterProperty_Blue: @([self linearValueForSRGBEncodedValue:numbers[2].doubleValue])}];
	// The form carries no alpha. Without an entry an RGBA parameter keeps the alpha it has.
	if (numbers.count > 3) {
		color[kFxParameterProperty_Alpha] = numbers[3];
	}
	return color;
}

#pragma mark - Archives

+ (NSString *)archiveStringForObject:(id<NSSecureCoding>)object
{
	if (object == nil) {
		return nil;
	}
	NSError *error = nil;
	NSData *data = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
	return data ? [data base64EncodedStringWithOptions:0] : nil;
}

+ (id)objectForArchiveString:(NSString *)string classes:(NSSet<Class> *)classes
{
	if (string.length == 0) {
		return nil;
	}
	NSData *data = [[NSData alloc] initWithBase64EncodedString:string options:NSDataBase64DecodingIgnoreUnknownCharacters];
	if (data == nil) {
		return nil;
	}
	NSSet<Class> *allowed = classes ?: FxGripFCPXMLPropertyListClasses();
	NSError *error = nil;
	return [NSKeyedUnarchiver unarchivedObjectOfClasses:allowed fromData:data error:&error];
}

+ (BOOL)isMotionEncodedString:(NSString *)string
{
	// The base64 of "<?xml" begins every such value; the first lines then name the ozml document.
	if (![string isKindOfClass:NSString.class] || ![string hasPrefix:@"PD94bWwg"]) {
		return NO;
	}
	// Enough of the text to reach the document's root, cut at a whole base64 quantum.
	NSString *head = [string substringToIndex:MIN(string.length, (NSUInteger)400)];
	head = [[head componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@""];
	head = [head substringToIndex:MIN(head.length, (NSUInteger)256) / 4 * 4];
	NSData *data = [[NSData alloc] initWithBase64EncodedString:head options:0];
	NSString *text = data != nil ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : nil;
	return [text containsString:@"<ozml"] || [text containsString:@"ozxmlscene"];
}

#pragma mark - Motion's data encoding

+ (NSString *)motionStringForData:(NSData *)data
{
	if (![data isKindOfClass:NSData.class]) {
		return nil;
	}
	// An eight-byte big-endian length, the marker byte, the data, and zeros up to three bytes.
	NSUInteger length = data.length;
	NSUInteger padded = (kFxGripFCPXMLMotionHeaderLength + length + 2) / 3 * 3;
	NSMutableData *stream = [NSMutableData dataWithLength:padded];
	uint8_t *bytes = stream.mutableBytes;
	for (NSUInteger index = 0; index < 8; index++) {
		bytes[index] = (uint8_t)(((unsigned long long)length >> (8 * (7 - index))) & 0xFF);
	}
	bytes[8] = kFxGripFCPXMLMotionDataMarker;
	if (length > 0) {
		memcpy(bytes + kFxGripFCPXMLMotionHeaderLength, data.bytes, length);
	}
	NSMutableData *text = [NSMutableData dataWithLength:padded / 3 * 4];
	char *characters = text.mutableBytes;
	for (NSUInteger source = 0, target = 0; source < padded; source += 3, target += 4) {
		uint32_t triple = ((uint32_t)bytes[source] << 16) | ((uint32_t)bytes[source + 1] << 8) | (uint32_t)bytes[source + 2];
		characters[target] = kFxGripFCPXMLMotionAlphabet[(triple >> 18) & 0x3F];
		characters[target + 1] = kFxGripFCPXMLMotionAlphabet[(triple >> 12) & 0x3F];
		characters[target + 2] = kFxGripFCPXMLMotionAlphabet[(triple >> 6) & 0x3F];
		characters[target + 3] = kFxGripFCPXMLMotionAlphabet[triple & 0x3F];
	}
	return [[NSString alloc] initWithData:text encoding:NSASCIIStringEncoding];
}

+ (NSData *)dataForMotionString:(NSString *)string
{
	if (![string isKindOfClass:NSString.class]) {
		return nil;
	}
	NSData *text = [string dataUsingEncoding:NSUTF8StringEncoding];
	const uint8_t *characters = text.bytes;
	NSUInteger count = text.length;
	NSMutableData *stream = [NSMutableData dataWithLength:count / 4 * 3 + 3];
	uint8_t *bytes = stream.mutableBytes;
	NSUInteger byteCount = 0;
	uint32_t bits = 0;
	int bitCount = 0;
	for (NSUInteger index = 0; index < count; index++) {
		uint8_t character = characters[index];
		uint32_t value = 0;
		if (character == '*') {
			value = 0;
		} else if (character == '-') {
			value = 1;
		} else if (character >= '0' && character <= '9') {
			value = 2 + (uint32_t)(character - '0');
		} else if (character >= 'A' && character <= 'Z') {
			value = 12 + (uint32_t)(character - 'A');
		} else if (character >= 'a' && character <= 'z') {
			value = 38 + (uint32_t)(character - 'a');
		} else if (character == ' ' || character == '\n' || character == '\r' || character == '\t') {
			continue;
		} else {
			return nil;
		}
		bits = (bits << 6) | value;
		bitCount += 6;
		if (bitCount >= 8) {
			bitCount -= 8;
			bytes[byteCount++] = (uint8_t)((bits >> bitCount) & 0xFF);
			bits &= ((uint32_t)1 << bitCount) - 1;
		}
	}
	if (byteCount < kFxGripFCPXMLMotionHeaderLength || bytes[8] != kFxGripFCPXMLMotionDataMarker) {
		return nil;
	}
	unsigned long long length = 0;
	for (NSUInteger index = 0; index < 8; index++) {
		length = (length << 8) | bytes[index];
	}
	if (length > byteCount - kFxGripFCPXMLMotionHeaderLength) {
		return nil;
	}
	return [NSData dataWithBytes:bytes + kFxGripFCPXMLMotionHeaderLength length:(NSUInteger)length];
}

#pragma mark - The FxPlug host's custom data

+ (NSData *)customDataForObject:(id<NSSecureCoding>)object
{
	if (object == nil) {
		return nil;
	}
	@try {
		NSKeyedArchiver *inner = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
		[inner encodeObject:object forKey:kFxGripFCPXMLCustomDataKey];
		[inner finishEncoding];
		if (inner.error != nil) {
			return nil;
		}
		// An immutable copy archives as plain data and the flag as a number object, as in the
		// data Final Cut Pro exports.
		NSKeyedArchiver *outer = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
		NSData *innerData = [inner.encodedData copy];
		[outer encodeObject:innerData forKey:kFxGripFCPXMLBlindDataKey];
		[outer encodeObject:@NO forKey:kFxGripFCPXMLDataIsLegacyKey];
		[outer finishEncoding];
		return outer.error == nil ? [outer.encodedData copy] : nil;
	} @catch (NSException *exception) {
		return nil;
	}
}

+ (id)objectForCustomData:(NSData *)data classes:(NSSet<Class> *)classes
{
	if (![data isKindOfClass:NSData.class] || data.length == 0) {
		return nil;
	}
	@try {
		NSError *error = nil;
		NSKeyedUnarchiver *outer = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error];
		if (outer == nil) {
			return nil;
		}
		NSData *blind = [outer decodeObjectOfClass:NSData.class forKey:kFxGripFCPXMLBlindDataKey];
		NSNumber *legacy = [outer decodeObjectOfClass:NSNumber.class forKey:kFxGripFCPXMLDataIsLegacyKey];
		[outer finishDecoding];
		// Legacy data is an older, non-keyed archive, which stays unread.
		if (![blind isKindOfClass:NSData.class] || blind.length == 0 || legacy.boolValue) {
			return nil;
		}
		NSKeyedUnarchiver *inner = [[NSKeyedUnarchiver alloc] initForReadingFromData:blind error:&error];
		if (inner == nil) {
			return nil;
		}
		id object = [inner decodeObjectOfClasses:classes ?: FxGripFCPXMLPropertyListClasses() forKey:kFxGripFCPXMLCustomDataKey];
		[inner finishDecoding];
		return object;
	} @catch (NSException *exception) {
		return nil;
	}
}

@end

#pragma mark -

@interface FxGripFCPXMLMotionValue ()
@property (nonatomic, readwrite) NSUInteger keypointCount;
@end

@implementation FxGripFCPXMLMotionValue

- (instancetype)init
{
	self = [super init];
	if (self) {
		_parameterName = @"";
		_channelFlags = FxGripFCPXMLMotionDefaultChannelFlags;
		_documentVersion = FxGripFCPXMLMotionDocumentVersion;
	}
	return self;
}

+ (instancetype)motionValueWithParameterName:(NSString *)name parameterID:(NSUInteger)parameterID
{
	FxGripFCPXMLMotionValue *value = [[self alloc] init];
	value.parameterName = name ?: @"";
	value.parameterID = parameterID;
	return value;
}

/*! The first child element with a name, or nil. */
static NSXMLElement *FxGripFCPXMLMotionChild(NSXMLElement *element, NSString *name)
{
	return [element elementsForName:name].firstObject;
}

/*! A whole number in an attribute or element text; `found` reports whether it parsed. */
static unsigned long long FxGripFCPXMLMotionNumber(NSString *text, BOOL *found)
{
	unsigned long long number = 0;
	NSScanner *scanner = [NSScanner scannerWithString:text ?: @""];
	BOOL scanned = text.length > 0 && [scanner scanUnsignedLongLong:&number] && scanner.isAtEnd;
	if (found != NULL) {
		*found = scanned;
	}
	return scanned ? number : 0;
}

+ (instancetype)motionValueWithString:(NSString *)string
{
	if (![FxGripFCPXMLValue isMotionEncodedString:string]) {
		return nil;
	}
	NSData *document = [[NSData alloc] initWithBase64EncodedString:string options:NSDataBase64DecodingIgnoreUnknownCharacters];
	if (document.length == 0) {
		return nil;
	}
	NSError *error = nil;
	NSXMLDocument *xml = [[NSXMLDocument alloc] initWithData:document options:NSXMLNodeLoadExternalEntitiesNever error:&error];
	NSXMLElement *root = xml.rootElement;
	NSXMLElement *parameter = [root.name isEqualToString:@"ozml"] ? FxGripFCPXMLMotionChild(root, @"parameter") : nil;
	BOOL hasID = NO;
	unsigned long long parameterID = FxGripFCPXMLMotionNumber([parameter attributeForName:@"id"].stringValue, &hasID);
	if (parameter == nil || !hasID) {
		return nil;
	}
	FxGripFCPXMLMotionValue *value = [[self alloc] init];
	value.parameterName = [parameter attributeForName:@"name"].stringValue ?: @"";
	value.parameterID = (NSUInteger)parameterID;
	NSString *version = [root attributeForName:@"version"].stringValue;
	if (version.length > 0) {
		value.documentVersion = version;
	}
	BOOL hasFlags = NO;
	unsigned long long flags = FxGripFCPXMLMotionNumber([parameter attributeForName:@"flags"].stringValue, &hasFlags);
	if (!hasFlags) {
		flags = FxGripFCPXMLMotionNumber(FxGripFCPXMLMotionChild(parameter, @"flags").stringValue, &hasFlags);
	}
	if (hasFlags) {
		value.channelFlags = flags;
	}
	value.keypointCount = (NSUInteger)FxGripFCPXMLMotionNumber(FxGripFCPXMLMotionChild(parameter, @"numberOfKeypoints").stringValue, NULL);
	value.defaultData = [FxGripFCPXMLValue dataForMotionString:FxGripFCPXMLMotionChild(parameter, @"defaultVal").stringValue];
	value.data = [FxGripFCPXMLValue dataForMotionString:FxGripFCPXMLMotionChild(parameter, @"dataValue").stringValue];
	return value;
}

/*! Text escaped for an XML attribute in double quotes. */
static NSString *FxGripFCPXMLMotionEscaped(NSString *text)
{
	NSMutableString *escaped = [NSMutableString stringWithString:text ?: @""];
	[escaped replaceOccurrencesOfString:@"&" withString:@"&amp;" options:NSLiteralSearch range:NSMakeRange(0, escaped.length)];
	[escaped replaceOccurrencesOfString:@"<" withString:@"&lt;" options:NSLiteralSearch range:NSMakeRange(0, escaped.length)];
	[escaped replaceOccurrencesOfString:@">" withString:@"&gt;" options:NSLiteralSearch range:NSMakeRange(0, escaped.length)];
	[escaped replaceOccurrencesOfString:@"\"" withString:@"&quot;" options:NSLiteralSearch range:NSMakeRange(0, escaped.length)];
	return escaped;
}

- (NSString *)string
{
	NSData *data = self.data;
	if (data == nil) {
		return nil;
	}
	// The text Final Cut Pro 13.0.1 exports, line for line. Without a default of its own the
	// value stands in, so the fragment keeps both elements.
	NSString *flags = [NSString stringWithFormat:@"%llu", self.channelFlags];
	NSMutableString *text = [NSMutableString string];
	[text appendString:@"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE ozxmlscene>\n"];
	[text appendFormat:@"<ozml version=\"%@\">\n\n", FxGripFCPXMLMotionEscaped(self.documentVersion)];
	[text appendString:@"<factory id=\"1\" uuid=\"6f69a722e95c4b7a870bfb0345c9f167\">\n"
					   @"\t<description>Channel</description>\n"
					   @"\t<manufacturer>Apple</manufacturer>\n"
					   @"\t<version>1</version>\n"
					   @"</factory>\n\n\n"];
	[text appendFormat:@"<parameter name=\"%@\" id=\"%lu\" flags=\"%@\">\n",
	 FxGripFCPXMLMotionEscaped(self.parameterName), (unsigned long)self.parameterID, flags];
	[text appendFormat:@"\t<flags>%@</flags>\n\t<numberOfKeypoints>0</numberOfKeypoints>\n", flags];
	[text appendFormat:@"\t<defaultVal>%@</defaultVal>\n", [FxGripFCPXMLValue motionStringForData:self.defaultData ?: data]];
	[text appendFormat:@"\t<dataValue>%@</dataValue>\n", [FxGripFCPXMLValue motionStringForData:data]];
	[text appendString:@"</parameter>\n\n</ozml>\n"];
	return [[text dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
}

- (id)objectWithClasses:(NSSet<Class> *)classes
{
	return [FxGripFCPXMLValue objectForCustomData:self.data classes:classes];
}

- (id)defaultObjectWithClasses:(NSSet<Class> *)classes
{
	return [FxGripFCPXMLValue objectForCustomData:self.defaultData classes:classes];
}

- (BOOL)setObject:(id<NSSecureCoding>)object
{
	NSData *data = [FxGripFCPXMLValue customDataForObject:object];
	if (data == nil) {
		return NO;
	}
	self.data = data;
	return YES;
}

- (BOOL)setDefaultObject:(id<NSSecureCoding>)object
{
	NSData *data = [FxGripFCPXMLValue customDataForObject:object];
	if (data == nil) {
		return NO;
	}
	self.defaultData = data;
	return YES;
}

- (id)copyWithZone:(NSZone *)zone
{
	FxGripFCPXMLMotionValue *copy = [[self.class allocWithZone:zone] init];
	copy.parameterName = self.parameterName;
	copy.parameterID = self.parameterID;
	copy.channelFlags = self.channelFlags;
	copy.documentVersion = self.documentVersion;
	copy.keypointCount = self.keypointCount;
	copy.defaultData = self.defaultData;
	copy.data = self.data;
	return copy;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@ (%lu) flags=%llu data=%lu bytes>", NSStringFromClass(self.class),
			self.parameterName, (unsigned long)self.parameterID, self.channelFlags, (unsigned long)self.data.length];
}

@end
