/*!
	@file       FxGripMLClip.h
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMLClip
	@abstract   The extension that saves a generated clip's location with its effect instance.
	@discussion Introduced in FxGrip 0.1.0. The extension registers a hidden custom parameter whose
	            value names the clip file, restores the clip when the effect joins its document, and
	            writes the value when the clip changes.
*/

#ifndef FxGripMLClip_h
#define FxGripMLClip_h

#import <FxGrip/FxGripCustomExtension.h>
#import <FxGrip/FxGripTileableEffect.h>

/*! The key of the clip's URL string in the hidden parameter's dictionary. */
extern NSString * const _Nonnull kFxGripMLClipKey_URL;

/*!
	@class      FxGripMLClip
	@abstract   The extension that saves a generated clip's location with its effect instance.
	@discussion Introduced in FxGrip 0.1.0. Registers the hidden MLClip custom parameter
				(`kFxParameterId_MLClip`). Its value is a dictionary that holds the clip's URL string
				under `kFxGripMLClipKey_URL`, and is empty without a clip. The clip file stays where
				the backend wrote it.

	FxGripMLVideoEffect loads this extension. The document keeps the previous clip while a
	generation runs.
*/
@interface FxGripMLClip : FxGripCustomExtension

/*!
	@method     saveClip
	@abstract   Writes the effect's clip to the document when it differs from the stored one.
	@discussion The write opens an out-of-band access context, so the caller may be on any thread
				and outside a host callback. A refused write is tried again on the next flush. No
				lock is held across the host's calls.
	@return     YES when the document holds the effect's clip.
*/
- (BOOL)saveClip;

@end


/*!
	@abstract	The effect-side accessors for the generated-clip extension.
	@discussion	Introduced in FxGrip 0.1.0. FxGripMLVideoEffect saves its clip through mlClip.
*/
@interface FxGripTileableEffect (MLClip)

/*! The loaded FxGripMLClip extension; nil when the effect does not save a clip. */
@property (readonly, nullable, nonatomic) FxGripMLClip *mlClip;

/*! YES when the FxGripMLClip extension is loaded. */
@property (readonly, nonatomic) BOOL hasMLClip;

/*! Creates the generated-clip extension instance for the loader to install. */
- (nonnull FxGripMLClip *)newMLClipExtension;

@end

#endif /* FxGripMLClip_h */
