/*!
	@file       FxGripShaderInclude.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderInclude
	@abstract   Implements the quoted includes of a Metal source.
	@discussion Introduced in FxGrip 0.1.0.
*/

#import "FxGripShaderInclude.h"

/*! The name Metal gives a source compiled from text. */
#define kFxGripShaderProgramSourceName	@"program_source"

/*! The file a line includes in quotes; nil for any other line. */
static NSString *FxGripShaderIncludedFile(NSString *line)
{
	static NSRegularExpression *pattern = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		pattern = [[NSRegularExpression alloc] initWithPattern:@"^\\s*#\\s*include\\s*\"([^\"]+)\"" options:0 error:NULL];
	});
	NSTextCheckingResult *match = [pattern firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
	return match != nil ? [line substringWithRange:[match rangeAtIndex:1]] : nil;
}

/*! Whether a block comment is open after a line. */
static BOOL FxGripShaderIsInComment(NSString *line, BOOL inComment)
{
	NSUInteger position = 0;
	while (position + 1 < line.length) {
		NSString *pair = [line substringWithRange:NSMakeRange(position, 2)];
		if (!inComment && [pair isEqualToString:@"//"]) {
			return NO;
		}
		if ([pair isEqualToString:inComment ? @"*/" : @"/*"]) {
			inComment = !inComment;
			position += 1;
		}
		position += 1;
	}
	return inComment;
}

static NSString *FxGripShaderIncludedText(NSString *file, NSBundle *bundle)
{
	NSString *directory = file.stringByDeletingLastPathComponent;
	NSURL *url = [bundle URLForResource:file.lastPathComponent withExtension:nil subdirectory:directory.length > 0 ? directory : nil];
	return url != nil ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] : nil;
}

static void FxGripShaderAppendSource(NSString *source, NSString *name, NSBundle *bundle, NSMutableSet<NSString *> *included, NSMutableArray<NSString *> *lines)
{
	BOOL inComment = NO;
	NSUInteger number = 0;
	for (NSString *line in [source componentsSeparatedByString:@"\n"]) {
		number += 1;
		NSString *file = inComment ? nil : FxGripShaderIncludedFile(line);
		inComment = FxGripShaderIsInComment(line, inComment);
		if (file != nil && [included containsObject:file]) {
			[lines addObject:@""];
			continue;
		}
		NSString *text = file != nil ? FxGripShaderIncludedText(file, bundle) : nil;
		if (text == nil) {
			[lines addObject:line];
			continue;
		}
		[included addObject:file];
		[lines addObject:[NSString stringWithFormat:@"#line 1 \"%@\"", file]];
		FxGripShaderAppendSource(text, file, bundle, included, lines);
		[lines addObject:[NSString stringWithFormat:@"#line %lu \"%@\"", (unsigned long)number + 1, name]];
	}
}

NSString *FxGripShaderSourceWithIncludes(NSString *source, NSBundle *bundle)
{
	NSMutableSet<NSString *> *included = [NSMutableSet set];
	NSMutableArray<NSString *> *lines = [NSMutableArray array];
	FxGripShaderAppendSource(source, kFxGripShaderProgramSourceName, bundle, included, lines);
	return included.count > 0 ? [lines componentsJoinedByString:@"\n"] : source;
}
