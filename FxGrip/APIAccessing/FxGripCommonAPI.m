/*!
	@file       FxGripCommonAPI.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripCommonAPI
	@abstract   Implements the base API wrapper that caches the host meta manager and parameter data.
	@discussion Introduced in FxGrip 0.1.0. hostMeta and hostParameterData resolve their host object
	            on first access and cache the result, including a nil result, so a later access does
	            not re-run the resolve.
*/

#import "FxGripCommonAPI.h"
#import "FxGripEffectHost.h"
#import "FxGripParameterInfoAPI_v1.h"
#import "FxGripParameterUtility.h"
#import "FxGrip_ARC.h"

/*!
	@abstract	The base object for FxGrip's API capture layer.
	@discussion	Introduced in FxGrip 0.1.0. Holds the effect weakly and caches the resolved host
				meta manager and parameter data.
*/
@implementation FxGripCommonAPI
{
	FxGripMetaManager *_hostMeta;
	FxGripParameterData *_hostParameterData;
	BOOL _resolvedMeta;
	BOOL _resolvedParameterData;
}

//---------------------------------------------------------
// initWithAPIManager:
//
// This method is called when a plug-in is first loaded, and
// is a good point to conduct any checks for anti-piracy or
// system compatibility. Returning NULL means that a plug-in
// chooses not to be accessible for some reason.
//---------------------------------------------------------

- (nullable instancetype)initWithEffect:(nonnull id<FxGripEffectHost>)effect
{
	self = [super init];
	
	if (self != nil)
	{
		_effect = effect;
	}
	return self;
}



- (void)dealloc
{
	NARC_RELEASE(_hostMeta);
	NARC_RELEASE(_hostParameterData);
	SUPER_DEALLOC();
}

/*! @abstract Resolves and caches the host's meta manager on first access. */
- (nullable FxGripMetaManager *)hostMeta
{
	@synchronized (self) {
		if (_resolvedMeta) {
			return _hostMeta;
		}
	}
	// Several threads share one API wrapper, so the lookup runs outside the lock and the first result is kept.
	FxGripMetaManager *resolved = FxGripHostMeta(self.effect);
	@synchronized (self) {
		if (!_resolvedMeta) {
			_hostMeta = NARC_RETAIN(resolved);
			_resolvedMeta = YES;
		}
		return _hostMeta;
	}
}

- (BOOL)hostHasMeta
{
	return self.hostMeta != nil;
}

- (BOOL)hostKeepsMeta
{
	if (self.hostHasMeta) {
		return YES;
	}
	[FxGripParameterUtility logOnce:[NSString stringWithFormat:@"%@ has no meta manager, so meta and tags are not kept. Its registration record was not found, or sets \"%@\" to NO.",
									 [(NSObject *)self.effect className], kProPlugPlugInX_ManagedMetaProperty]];
	return NO;
}

/*! @abstract Resolves and caches the host's parameter data on first access. */
- (nullable FxGripParameterData *)hostParameterData
{
	@synchronized (self) {
		if (_resolvedParameterData) {
			return _hostParameterData;
		}
	}
	// Several threads share one API wrapper, so the lookup runs outside the lock and the first result is kept.
	FxGripParameterData *resolved = FxGripHostParameterData(self.effect);
	@synchronized (self) {
		if (!_resolvedParameterData) {
			_hostParameterData = NARC_RETAIN(resolved);
			_resolvedParameterData = YES;
		}
		return _hostParameterData;
	}
}

- (BOOL)isCustomParameter:(FxParameterId)parameterID infoAPI:(nullable id<FxGripParameterInfoAPI_v1>)infoAPI
{
	FxParameterType type = FxGripHostParameterControlType(self.effect, parameterID);
	if (type == FxParameterType_None && infoAPI != nil) {
		type = [infoAPI parameterType:parameterID];
	}
	return type == FxParameterType_Custom;
}

@end
