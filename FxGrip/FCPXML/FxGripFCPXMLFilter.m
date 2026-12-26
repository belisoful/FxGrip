/*!
	@file       FxGripFCPXMLFilter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-10-10
	@header     FxGripFCPXMLFilter
	@abstract   The `filter-video`, `filter-audio`, and `filter-video-mask` elements.
	@discussion Introduced in FxGrip 0.1.0. See FxGripFCPXMLFilter.h.
*/

#import <FxGrip/FxGripFCPXMLFilter.h>
#import <FxGrip/FxGripFCPXMLResources.h>
#import <FxGrip/FxGripFCPXMLDocument.h>
#import <FxGrip/FxGripFCPXMLValue.h>

NSString *const FxGripFCPXMLDataKeyEffectData = @"effectData";
NSString *const FxGripFCPXMLDataKeyEffectConfig = @"effectConfig";

#pragma mark - Data

@implementation FxGripFCPXMLData

+ (NSString *)elementName { return @"data"; }

+ (instancetype)dataWithKey:(NSString *)key data:(NSData *)data
{
	FxGripFCPXMLData *element = [[self alloc] init];
	element.key = key;
	element.data = data;
	return element;
}

- (NSString *)key { return [self stringForAttribute:@"key"]; }
- (void)setKey:(NSString *)key { [self setString:key forAttribute:@"key"]; }

- (NSData *)data
{
	NSString *text = self.stringValue;
	if (text == nil) {
		return nil;
	}
	return [[NSData alloc] initWithBase64EncodedString:text options:NSDataBase64DecodingIgnoreUnknownCharacters];
}

- (void)setData:(NSData *)data
{
	self.stringValue = data ? [data base64EncodedStringWithOptions:0] : nil;
}

@end

#pragma mark - Filter

@implementation FxGripFCPXMLFilter

+ (NSString *)elementName { return @"filter-video"; }
+ (NSArray<NSString *> *)elementNames { return @[@"filter-video", @"filter-audio"]; }

+ (instancetype)videoFilterWithEffectIdentifier:(NSString *)identifier name:(NSString *)name
{
	FxGripFCPXMLFilter *filter = [[self alloc] initWithElementName:@"filter-video"];
	filter.effectIdentifier = identifier;
	filter.filterName = name;
	return filter;
}

+ (instancetype)audioFilterWithEffectIdentifier:(NSString *)identifier name:(NSString *)name
{
	FxGripFCPXMLFilter *filter = [[self alloc] initWithElementName:@"filter-audio"];
	filter.effectIdentifier = identifier;
	filter.filterName = name;
	return filter;
}

- (NSString *)effectIdentifier { return [self stringForAttribute:@"ref"]; }
- (void)setEffectIdentifier:(NSString *)identifier { [self setString:identifier forAttribute:@"ref"]; }
- (NSString *)filterName { return [self stringForAttribute:@"name"]; }
- (void)setFilterName:(NSString *)name { [self setString:name forAttribute:@"name"]; }
- (NSString *)nameOverride { return [self stringForAttribute:@"nameOverride"]; }
- (void)setNameOverride:(NSString *)name { [self setString:name forAttribute:@"nameOverride"]; }
- (NSString *)presetIdentifier { return [self stringForAttribute:@"presetID"]; }
- (void)setPresetIdentifier:(NSString *)identifier { [self setString:identifier forAttribute:@"presetID"]; }
- (BOOL)enabled { return [self boolForAttribute:@"enabled" defaultValue:YES]; }

- (void)setEnabled:(BOOL)enabled
{
	if (enabled) {
		[self removeAttribute:@"enabled"];
	} else {
		[self setBool:NO forAttribute:@"enabled"];
	}
}

- (BOOL)isVideo { return [self.name isEqualToString:@"filter-video"]; }
- (BOOL)isAudio { return [self.name isEqualToString:@"filter-audio"]; }

- (NSArray<FxGripFCPXMLParam *> *)params { return [self childrenNamed:@"param"]; }
- (NSArray<FxGripFCPXMLData *> *)dataElements { return [self childrenNamed:@"data"]; }

- (FxGripFCPXMLParam *)paramWithKey:(NSString *)key
{
	if (key == nil) {
		return nil;
	}
	for (FxGripFCPXMLParam *param in self.params) {
		if ([param.key isEqualToString:key]) {
			return param;
		}
	}
	return nil;
}

- (FxGripFCPXMLParam *)paramNamed:(NSString *)name
{
	if (name == nil) {
		return nil;
	}
	for (FxGripFCPXMLParam *param in self.params) {
		if ([param.paramName isEqualToString:name]) {
			return param;
		}
	}
	return nil;
}

- (FxGripFCPXMLParam *)paramWithKey:(NSString *)key orName:(NSString *)name
{
	return [self paramWithKey:key] ?: [self paramNamed:name];
}

- (void)addParam:(FxGripFCPXMLParam *)param
{
	[self addChild:param];
}

- (void)removeParam:(FxGripFCPXMLParam *)param
{
	[self removeChild:param];
}

- (FxGripFCPXMLParam *)setValue:(NSString *)value forParamNamed:(NSString *)name key:(NSString *)key
{
	FxGripFCPXMLParam *param = [self paramWithKey:key orName:name];
	if (param == nil) {
		param = [FxGripFCPXMLParam paramWithName:name key:key value:nil];
		[self addParam:param];
	}
	param.value = value;
	return param;
}

- (FxGripFCPXMLData *)dataForKey:(NSString *)key
{
	for (FxGripFCPXMLData *data in self.dataElements) {
		if ([data.key isEqualToString:key]) {
			return data;
		}
	}
	return nil;
}

- (void)setData:(NSData *)data forKey:(NSString *)key
{
	FxGripFCPXMLData *element = [self dataForKey:key];
	if (data == nil) {
		[self removeChild:element];
		return;
	}
	if (element == nil) {
		element = [FxGripFCPXMLData dataWithKey:key data:data];
		// DTD order: data*, param*.
		FxGripFCPXMLElement *firstParam = [self firstChildNamed:@"param"];
		if (firstParam != nil) {
			[self insertChild:element atIndex:firstParam.xmlElement.index];
		} else {
			[self addChild:element];
		}
		return;
	}
	element.data = data;
}

- (FxGripFCPXMLEffect *)effect
{
	FxGripFCPXMLDocument *document = self.document;
	if (!document.hasResources) {
		return nil;
	}
	FxGripFCPXMLResource *resource = [document.resources resourceWithIdentifier:self.effectIdentifier];
	return [resource isKindOfClass:FxGripFCPXMLEffect.class] ? (FxGripFCPXMLEffect *)resource : nil;
}

- (NSString *)templateKeyPrefix
{
	NSString *shared = nil;
	for (FxGripFCPXMLParam *param in self.params) {
		NSString *prefix = param.templateKeyPrefix;
		if (prefix == nil) {
			continue;
		}
		if (shared != nil && ![shared isEqualToString:prefix]) {
			return nil;
		}
		shared = prefix;
	}
	return shared;
}

@end

#pragma mark - Template reference

@interface FxGripFCPXMLTemplateReference ()
@property (readwrite, copy) NSString *uid;
@property (readwrite, copy, nullable) NSString *name;
@property (readwrite, copy, nullable) NSString *source;
@property (readwrite, copy, nullable) NSString *keyPrefix;
@property (readwrite, copy) NSDictionary<NSNumber *, FxGripFCPXMLMotionValue *> *exportedCustomValues;
@end

@implementation FxGripFCPXMLTemplateReference

- (instancetype)init
{
	self = [super init];
	if (self) {
		_exportedCustomValues = @{};
	}
	return self;
}

/*! The custom values among a filter's params, by parameter ID. A reference with a key prefix
	takes the params under that prefix alone. */
- (NSDictionary<NSNumber *, FxGripFCPXMLMotionValue *> *)customValuesOfFilter:(FxGripFCPXMLFilter *)filter
{
	NSMutableDictionary<NSNumber *, FxGripFCPXMLMotionValue *> *values = [NSMutableDictionary dictionary];
	for (FxGripFCPXMLParam *param in filter.params) {
		NSNumber *parameterID = [self parameterIDForKey:param.key];
		if (parameterID == nil || param.templateKeyPrefix == nil) {
			continue;
		}
		FxGripFCPXMLMotionValue *value = [FxGripFCPXMLMotionValue motionValueWithString:param.value];
		if (value != nil) {
			values[parameterID] = value;
		}
	}
	return values;
}

+ (instancetype)referenceWithUID:(NSString *)uid name:(NSString *)name source:(NSString *)source keyPrefix:(NSString *)keyPrefix
{
	if (![uid isKindOfClass:NSString.class] || ![FxGripFCPXMLEffect isTemplateUID:uid]) {
		return nil;
	}
	if (keyPrefix != nil) {
		// A prefix is valid when a parameter ID appended to it gives a template key path back.
		NSString *key = [keyPrefix isKindOfClass:NSString.class] ? [FxGripFCPXMLParam keyWithTemplateKeyPrefix:keyPrefix parameterID:0] : nil;
		if (keyPrefix.length == 0 || ![[FxGripFCPXMLParam templateKeyPrefixForKey:key] isEqualToString:keyPrefix]) {
			return nil;
		}
	}
	FxGripFCPXMLTemplateReference *reference = [[self alloc] init];
	reference.uid = uid;
	reference.name = name.length > 0 ? name : nil;
	reference.source = source.length > 0 ? source : nil;
	reference.keyPrefix = keyPrefix;
	return reference;
}

+ (instancetype)referenceWithPropertyListEntry:(id)entry
{
	if ([entry isKindOfClass:NSString.class]) {
		return [self referenceWithUID:entry name:nil source:nil keyPrefix:nil];
	}
	if (![entry isKindOfClass:NSDictionary.class]) {
		return nil;
	}
	NSDictionary *dictionary = entry;
	id uid = dictionary[kFxGripTemplateProperty_UID];
	id name = dictionary[kFxGripTemplateProperty_Name];
	id keyPrefix = dictionary[kFxGripTemplateProperty_KeyPrefix];
	if (![uid isKindOfClass:NSString.class]
		|| (name != nil && ![name isKindOfClass:NSString.class])
		|| (keyPrefix != nil && ![keyPrefix isKindOfClass:NSString.class])) {
		return nil;
	}
	return [self referenceWithUID:uid name:name source:nil keyPrefix:keyPrefix];
}

+ (NSArray<FxGripFCPXMLTemplateReference *> *)referencesWithPropertyList:(id)propertyList
{
	NSArray *entries = nil;
	if ([propertyList isKindOfClass:NSArray.class]) {
		entries = propertyList;
	} else if (propertyList != nil) {
		entries = @[propertyList];
	}
	NSMutableArray<FxGripFCPXMLTemplateReference *> *references = [NSMutableArray array];
	for (id entry in entries) {
		FxGripFCPXMLTemplateReference *reference = [self referenceWithPropertyListEntry:entry];
		if (reference != nil) {
			[references addObject:reference];
		}
	}
	return references;
}

+ (instancetype)referenceWithFilter:(FxGripFCPXMLFilter *)filter
{
	FxGripFCPXMLEffect *effect = filter.effect;
	if (!effect.isMotionTemplate) {
		return nil;
	}
	FxGripFCPXMLTemplateReference *reference = [self referenceWithUID:effect.uid name:effect.resourceName
																 source:effect.source keyPrefix:filter.templateKeyPrefix];
	reference.exportedCustomValues = [reference customValuesOfFilter:filter];
	return reference;
}

- (instancetype)referenceCompletedFromFilter:(FxGripFCPXMLFilter *)filter
{
	FxGripFCPXMLEffect *effect = filter.effect;
	if (effect == nil || ![effect.uid isEqualToString:self.uid]) {
		return self;
	}
	FxGripFCPXMLTemplateReference *completed = [self.class referenceWithUID:self.uid
																		name:self.name ?: effect.resourceName
																	  source:self.source ?: effect.source
																   keyPrefix:self.keyPrefix ?: filter.templateKeyPrefix];
	if (completed == nil) {
		return self;
	}
	// The filter's custom values fill in for the parameters this reference has none for.
	NSMutableDictionary<NSNumber *, FxGripFCPXMLMotionValue *> *values = [[completed customValuesOfFilter:filter] mutableCopy];
	[values addEntriesFromDictionary:self.exportedCustomValues];
	completed.exportedCustomValues = values;
	return completed;
}

- (NSString *)keyForParameterID:(NSUInteger)parameterID
{
	return [FxGripFCPXMLParam keyWithTemplateKeyPrefix:self.keyPrefix ?: @"" parameterID:parameterID];
}

- (NSNumber *)parameterIDForKey:(NSString *)key
{
	NSString *prefix = [FxGripFCPXMLParam templateKeyPrefixForKey:key];
	if (prefix != nil && self.keyPrefix != nil && ![prefix isEqualToString:self.keyPrefix]) {
		return nil;
	}
	return [FxGripFCPXMLParam parameterIDForKey:key];
}

- (FxGripFCPXMLEffect *)effectInResources:(FxGripFCPXMLResources *)resources
{
	FxGripFCPXMLEffect *effect = [resources effectForTemplateUID:self.uid name:self.name];
	if (self.source != nil && effect.source == nil) {
		effect.source = self.source;
	}
	return effect;
}

- (id)copyWithZone:(NSZone *)zone
{
	return self;
}

- (BOOL)isEqual:(id)object
{
	if (object == self) {
		return YES;
	}
	if (![object isKindOfClass:FxGripFCPXMLTemplateReference.class]) {
		return NO;
	}
	FxGripFCPXMLTemplateReference *other = object;
	return [self.uid isEqualToString:other.uid]
		&& (self.name == other.name || [self.name isEqualToString:other.name])
		&& (self.source == other.source || [self.source isEqualToString:other.source])
		&& (self.keyPrefix == other.keyPrefix || [self.keyPrefix isEqualToString:other.keyPrefix]);
}

- (NSUInteger)hash
{
	return self.uid.hash ^ self.keyPrefix.hash;
}

- (NSString *)description
{
	return [NSString stringWithFormat:@"<%@ %@ keyPrefix=%@>", self.className, self.uid, self.keyPrefix ?: @"none"];
}

@end

#pragma mark - Filter mask

@implementation FxGripFCPXMLFilterMask

+ (NSString *)elementName { return @"filter-video-mask"; }

- (BOOL)enabled { return [self boolForAttribute:@"enabled" defaultValue:YES]; }
- (void)setEnabled:(BOOL)enabled { [self setBool:enabled forAttribute:@"enabled"]; }
- (BOOL)inverted { return [self boolForAttribute:@"inverted" defaultValue:NO]; }
- (void)setInverted:(BOOL)inverted { [self setBool:inverted forAttribute:@"inverted"]; }

- (NSArray<FxGripFCPXMLElement *> *)masks
{
	NSMutableArray *masks = [NSMutableArray array];
	for (FxGripFCPXMLElement *child in self.children) {
		if ([child.name isEqualToString:@"mask-shape"] || [child.name isEqualToString:@"mask-isolation"]) {
			[masks addObject:child];
		}
	}
	return masks;
}

- (FxGripFCPXMLFilter *)innerFilter
{
	return [self childrenNamed:@"filter-video"].firstObject;
}

- (FxGripFCPXMLFilter *)outerFilter
{
	NSArray *filters = [self childrenNamed:@"filter-video"];
	return filters.count > 1 ? filters[1] : nil;
}

@end
