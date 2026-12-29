/*!
	@file       FxGripPathDataParameter.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripPathDataParameter
	@abstract   Declares the custom parameter that holds a path of its own.
	@discussion Introduced in FxGrip 0.1.0. The value is an FxGripPathData, which FxGripOSCPathPart edits in the viewer. The host keeps it with the project like any custom value.
*/

#ifndef FxGripPathDataParameter_h
#define FxGripPathDataParameter_h

#import <FxGrip/FxGripCustomParameter.h>
#import <FxGrip/FxGripPathData.h>

/*! The key of a path's vertices in a record's `default` or a preset: an array of arrays of numbers. */
#define kFxGripPathDataKey_Points	@"points"
/*! The key that tells whether the last vertex joins the first. Default YES. */
#define kFxGripPathDataKey_IsClosed	@"closed"

/*!
	@class      FxGripPathDataParameter
	@abstract   A path the plug-in owns, of the type `pathdata`.
	@discussion Introduced in FxGrip 0.1.0. The type `path` is the host's own picker of a mask. This one
				starts with the path its record names:

	```objc
	@{ @"id" : @1, @"type" : kFxParameterType_PathData, @"name" : @"Path",
	   @"default" : @{ @"points" : @[ @[ @0.2, @0.2 ], @[ @0.8, @0.2 ], @[ @0.5, @0.9 ] ], @"closed" : @(YES) } }
	```

	A vertex has 2 numbers for a corner, 6 for a smooth point with its incoming and outgoing tangent, or
	8 with the weight and the FxPathStyle too. A record without a `default` starts with an empty closed
	path. The render reads the value with `decodePathAtIndex:`.
*/
@interface FxGripPathDataParameter : FxGripCustomParameter

@end

#endif /* FxGripPathDataParameter_h */
