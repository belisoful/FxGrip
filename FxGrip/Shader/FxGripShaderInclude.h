/*!
	@file       FxGripShaderInclude.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripShaderInclude
	@abstract   Replaces the quoted includes of a Metal source by the files of a bundle.
	@discussion Introduced in FxGrip 0.1.0. This header is private to the framework.
*/

#ifndef FxGripShaderInclude_h
#define FxGripShaderInclude_h

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/*!
	The source with each `#include "file"` line replaced by the text of that resource of the bundle, once per file,
	at every depth. #line directives keep the compiler's file names and line numbers. A file the bundle does not
	have leaves its line in place, and the compiler reports it. An include in angle brackets stays.
*/
NSString *FxGripShaderSourceWithIncludes(NSString *source, NSBundle *bundle);

NS_ASSUME_NONNULL_END

#endif /* FxGripShaderInclude_h */
