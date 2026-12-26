/*!
	@file       FxGripTileableEffect+ProjectProperties.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffect+ProjectProperties
	@abstract   The category that reads the host project's document, host, aspect ratio, and media folder.
	@discussion Introduced in FxGrip 0.1.0. The category reads the document ID, aspect ratio, and
	            media folder through the host project API, and the host kind from the host's bundle
	            identifier. Each project attribute has an error-returning form and a convenience
	            form that logs the error and returns a default.

	            Final Cut Pro answers the document ID and aspect ratio requests on the plug-in
	            connection's serial queue while it holds its library lock for reading. A request
	            that arrives while Final Cut Pro has a model write pending waits for that write,
	            and every later request from the plug-in waits behind it. When a Final Cut Pro
	            thread that holds the lock is waiting for this plug-in at that moment, for
	            `pluginState:atTime:quality:error:` for example, neither side proceeds and Final
	            Cut Pro has to be ended (observed in Final Cut Pro 13.0.1 during an import). Keep
	            both requests out of code Final Cut Pro runs, or accept that risk. The media
	            folder request takes no such lock, and Motion is not known to be affected.
*/

#ifndef FxGripTileableEffect_ProjectProperties_h
#define FxGripTileableEffect_ProjectProperties_h

#import <Foundation/Foundation.h>
#import <FxGrip/FxGripTileableEffect.h>

/*!
	@abstract	The category exposing the host project's attributes to the effect.
	@discussion	Introduced in FxGrip 0.1.0. See the header discussion before reading the document
				ID or the aspect ratio in Final Cut Pro.
*/
@interface FxGripTileableEffect (ProjectProperties)

/*! The host's document ID for the plug-in instance; 0 in Motion. Final Cut Pro 13.0.1 returns 0
	at `pluginInstanceAddedToDocument` for an effect a template wraps. Each read asks the host,
	and in Final Cut Pro the request can deadlock the application; see the header discussion. */
@property (readonly)			NSUInteger	projectDocumentID;
/*! YES when the connected host is Motion, by its bundle identifier. The read asks the host
	nothing. NO while the host is unknown; see FxGripConnectedHostBundleIdentifier. */
@property (readonly)			BOOL		isProjectMotion;
/*! YES when the connected host is Final Cut Pro or its trial, by its bundle identifier. The read
	asks the host nothing. NO while the host is unknown; see FxGripConnectedHostBundleIdentifier. */
@property (readonly)			BOOL		isProjectFinalCutPro;
/*! The project's aspect ratio; defaults to 16x9 when the host does not report one. Each read asks
	the host, and in Final Cut Pro the request can deadlock the application; see the header
	discussion. */
@property (readonly)			float		projectAspectRatio;
/*! The project's media folder URL, or nil when the host reports none. */
@property (readonly, nullable)	NSURL*		projectMediaFolder;

/*! @abstract The document ID, returning any host error. The request can deadlock Final Cut Pro;
	see the header discussion. */
- (NSUInteger)projectDocumentIDWithError:(NSError *_Nullable *_Nullable)error;
/*! @abstract The media folder URL, returning any host error. */
- (nullable NSURL *)projectMediaFolderWithError:(NSError *_Nullable *_Nullable)error;
/*! @abstract The project aspect ratio, returning any host error. The request can deadlock Final
	Cut Pro; see the header discussion. */
- (float) projectAspectRatioWithError:(NSError *_Nullable *_Nullable)error;

@end

#endif /* ProjectProperties */
