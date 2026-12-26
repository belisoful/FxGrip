/*!
	@file       FxGripMLVideoEffect+Clip.h
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-26
	@header     FxGripMLVideoEffect+Clip
	@abstract   The framework-private access the generated-clip extension has to its effect.
	@discussion Introduced in FxGrip 0.1.0. FxGripMLVideoEffect implements both methods.
*/

#ifndef FxGripMLVideoEffect_Clip_h
#define FxGripMLVideoEffect_Clip_h

#import "FxGripMLVideoEffect.h"

NS_ASSUME_NONNULL_BEGIN

@interface FxGripMLVideoEffect (Clip)

/*! Makes the document's clip ready. An effect that began, cancelled, or reset a generation keeps its
	own state. generationStateDidChange does not fire. */
- (void)fxg_restoreClipURL:(NSURL *)clipURL;

/*! Assigns the ready clip, or nil without one, and returns NO while a generation runs. */
- (BOOL)fxg_getSettledClipURL:(NSURL * _Nullable * _Nonnull)clipURL;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripMLVideoEffect_Clip_h */
