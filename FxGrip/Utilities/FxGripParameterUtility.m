/*!
	@file       FxGripParameterUtility.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripParameterUtility
	@abstract   Implements parameter type and flag conversion and configuration preprocessing.
	@discussion Introduced in FxGrip 0.1.0. The type and flag maps are static tables, inverted on
	            demand for the reverse lookups. Flattening unfolds group parameters into the flat
	            list and stamps each child's parent ID. The target-preset pass builds a dispatch
	            table keyed by parameter ID and rewrites the named configurations in place.
*/

#import "FxGripParameterUtility.h"
#import "FxGripPluginInfo.h"
#import "FxGripShaderMetadata.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import <BEFoundation/NSArray+BExtension.h>
#import <BEFoundation/NSDictionary+BExtension.h>
#import <BEFoundation/BEMutable.h>

// Configurations carry the type as a name or a number.
static FxParameterType FxGripConfigParameterType(NSDictionary *config)
{
	id value = config[kFxParameterProperty_Type];
	if ([value isKindOfClass:NSNumber.class]) {
		return ((NSNumber*)value).intValue;
	}
	if ([value isKindOfClass:NSString.class]) {
		return [FxGripParameterUtility parameterTypeFromString:value];
	}
	return FxParameterType_None;
}

/*!
	@abstract	Converts FxPlug parameter types and flags and preprocesses configurations.
	@discussion	Introduced in FxGrip 0.1.0. The class is a stateless collection of class methods.
*/
@implementation FxGripParameterUtility


+ (NSDictionary<NSString*, NSNumber*>*_Nonnull)parameterTypes
{
	static NSDictionary<NSString*, NSNumber*> *typeMap = @{
		kFxParameterType_Angle: @(FxParameterType_Angle),
		kFxParameterType_RGBA: @(FxParameterType_RGBA),
		kFxParameterType_RGB: @(FxParameterType_RGB),
		kFxParameterType_Custom: @(FxParameterType_Custom),
		kFxParameterType_Float: @(FxParameterType_Float),
		kFxParameterType_FontMenu: @(FxParameterType_FontMenu),
		kFxParameterType_Gradient: @(FxParameterType_Gradient),
		kFxParameterType_Help: @(FxParameterType_Help),
		kFxParameterType_Histogram: @(FxParameterType_Histogram),
		kFxParameterType_Integer: @(FxParameterType_Int),
		kFxParameterType_ImageRef: @(FxParameterType_ImageRef),
		kFxParameterType_PathID: @(FxParameterType_PathID),
		kFxParameterType_Percent: @(FxParameterType_Percent),
		kFxParameterType_Point: @(FxParameterType_Point),
		kFxParameterType_Menu: @(FxParameterType_Menu),
		kFxParameterType_PushButton: @(FxParameterType_PushButton),
		kFxParameterType_String: @(FxParameterType_String),
		kFxParameterType_Toggle: @(FxParameterType_Toggle),
		kFxParameterType_Group: @(FxParameterType_Group),
		
		//Custom Types
		kFxParameterType_Section: @(FxParameterType_Section),
		kFxParameterType_Random: @(FxParameterType_Random),
		kFxParameterType_Capsule: @(FxParameterType_Capsule),
		kFxParameterType_Banner: @(FxParameterType_Banner),
		kFxParameterType_Presets: @(FxParameterType_Presets),
		kFxParameterType_Status: @(FxParameterType_Status),
		kFxParameterType_Progress: @(FxParameterType_Progress),
		kFxParameterType_Switch: @(FxParameterType_Switch),
		kFxParameterType_Divider: @(FxParameterType_Divider),
		kFxParameterType_WebView: @(FxParameterType_WebView),
		kFxParameterType_VideoView: @(FxParameterType_VideoView),
		kFxParameterType_LiveImage: @(FxParameterType_LiveImage),
		kFxParameterType_TrackingOpacity: @(FxParameterType_TrackingOpacity),
		kFxParameterType_Analyzer: @(FxParameterType_Analyzer),
		kFxParameterType_ObjectTracker: @(FxParameterType_ObjectTracker),
		kFxParameterType_PathData: @(FxParameterType_PathData),
		kFxParameterType_Curves: @(FxParameterType_Curves),

	};
	return typeMap;
}
+ (const NSDictionary<NSNumber*, NSString*>*)typeParameters
{
	static NSDictionary* parameterTypes = nil;
	if(parameterTypes == nil){
		parameterTypes = self.parameterTypes;
		parameterTypes = [NSDictionary dictionaryWithObjects:[parameterTypes allKeys] forKeys:[parameterTypes allValues]];
	}
	return parameterTypes;
}


/*!
	@method		parameterTypeFromString:
	@abstract	The FxParameterType for a type string.
	@discussion	Introduced in FxGrip 0.1.0. A known lowercase name maps through the table. A
				four-character ASCII name that names no entry decodes as its big-endian FourCC.
				Otherwise the result is FxParameterType_None. */
+ (FxParameterType)parameterTypeFromString:(NSString* _Nullable)type
{
	if (type != nil) {
		NSNumber *result = self.parameterTypes[type.lowercaseString];
		if (result != nil) {
			return result.intValue;
		}
		if (type.length == 4) {
			return [self parameterTypeFromFourCharacterCode:type];
		}
	}
	return FxParameterType_None;
}

/*! The big-endian FourCC of a four-character ASCII string; FxParameterType_None for any other text. */
+ (FxParameterType)parameterTypeFromFourCharacterCode:(NSString *)type
{
	char characters[5];
	if (![type getCString:characters maxLength:sizeof(characters) encoding:NSASCIIStringEncoding]) {
		return FxParameterType_None;
	}
	UInt32 code = 0;
	memcpy(&code, characters, sizeof(code));
	return (FxParameterType)CFSwapInt32BigToHost(code);
}


/*! @abstract The type string for an FxParameterType, or nil when the type has no name. */
+ (NSString* _Nullable)parameterTypeString:(FxParameterType)type
{
	return self.typeParameters[@(type)];
}





+ (NSDictionary<NSString*, NSNumber*>*)flagValues
{
	static NSDictionary *flagValues = @{
		kParameterFlagString_NOT_ANIMATABLE:@(kFxParameterFlag_NOT_ANIMATABLE),
		kParameterFlagString_HIDDEN: @(kFxParameterFlag_HIDDEN),
		kParameterFlagString_DISABLED: @(kFxParameterFlag_DISABLED),
		kParameterFlagString_COLLAPSED: @(kFxParameterFlag_COLLAPSED),
		kParameterFlagString_DONT_SAVE: @(kFxParameterFlag_DONT_SAVE),
		kParameterFlagString_DONT_DISPLAY: @(kFxParameterFlag_DONT_DISPLAY_IN_DASHBOARD),
		kParameterFlagString_CUSTOM_UI: @(kFxParameterFlag_CUSTOM_UI),
		kParameterFlagString_IGNORE_MIN_MAX: @(kFxParameterFlag_IGNORE_MINMAX),
		kParameterFlagString_CURVE_EDITOR_HIDDEN: @(kFxParameterFlag_CURVE_EDITOR_HIDDEN),
		kParameterFlagString_DONT_REMAP_COLORS: @(kFxParameterFlag_DONT_REMAP_COLORS),
		kParameterFlagString_FULL_VIEW_WIDTH: @(kFxParameterFlag_USE_FULL_VIEW_WIDTH),
			
		kParameterFlagString_PRESETNOMETA: @(kFxParameterFlag_PRESETNOMETA),
		kParameterFlagString_PRESETNOTAGS: @(kFxParameterFlag_PRESETNOTAGS),
		kParameterFlagString_PRESETNOVALUE: @(kFxParameterFlag_PRESETNOVALUE),
		kParameterFlagString_NO_STATE: @(kFxParameterFlag_NOSTATE),
			
		kParameterFlagString_NO_DEBUG: @(kFxParameterFlag_NO_DEBUG),
		kParameterFlagString_IN_DEBUG_MODE: @(kFxParameterFlag_IN_DEBUG_MODE),
		kParameterFlagString_HIDDEN_PROXY: @(kFxParameterFlag_HIDDEN_PROXY),
		};
	return flagValues;
}

+ (NSDictionary<NSNumber*, NSString*>*)valueFlags
{
	static NSDictionary* valueFlags = 0;
	if(valueFlags == 0){
		valueFlags = self.flagValues;
		valueFlags = [NSDictionary dictionaryWithObjects:[valueFlags allKeys] forKeys:[valueFlags allValues]];
	}
	return valueFlags;
}

/*! @abstract The flag string for a single-bit flag value; nil when zero or more than one bit is set. */
+ (NSString* _Nullable) convertToFlag:(FxParameterFlags)flag
{
	//__builtin_popcountl for long
	int count = __builtin_popcount(flag);
	if (count == 1) {
		return self.valueFlags[@(flag)];
	} else if (count) {
		return nil;
	}
	return nil;
}
/*! @abstract The flag strings for every bit set in the mask. */
+ (NSArray<NSString*>*) convertToFlags:(FxParameterFlags)flag
{
	//__builtin_popcountl for long
	int count = __builtin_popcount(flag);
	NSMutableArray *arr = [NSMutableArray.alloc initWithCapacity:count];
	while (flag != 0) {
		FxParameterFlags f = flag;
		flag &= (flag - 1);
		f ^= flag;
		[arr addObject:[self convertToFlag:f]];
	}
	return [arr copy];
}

/*! @abstract The flag bit for a flag string; the default flag when the string names none. */
+ (FxParameterFlags) convertFlag:(nullable NSString*)flag
{
	NSDictionary *flagValues = self.flagValues;
	if (flag != nil) {
		NSNumber *intFlag = [flagValues objectForKey:flag];
		if (intFlag != nil) {
			return [intFlag unsignedIntValue];
		}
	}
	return kFxParameterFlag_DEFAULT;
}

/*!
	@method		convertFlags:
	@abstract	The combined flag mask for a flag string, dictionary, or array of flag strings.
	@discussion	Introduced in FxGrip 0.1.0. A string splits on the separator set. A dictionary
				contributes its values. Each named flag is OR-ed into the result. */
+ (FxParameterFlags)convertFlags:(nullable id)flags
{
	FxParameterFlags result = kFxParameterFlag_DEFAULT;
	
	if (flags) {
		if ([flags isKindOfClass:[NSString class]]) {
			flags = [flags componentsSeparatedByCharactersInSet:[FxGripPluginInfo separatorSet]];
		} else if ([flags isKindOfClass:[NSDictionary class]]) {
			flags = ((NSDictionary*)flags).allValues;
		}
		if ([flags isKindOfClass:[NSArray class]]) {
			for(NSString *flag in flags) {
				result |= [self convertFlag:flag];
			}
		}
	}
	return result;
}


+ (NSArray<NSString*>*_Nonnull)unknownFlagsInFlags:(nullable id)flags
{
	if ([flags isKindOfClass:NSString.class]) {
		flags = [(NSString *)flags splitByHumanDividers];
	} else if ([flags isKindOfClass:NSDictionary.class]) {
		flags = ((NSDictionary *)flags).allValues;
	}
	NSMutableArray<NSString*> *unknown = [NSMutableArray array];
	if (![flags isKindOfClass:NSArray.class]) {
		return unknown;
	}
	NSDictionary<NSString*, NSNumber*> *flagValues = self.flagValues;
	for (id entry in (NSArray *)flags) {
		if (![entry isKindOfClass:NSString.class]) {
			continue;
		}
		NSString *name = entry;
		if ([name hasPrefix:@"-"] || [name hasPrefix:@"+"]) {
			name = [name substringFromIndex:1];
		}
		if (name.length > 0 && flagValues[name] == nil) {
			[unknown addObject:name];
		}
	}
	return unknown;
}

+ (NSUInteger)logUnknownFlagsOfParameter:(nonnull NSDictionary *)parameter
{
	NSArray<NSString*> *unknown = [self unknownFlagsInFlags:parameter[kFxParameterProperty_Flags]];
	if (unknown.count == 0) {
		return 0;
	}
	NSUInteger warnings = 0;
	for (NSString *name in unknown) {
		NSString *warning = [NSString stringWithFormat:@"parameter %@ \"%@\" has the unknown flag \"%@\", which sets nothing.",
							 parameter[kFxParameterProperty_Id], parameter[kFxParameterProperty_Name], name];
		if (self.flagValues[name.lowercaseString] != nil) {
			warning = [warning stringByAppendingFormat:@" The flag is \"%@\".", name.lowercaseString];
		}
		warnings += [self logOnce:warning] ? 1 : 0;
	}
	return warnings;
}

+ (BOOL)logOnce:(nonnull NSString *)warning
{
	static NSMutableSet<NSString*> *logged = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		logged = [NSMutableSet.alloc init];
	});
	@synchronized (logged) {
		if ([logged containsObject:warning]) {
			return NO;
		}
		[logged addObject:warning];
	}
	NSLog(@"FxGrip Warning: %@", warning);
	return YES;
}


#pragma mark Record Checks

/*! The keys FxGrip reads from a parameter's record, whatever the type. */
+ (nonnull NSSet<NSString*> *)commonRecordKeys
{
	static NSSet<NSString*> *keys = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		keys = [NSSet.alloc initWithObjects:
				kFxParameterProperty_Id, kFxParameterProperty_Type, kFxParameterProperty_Name,
				kFxParameterProperty_Description, kFxParameterProperty_Flags, kFxParameterProperty_Tags,
				kFxParameterProperty_Meta, kFxParameterProperty_Default, kFxParameterProperty_ResetValue,
				kFxParameterProperty_ParentId, kFxParameterProperty_TargetPreset, kFxParameterProperty_ClassName,
				kFxParameterProperty_Factory, kFxParameterProperty_ExtensionKey, kFxParameterProperty_DeclaredType,
				kFxParameterProperty_CustomClass, kFxParameterProperty_CustomClasses, kFxParameterProperty_CustomHelp,
				kFxParameterProperty_Selector, kFxParameterProperty_SelectorObject, kFxParameterProperty_Index,
				kFxParameterProperty_Time, kFxGripShaderProperty_Key, kFxParameterProperty_ColorSpace, nil];
	});
	return keys;
}

/*! The keys that belong to some types only, with those types. */
+ (nonnull NSDictionary<NSString*, NSSet<NSNumber*>*> *)typedRecordKeys
{
	static NSDictionary<NSString*, NSSet<NSNumber*>*> *keys = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSSet *numbers = [NSSet setWithObjects:@(FxParameterType_Float), @(FxParameterType_Int), @(FxParameterType_Percent), @(FxParameterType_Angle), nil];
		NSSet *colors = [NSSet setWithObjects:@(FxParameterType_RGB), @(FxParameterType_RGBA), nil];
		NSSet *points = [NSSet setWithObject:@(FxParameterType_Point)];
		NSSet *gradients = [NSSet setWithObject:@(FxParameterType_Gradient)];
		NSSet *menus = [NSSet setWithObject:@(FxParameterType_Menu)];
		keys = [NSDictionary.alloc initWithObjectsAndKeys:
				numbers, kFxParameterProperty_Minimum, numbers, kFxParameterProperty_Maximum,
				numbers, kFxParameterProperty_SliderMinimum, numbers, kFxParameterProperty_SliderMaximum,
				numbers, kFxParameterProperty_Delta,
				colors, kFxParameterProperty_Red, colors, kFxParameterProperty_Green, colors, kFxParameterProperty_Blue,
				[NSSet setWithObject:@(FxParameterType_RGBA)], kFxParameterProperty_Alpha,
				points, kFxParameterProperty_X, points, kFxParameterProperty_Y,
				menus, kFxParameterProperty_MenuItems,
				gradients, kFxParameterProperty_GradientSamples, gradients, kFxParameterProperty_GradientDepth,
				gradients, kFxParameterProperty_GradientDepthType,
				[NSSet setWithObject:@(FxParameterType_Group)], kFxParameterProperty_GroupParameters, nil];
	});
	return keys;
}

+ (nonnull NSArray<NSString*> *)problemsOfParameter:(nonnull NSDictionary *)parameter
{
	FxParameterType type = FxGripConfigParameterType(parameter);
	NSMutableArray<NSString*> *problems = [NSMutableArray array];
	NSString *name = [NSString stringWithFormat:@"parameter %@ \"%@\"", parameter[kFxParameterProperty_Id], parameter[kFxParameterProperty_Name]];

	if ((type == FxParameterType_RGB || type == FxParameterType_RGBA)
		&& parameter[kFxParameterProperty_Default] != nil && [self colorDefaultOfParameter:parameter] == nil) {
		[problems addObject:[name stringByAppendingString:@" has a default that is no color, so it starts black. A color is a dictionary with \"red\", \"green\" and \"blue\", an array, or a string of numbers."]];
	}

	// An FxGrip control or a class of the plug-in's own reads keys that only it knows.
	if (type <= FxParameterType_None || type > FxParameterType_Group || type == FxParameterType_Custom || type == FxParameterType_Point) {
		return problems;
	}
	if (parameter[kFxParameterProperty_ClassName] != nil || parameter[kFxParameterProperty_CustomClass] != nil) {
		return problems;
	}
	NSSet<NSString*> *common = self.commonRecordKeys;
	NSDictionary<NSString*, NSSet<NSNumber*>*> *typed = self.typedRecordKeys;
	NSArray *keys = [parameter.allKeys filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF isKindOfClass: %@", NSString.class]];
	for (NSString *key in [keys sortedArrayUsingSelector:@selector(compare:)]) {
		if ([common containsObject:key] || [typed[key] containsObject:@(type)] || [key hasPrefix:@"_"]) {
			continue;
		}
		if (typed[key] != nil) {
			[problems addObject:[name stringByAppendingFormat:@" has the key \"%@\", which its type \"%@\" does not read.", key, [self parameterTypeString:type]]];
			continue;
		}
		// A key FxGrip has no name for can be the plug-in's own. One that differs in case alone is a mistake.
		NSString *known = nil;
		for (NSString *candidate in [common setByAddingObjectsFromArray:typed.allKeys]) {
			if ([candidate caseInsensitiveCompare:key] == NSOrderedSame) {
				known = candidate;
			}
		}
		if (known != nil) {
			[problems addObject:[name stringByAppendingFormat:@" has the unknown key \"%@\". The key is \"%@\".", key, known]];
		} else {
			[problems addObject:[name stringByAppendingFormat:@" has the unknown key \"%@\", which FxGrip does not read.", key]];
		}
	}
	return problems;
}

+ (void)logProblemsOfParameter:(nonnull NSDictionary *)parameter
{
	for (NSString *problem in [self problemsOfParameter:parameter]) {
		[self logOnce:problem];
	}
}

+ (nullable NSMutableDictionary *)colorDefaultOfParameter:(nonnull NSDictionary *)parameter
{
	NSArray<NSString*> *channels = @[kFxParameterProperty_Red, kFxParameterProperty_Green, kFxParameterProperty_Blue, kFxParameterProperty_Alpha];
	id declared = parameter[kFxParameterProperty_Default];
	if ([declared isKindOfClass:NSDictionary.class]) {
		return [NSMutableDictionary dictionaryWithDictionary:declared];
	}
	NSArray *components = nil;
	if ([declared isKindOfClass:NSArray.class]) {
		components = declared;
	} else if ([declared isKindOfClass:NSString.class]) {
		NSCharacterSet *dividers = [NSCharacterSet characterSetWithCharactersInString:@" ,\t\n"];
		components = [[(NSString *)declared componentsSeparatedByCharactersInSet:dividers]
					  filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
	}
	NSMutableDictionary *color = [NSMutableDictionary dictionaryWithCapacity:channels.count];
	if (components != nil) {
		if (components.count < 3) {
			return nil;
		}
		for (NSUInteger i = 0; i < MIN(components.count, channels.count); i++) {
			if (![components[i] respondsToSelector:@selector(doubleValue)]) {
				return nil;
			}
			color[channels[i]] = @([components[i] doubleValue]);
		}
	} else if (declared == nil) {
		for (NSString *channel in channels) {
			if ([parameter[channel] respondsToSelector:@selector(doubleValue)]) {
				color[channel] = @([parameter[channel] doubleValue]);
			}
		}
	}
	if (color.count == 0) {
		return nil;
	}
	color[kFxParameterProperty_ColorSpace] = parameter[kFxParameterProperty_ColorSpace];
	return color;
}


/*!
	@method		flattenDictionaryParameters:
	@abstract	Unfolds group parameters into the flat list, stamping each child's parent ID.
	@discussion	Introduced in FxGrip 0.1.0. A group's inner parameters are inserted after the
				group and are themselves visited, so nested groups flatten fully. A child without
				a parent ID gets the group's ID. */
+ (void)flattenDictionaryParameters:(nullable NSMutableArray<NSMutableDictionary*> *)parameters
{
	if (!parameters) {
		return;
	}
	//NSMutableArray<NSMutableDictionary*> *flat = [parameters mutableCopyRecursive];
	
	//convert parameters to NSMutableDictionaries
	// flatten group parameters, recurse until all nested are flattened.
	for(int i = 0; i < parameters.count; i++) {
		NSMutableDictionary *param = parameters[i];
		
		if (param.parameterType == FxParameterType_Group) {
			// Groups unfold their inner parameters setting their parentId
			if (param[kFxParameterProperty_GroupParameters]) {
				id _group = param[kFxParameterProperty_GroupParameters];
				if ([_group isKindOfClass:NSDictionary.class]) {
					_group = ((NSDictionary*)_group).allValues;
				} else if (![_group isKindOfClass:NSArray.class]) {
					continue;
				}
				
				[param removeObjectForKey:kFxParameterProperty_GroupParameters];
				
				int j = 1;
				for(NSMutableDictionary *groupParam in (NSArray*)_group) {
					if (!groupParam[kFxParameterProperty_ParentId])
						groupParam[kFxParameterProperty_ParentId] = @(param.parameterID);
					// Added at the next i so they also get processed.
					[parameters insertObject:groupParam atIndex:i + j];
					j++;
				}
			}
		}
	}
}


#pragma mark Target Preset Defaults

// Section dictionaries key by parameter ID as either a string or a number.
static id FxGripPresetSectionEntry(NSDictionary *section, NSNumber *pid)
{
	id entry = section[pid];
	if (!entry) {
		entry = section[pid.stringValue];
	}
	return entry;
}

static NSArray<NSNumber*> *FxGripPresetSectionIDs(NSDictionary *section)
{
	NSMutableArray<NSNumber*> *ids = [NSMutableArray.alloc initWithCapacity:section.count];
	for (id key in section) {
		if ([key isKindOfClass:NSNumber.class]) {
			[ids addObject:key];
		} else if ([key isKindOfClass:NSString.class]) {
			[ids addObject:@(((NSString*)key).intValue)];
		}
	}
	return ids;
}

/*!
	Applies `+`/`-` entries to a configuration's string array. Creation time works on the
	declared names rather than flag bits, so the configuration stays readable.
*/
static void FxGripApplyStringSpec(NSMutableDictionary *config, NSString *key, id spec)
{
	NSArray *entries = nil;
	if ([spec isKindOfClass:NSString.class]) {
		entries = [(NSString*)spec splitByHumanDividers];
	} else if ([spec isKindOfClass:NSArray.class]) {
		entries = spec;
	} else {
		return;
	}

	id existing = config[key];
	NSMutableArray<NSString*> *names = nil;
	if ([existing isKindOfClass:NSArray.class]) {
		names = [existing mutableCopy];
	} else if ([existing isKindOfClass:NSString.class]) {
		names = [[(NSString*)existing splitByHumanDividers] mutableCopy];
	} else {
		names = NSMutableArray.new;
	}

	for (NSString *entry in entries) {
		if (![entry isKindOfClass:NSString.class] || !entry.length) {
			continue;
		}
		BOOL remove = [entry hasPrefix:@"-"];
		NSString *bare = (remove || [entry hasPrefix:@"+"]) ? [entry substringFromIndex:1] : entry;
		if (!bare.length) {
			continue;
		}
		[names removeObject:bare];
		if (!remove) {
			[names addObject:bare];
		}
	}
	config[key] = names;
}

/*!
	Writes one preset value into a target configuration's default, dispatching on the
	target's own type. `replacing` puts a custom dictionary in place of the declared one.
*/
static void FxGripApplyDefaultValue(NSMutableDictionary *target, id value, BOOL replacing)
{
	NSDictionary *components = [value isKindOfClass:NSDictionary.class] ? value : nil;

	switch (FxGripConfigParameterType(target)) {
		case FxParameterType_RGBA:
			if (components[kFxParameterProperty_Alpha]) {
				target[kFxParameterProperty_Alpha] = components[kFxParameterProperty_Alpha];
			}
			// falls through to the color channels
		case FxParameterType_RGB:
			if (!components) {
				return;
			}
			for (NSString *channel in @[kFxParameterProperty_Red, kFxParameterProperty_Green, kFxParameterProperty_Blue]) {
				if (components[channel]) {
					target[channel] = components[channel];
				}
			}
			if (target[kFxParameterProperty_Default] != nil) {
				// A declared default comes before the record's own channels, so the preset goes over it.
				NSMutableDictionary *color = [FxGripParameterUtility colorDefaultOfParameter:target] ?: [NSMutableDictionary dictionary];
				if (components[kFxParameterProperty_Red] && components[kFxParameterProperty_Green] && components[kFxParameterProperty_Blue]) {
					// The preset's color is in the parameter's own space, as at runtime.
					[color removeObjectForKey:kFxParameterProperty_ColorSpace];
				}
				[color addEntriesFromDictionary:components];
				target[kFxParameterProperty_Default] = color;
			}
			return;
		case FxParameterType_Point:
			if (!components) {
				return;
			}
			for (NSString *axis in @[kFxParameterProperty_X, kFxParameterProperty_Y]) {
				if (components[axis]) {
					target[axis] = components[axis];
				}
			}
			return;
		case FxParameterType_Custom: {
			id existing = target[kFxParameterProperty_Default];
			if (!replacing && components && [existing isKindOfClass:NSDictionary.class]) {
				NSMutableDictionary *merged = [(NSDictionary*)existing mutableCopyRecursive];
				// The preset wins over the declared default, as at runtime.
				[merged addEntriesFromDictionaryRecursive:components];
				target[kFxParameterProperty_Default] = merged;
				return;
			}
			target[kFxParameterProperty_Default] = value;
			return;
		}
		default:
			target[kFxParameterProperty_Default] = value;
			return;
	}
}

/*!
	@method		applyTargetPresetDefaults:pluginPresets:
	@abstract	Applies each Menu and Toggle parameter's default target preset to the configurations.
	@discussion	Introduced in FxGrip 0.1.0. The pass builds a dispatch table keyed by parameter
				ID, then for each Menu or Toggle resolves its target-preset definition, selects
				the entry its declared default indexes, and rewrites the named configurations. */
+ (void)applyTargetPresetDefaults:(nullable NSMutableArray<NSMutableDictionary*> *)parameters
					pluginPresets:(nullable NSDictionary *)pluginPresets
{
	if (!parameters.count) {
		return;
	}

	NSMutableDictionary<NSNumber*, NSMutableDictionary*> *dispatch =
		[NSMutableDictionary.alloc initWithCapacity:parameters.count];
	for (NSMutableDictionary *config in parameters) {
		if (![config isKindOfClass:NSMutableDictionary.class]) {
			continue;
		}
		NSNumber *pid = config[kFxParameterProperty_Id];
		if ([pid isKindOfClass:NSNumber.class]) {
			dispatch[pid] = config;
		} else if ([pid isKindOfClass:NSString.class]) {
			dispatch[@(((NSString*)pid).intValue)] = config;
		}
	}

	for (NSMutableDictionary *config in parameters) {
		if (![config isKindOfClass:NSMutableDictionary.class]) {
			continue;
		}
		FxParameterType type = FxGripConfigParameterType(config);
		if (type != FxParameterType_Menu && type != FxParameterType_Toggle) {
			continue;
		}

		id definition = config[kFxParameterProperty_TargetPreset];
		if ([definition isKindOfClass:NSString.class]) {
			definition = pluginPresets[definition];
		}
		if (!definition) {
			continue;
		}

		// The declared default selects the entry. This path has no "default" fallback.
		int index = ((NSNumber*)config[kFxParameterProperty_Default]).intValue;
		id preset = nil;
		if ([definition isKindOfClass:NSArray.class]) {
			NSArray *entries = definition;
			if (index >= 0 && (NSUInteger)index < entries.count) {
				preset = entries[index];
			}
		} else if ([definition isKindOfClass:NSDictionary.class]) {
			preset = FxGripPresetSectionEntry(definition, @(index));
		}
		if (![preset isKindOfClass:NSDictionary.class]) {
			continue;
		}

		[self applyPresetDefaults:preset toDispatch:dispatch];
	}
}

/*!
	@method		applyPresetDefaults:toDispatch:
	@abstract	Rewrites the target configurations named by one preset's sections.
	@discussion	Introduced in FxGrip 0.1.0. The names section sets each target's name, the flags
				and tags sections apply +/- entries to the target's string arrays, and the values
				section writes each target's default by its type. A named parameter that is absent
				is logged and skipped. */
// Callers hold the flattened dispatch table.
+ (void)applyPresetDefaults:(NSDictionary *)preset toDispatch:(NSDictionary<NSNumber*, NSMutableDictionary*> *)dispatch
{
	NSDictionary *sections = @{
		kFxParameterProperty_TargetPresetNames: kFxParameterProperty_Name,
		kFxParameterProperty_TargetPresetFlags: kFxParameterProperty_Flags,
		kFxParameterProperty_TargetPresetTags: kFxParameterProperty_Tags
	};

	for (NSString *sectionKey in sections) {
		NSDictionary *section = preset[sectionKey];
		if (![section isKindOfClass:NSDictionary.class]) {
			continue;
		}
		NSString *configKey = sections[sectionKey];
		for (NSNumber *pid in FxGripPresetSectionIDs(section)) {
			NSMutableDictionary *target = dispatch[pid];
			if (!target) {
				NSLog(@"%s Error: target preset names parameter %@, which does not exist.", __func__, pid);
				continue;
			}
			id entry = FxGripPresetSectionEntry(section, pid);
			if ([configKey isEqualToString:kFxParameterProperty_Name]) {
				if ([entry isKindOfClass:NSString.class]) {
					target[kFxParameterProperty_Name] = entry;
				}
			} else {
				FxGripApplyStringSpec(target, configKey, entry);
			}
		}
	}

	NSDictionary *values = preset[kFxParameterProperty_TargetPresetValues];
	if ([values isKindOfClass:NSDictionary.class]) {
		NSNumber *replaces = preset[kFxParameterProperty_TargetPresetReplaces];
		BOOL replacing = [replaces respondsToSelector:@selector(boolValue)] && replaces.boolValue;
		for (NSNumber *pid in FxGripPresetSectionIDs(values)) {
			NSMutableDictionary *target = dispatch[pid];
			if (!target) {
				NSLog(@"%s Error: target preset names parameter %@, which does not exist.", __func__, pid);
				continue;
			}
			FxGripApplyDefaultValue(target, FxGripPresetSectionEntry(values, pid), replacing);
		}
	}
}


#pragma mark Click Selectors

/*! @abstract The click selector name for a button parameter: the prefix plus the decimal ID. */
+ (nonnull NSString *)clickSelectorNameForParameter:(FxParameterId)parameterID
{
	return [NSString stringWithFormat:@"%@%u", kFxGripClickSelectorPrefix, parameterID];
}

/*!
	@method		getParameterID:fromClickSelector:
	@abstract	Decodes the parameter ID from a synthesized click selector.
	@return		YES when the selector is the strict synthesized form, with the decoded ID written
				to parameterID; NO otherwise. */
+ (BOOL)getParameterID:(nonnull FxParameterId *)parameterID fromClickSelector:(nullable SEL)selector
{
	if (!selector || !parameterID) {
		return NO;
	}
	NSString *name = NSStringFromSelector(selector);
	if (![name hasPrefix:kFxGripClickSelectorPrefix] || name.length == kFxGripClickSelectorPrefix.length) {
		return NO;
	}
	NSString *digits = [name substringFromIndex:kFxGripClickSelectorPrefix.length];
	// Strict form: decimal digits only, within FxParameterId range. Anything else is a
	// plugin's own selector and must not resolve through the trampoline.
	if ([digits rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) {
		return NO;
	}
	unsigned long long value = strtoull(digits.UTF8String, NULL, 10);
	if (value > UINT32_MAX) {
		return NO;
	}
	*parameterID = (FxParameterId)value;
	return YES;
}


@end
