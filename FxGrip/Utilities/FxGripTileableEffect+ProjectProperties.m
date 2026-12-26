/*!
	@file       FxGripTileableEffect+ProjectProperties.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffect+ProjectProperties
	@abstract   Implements the host project attribute queries.
	@discussion Introduced in FxGrip 0.1.0. The document ID, aspect ratio, and media folder read
	            the host project API. The convenience forms log any error and return the attribute
	            or a default; the error-returning forms pass the host error back to the caller. The
	            host kind reads the host's bundle identifier and asks the host nothing.
*/

#import "FxGripTileableEffect+OOBParameterAccess.h"
#import "FxGripOOBParameterAccess.h"
#import "FxGripPluginInfo.h"


/*!
	@abstract	The category exposing the host project's attributes to the effect.
	@discussion	Introduced in FxGrip 0.1.0.
*/
@implementation FxGripTileableEffect (ProjectProperties)

/*!
	@method     -projectDocumentID
	@discussion This returns 0 when there is no project, and in a project within Motion. Final
				Cut Pro answers the request under its library lock on the plug-in connection's
				serial queue, so a request sent while it has a model write pending can deadlock
				it; see the header discussion in FxGripTileableEffect+ProjectProperties.h.
	@result     NSUInteger	The host's document ID for the plug-in instance.
 */
- (NSUInteger)projectDocumentID
{
	NSError *error = nil;
	NSUInteger docId = 0;
	docId = [self projectDocumentIDWithError:&error];
	if (error) {
		NSLog(@"Error: getting documentIDWithError: %@", error);
	}
	return docId;
}

/*! The host kind comes from the bundle identifier FxPlug reports at connection. A document ID
	read costs a host request that can deadlock Final Cut Pro, and Final Cut Pro returns 0, the
	value that stands for Motion, at `pluginInstanceAddedToDocument`. */
- (BOOL)isProjectMotion
{
	return FxGripHostBundleIdentifierIsMotion(FxGripConnectedHostBundleIdentifier());
}

- (BOOL)isProjectFinalCutPro
{
	return FxGripHostBundleIdentifierIsFinalCutPro(FxGripConnectedHostBundleIdentifier());
}

/*! Reads the project's document ID from the host project API, returning any host error. */
- (NSUInteger)projectDocumentIDWithError:(NSError**)error
{
	NSUInteger documentId = 0;
#if DEBUG
	if((
#endif
	   [self.apiManager.projectAPIv1 documentID:&documentId error:error]
#if !DEBUG
		;
#else
			)) {
		NSLog(@"%s(%llu) - Document ID is %d", __func__, self.apiManager.sessionID, (int)documentId);
	} else {
		NSLog(@"Error: %s(%llu) - Document ID error %@", __func__, self.apiManager.sessionID, error ? *error : nil);
	}
#endif
	return documentId;
}


// @todo,  document what this is
- (NSURL* _Nullable)projectMediaFolder
{
   NSError *error = nil;
   return [self projectMediaFolderWithError:&error];
}


/*! Reads the project's media folder URL from the host project API, returning any host error. */
-(NSURL* _Nullable)projectMediaFolderWithError:(NSError * _Nullable *)error
{
	NSURL *mediaFolder = nil;
	
	if ([self.apiManager.projectAPIv1 mediaFolderURL:&mediaFolder error:error]) {
		NSLog(@"%s(%llu) - Document Media Folder is %@", __func__, self.apiManager.sessionID, [mediaFolder standardizedURL]);
	} else {
		NSLog(@"%s(%llu) - no media folder", __func__, self.apiManager.sessionID);
	}
	return mediaFolder;
}

- (float)projectAspectRatio
{
	NSError *error = nil;
	return [self projectAspectRatioWithError:&error];
}

/*! Reads the project's aspect ratio from the host project API, returning 16x9 on failure. */
- (float)projectAspectRatioWithError:(NSError * _Nullable *)error
{
	float aspectFloat = 0.0;
	
	if ([self.apiManager.projectAPIv2 projectAspectRatio:&aspectFloat error:error]) {
		return aspectFloat;
	}
	return kAspectRatio16x9;
}


@end
