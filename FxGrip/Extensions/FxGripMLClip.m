/*!
	@file       FxGripMLClip.m
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMLClip
	@abstract   Implements the extension that saves a generated clip's location with its effect.
	@discussion Introduced in FxGrip 0.1.0. The extension's lock guards the URL the document holds and
	            the flag of a write in progress. One thread writes at a time, and it writes again when
	            the clip changes during its write.
*/

#import "FxGripMLClip.h"
#import "FxGripMLVideoEffect.h"
#import "FxGripMLVideoEffect+Clip.h"
#import "FxGripTileableEffect+Notifications.h"
#import "FxGripTileableEffect+Extensions.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripTypes.h"
#import "FxGripParameterFlags.h"
#import "FxGripAPIAccessing.h"
#import "FxGripOOBParameterAccess.h"
#import <BEFoundation/NSNotification+MutableUserInfo.h>
#import "FxGrip_ARC.h"

NSString * const kFxGripMLClipKey_URL = @"clipURL";

/*!
	@abstract	The extension that saves a generated clip's location with its effect instance.
	@discussion	Introduced in FxGrip 0.1.0. The effect owns the clip. The extension mirrors its URL into
				the document.
*/
@implementation FxGripMLClip
{
	NSURL *_storedURL;	// the clip the document holds
	BOOL _saving;
}

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_parameterID = kFxParameterId_MLClip;
	}
	return self;
}

- (void)dealloc
{
	NARC_RELEASE(_storedURL);
	SUPER_DEALLOC();
}

- (nullable FxGripMLVideoEffect *)videoEffect
{
	FxGripTileableEffect *effect = self.effect.effectBase;
	return [effect isKindOfClass:FxGripMLVideoEffect.class] ? (FxGripMLVideoEffect *)effect : nil;
}

/*!
	@method		extAddParameters:
	@abstract	Registers the hidden MLClip custom parameter.
	@discussion	Introduced in FxGrip 0.1.0. The parameter carries no state, is never presented or
				animated, and stays out of presets. */
- (void)extAddParameters:(nonnull NSNotification*)notification
{
	NSDictionary *clipParameter = @{
		kFxParameterProperty_Factory: self,
		kFxParameterProperty_Id: @(kFxParameterId_MLClip),
		kFxParameterProperty_Name: @"ML Clip",
		kFxParameterProperty_Type: kFxParameterType_Custom,
		kFxParameterProperty_Flags: @[kParameterFlagString_DONT_DISPLAY, kParameterFlagString_HIDDEN,
									  kParameterFlagString_NOT_ANIMATABLE, kParameterFlagString_PRESETNOVALUE,
									  kParameterFlagString_NO_DEBUG, kParameterFlagString_NO_STATE]
	};
	[notification.userInfo.fxEffectParameters addObject:[clipParameter mutableCopy]];
}

/*!
	@method		extAddedToDocument:
	@abstract	Restores the clip the document holds.
	@discussion	Introduced in FxGrip 0.1.0. The host is asked outside the extension's lock, because two
				passes for one instance can run together. */
- (void)extAddedToDocument:(nonnull NSNotification*)notification
{
	NSObject<NSCopying, NSSecureCoding> *object = nil;
	[self.effect.apiManager.paramGetAPIv6 getCustomParameterValue:&object
													fromParameter:self.parameterID
														   atTime:kCMTimeZero];
	NSString *text = [object isKindOfClass:NSDictionary.class] ? ((NSDictionary *)object)[kFxGripMLClipKey_URL] : nil;
	NSURL *clipURL = [text isKindOfClass:NSString.class] && text.length > 0 ? [NSURL URLWithString:text] : nil;
	if (clipURL == nil) {
		return;
	}
	@synchronized (self) {
		NARC_RELEASE(_storedURL);
		_storedURL = NARC_RETAIN(clipURL);
		// A flush on another thread between the two would find no clip and clear the document's.
		[self.videoEffect fxg_restoreClipURL:clipURL];
	}
}

/*! @abstract Writes a clip that changed since the last write. The host's callback allows the write. */
- (void)extFlush:(nonnull NSNotification*)notification
{
	[self writeClipWithContext:NO];
}

- (BOOL)saveClip
{
	return [self writeClipWithContext:YES];
}

/*! Writes until the document holds the effect's clip. A caller that finds a write in progress returns,
	and the writing thread sees its clip. */
- (BOOL)writeClipWithContext:(BOOL)opensContext
{
	FxGripMLVideoEffect *effect = self.videoEffect;
	if (effect == nil) {
		return NO;
	}
	@synchronized (self) {
		if (_saving) {
			return NO;
		}
		_saving = YES;
	}
	BOOL written = YES;
	while (written) {
		NSURL *clipURL = nil;
		@synchronized (self) {
			BOOL settled = [effect fxg_getSettledClipURL:&clipURL];
			BOOL stored = _storedURL == clipURL || [_storedURL isEqual:clipURL];
			if (!settled || stored) {
				_saving = NO;
				return stored;
			}
		}
		@try {
			written = [self writeClipURL:clipURL effect:effect opensContext:opensContext];
		} @catch (NSException *exception) {
			@synchronized (self) {
				_saving = NO;
			}
			@throw;
		}
		@synchronized (self) {
			if (written) {
				NARC_RELEASE(_storedURL);
				_storedURL = NARC_RETAIN(clipURL);
			} else {
				_saving = NO;
			}
		}
	}
	return NO;
}

- (BOOL)writeClipURL:(nullable NSURL *)clipURL effect:(FxGripMLVideoEffect *)effect opensContext:(BOOL)opensContext
{
	FxGripOOBParameterAccess *access = opensContext ? [FxGripOOBParameterAccess access:effect] : nil;
	NSDictionary *value = clipURL != nil ? @{ kFxGripMLClipKey_URL: clipURL.absoluteString } : @{};
	BOOL written = [effect.apiManager.paramSetAPIv5 setCustomParameterValue:value
																toParameter:self.parameterID
																	 atTime:kCMTimeZero];
	access.active = NO;
	return written;
}

@end


/*!
	@abstract	The effect-side accessors for the generated-clip extension.
	@discussion	Introduced in FxGrip 0.1.0. mlClip resolves the loaded extension.
*/
@implementation FxGripTileableEffect (MLClip)

- (nullable FxGripMLClip *)mlClip
{
	return (FxGripMLClip*)[self extensionForClass:FxGripMLClip.class];
}

- (BOOL)hasMLClip
{
	return self.mlClip != nil;
}

- (nonnull FxGripMLClip *)newMLClipExtension
{
	return [FxGripMLClip.alloc init];
}

@end
