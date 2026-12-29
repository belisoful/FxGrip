/*!
	@file       FxGripParameterData.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripParameterData
	@abstract   Implements the per-parameter static-property store extension.
	@discussion Introduced in FxGrip 0.1.0. The store captures each parameter's record from the add
	            notification, restores stored app-mask flag bits on a flags read, recaptures flag and
	            menu writes, and persists the store to a hidden custom parameter on flush. Store
	            mutations are synchronized.
*/

#import "FxGripParameterData.h"
#import "FxGripTileableEffect+Notifications.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripTileableEffect+Extensions.h"
#import "FxGripTypes.h"
#import "FxGripParameterFlags.h"
#import "FxGripOOBParameterAccess.h"
#import <BEFoundation/NSNotification+MutableUserInfo.h>
#import "FxGrip_ARC.h"

@interface FxGripParameterData ()
{
	BOOL _documentAdded;   // tracked from the AddedToDocument notification
	BOOL _isChanged;       // dirty with more than the records of the add pass
	BOOL _isRetrying;      // from the first refused write until one succeeds
	id _resolveObserver;
	NSPriorityNotificationCenter *_resolveNotifier;	// the effect is already nil in dealloc
}
@end

/*!
	@abstract	The extension that captures and persists per-parameter static properties.
	@discussion	Introduced in FxGrip 0.1.0. The store loads from the document, captures parameter
				records, and flushes to a hidden custom parameter.
*/
@implementation FxGripParameterData

@synthesize isLoaded = _isLoaded;
@synthesize isCacheDirty = _isCacheDirty;

- (instancetype)init
{
	self = [super init];
	if (self) {
		_pData = nil;
		_isLoaded = NO;
		_isCacheDirty = NO;
		
		_parameterID = kFxParameterId_ParameterData;
	}
	return self;
}

- (void)initData
{
	@synchronized (self) {
		_pData = [NSMutableDictionary new];
	}
}

/*! Answers the host's parameter-data-resolve notification with this extension, so the stored
	menus and flags reach a plain host that loads it. */
- (BOOL)extLoadWithEffect:(nonnull id<FxGripTileableEffect>)effect
{
	BOOL loaded = [super extLoadWithEffect:effect];
	if (loaded && _resolveObserver == nil) {
		__weak typeof(self) weakSelf = self;
		_resolveNotifier = NARC_RETAIN(self.effect.notifier);
		_resolveObserver = NARC_RETAIN([_resolveNotifier
			addObserverForName:FxGripTileableEffectResolveParameterDataName
						object:effect
						 queue:nil
					usingBlock:^(NSNotification *note) {
			((NSMutableDictionary *)note.userInfo)[FxGripTileableEffectResolvedObjectKey] = weakSelf;
		}]);
	}
	return loaded;
}

- (void)dealloc
{
	if (_resolveObserver != nil) {
		[_resolveNotifier removeObserver:_resolveObserver];
		NARC_RELEASE(_resolveObserver);
		NARC_RELEASE(_resolveNotifier);
	}
	NARC_RELEASE(_pData);
	
	SUPER_DEALLOC();
}
- (NSDictionary<NSNumber*, NSMutableDictionary<NSString*, id>*>*)data {
	return _pData;
}

- (BOOL)isLoaded
{
	@synchronized (self) {
		return _pData != NULL;
	}
}

- (FxParameterType)storedType:(FxParameterId)parameterID
{
	NSNumber *pid = @(parameterID);
	
	@synchronized (self) {
		if (!_pData || !_pData[pid]) {
			return 0;
		}

		return ((NSNumber*)_pData[pid][kExtParameterData_Type]).intValue;
	}
}

- (FxParameterFlags)storedFlags:(FxParameterId)parameterID
{
	NSNumber *pid = @(parameterID);
	
	@synchronized (self) {
		if (!_pData || !_pData[pid]) {
			return 0;
		}

		return ((NSNumber*)_pData[pid][kExtParameterData_Flag]).intValue;
	}
}

- (FxParameterId)storedParentId:(FxParameterId)parameterID
{
	NSNumber *pid = @(parameterID);
	
	@synchronized (self) {
		if (!_pData || !_pData[pid]) {
			return -1;
		}

		return ((NSNumber*)_pData[pid][kExtParameterData_SubGroup]).intValue;
	}
}

- (nullable NSArray *)storedMenus:(FxParameterId)parameterID
{
	NSNumber *pid = @(parameterID);
	
	@synchronized (self) {
		if (!_pData || !_pData[pid]) {
			return NULL;
		}

		return _pData[pid][kExtParameterData_MenuItems];
	}
}

- (nullable NSString *)storedSelector:(FxParameterId)parameterID
{
	NSNumber *pid = @(parameterID);
	
	@synchronized (self) {
		if (!_pData || !_pData[pid]) {
			return NULL;
		}

		return _pData[pid][kExtParameterData_Selector];
	}
}


/*! Names an entry the instance changed, so a reopened document lays it over the declared one. The
	caller holds the lock. */
static void FxGripParameterDataMarkChanged(NSMutableDictionary<NSString*, id> *record, NSString *key)
{
	NSArray<NSString*> *changed = record[kExtParameterData_ChangedKeys];
	if (![changed isKindOfClass:NSArray.class]) {
		changed = @[];
	}
	if (![changed containsObject:key]) {
		record[kExtParameterData_ChangedKeys] = [changed arrayByAddingObject:key];
	}
}

- (void)setObject:(nonnull id)object forKey:(nonnull NSString *)key toParameter:(FxParameterId)parameterID
{
	@synchronized (self) {
		NSMutableDictionary *record = _pData[@(parameterID)];

		if (!record || [record[key] isEqualTo:object]) {
			return;
		}
		record[key] = object;
		FxGripParameterDataMarkChanged(record, key);
		_isCacheDirty = _isChanged = YES;
	}
}

- (void)forgetMenuChangeOfParameter:(FxParameterId)parameterID
{
	@synchronized (self) {
		NSMutableDictionary *record = _pData[@(parameterID)];
		NSArray<NSString*> *marked = record[kExtParameterData_ChangedKeys];
		if (![marked isKindOfClass:NSArray.class]) {
			return;
		}
		NSMutableArray<NSString*> *changed = [NSMutableArray arrayWithArray:marked];
		[changed removeObject:kFxParameterProperty_MenuItems];
		[changed removeObject:kFxParameterProperty_Default];
		if (changed.count == marked.count) {
			return;
		}
		record[kExtParameterData_ChangedKeys] = changed.count > 0 ? NARC_AUTORELEASE([changed copy]) : nil;
		_isCacheDirty = _isChanged = YES;
	}
}

- (nullable id)objectForKey:(nonnull NSString *)key fromParameter:(FxParameterId)parameterID
{
	@synchronized (self) {
		return _pData[@(parameterID)][key];
	}
}


// Lower numbers run first. ParameterData seeds the store from the add config before the
// parameters are constructed (−20, ahead of the base's −18 capture), and persists on
// flush AFTER the base's −14 flag flush, which re-writes flag words the store must
// capture in the same cycle.
- (NSInteger)ncPriority:(nullable NSNotificationName)aName
{
	NSInteger priority = [super ncPriority:aName];

	if ([FxGripNotifyAPI_ParameterAddName isEqualToString:aName]) {
		return -20;
	} else if ([FxGripTileableEffectAddedToDocumentName isEqualToString:aName]) {
		return -18;
	} else if ([FxGripTileableEffectFlushName isEqualToString:aName]) {
		// After the base flag flush (−14) so flag words it writes are persisted this cycle.
		return -13;
	}

	return priority;
}


/*!
	@method		extAddParameters:
	@abstract	Registers the hidden ParameterData custom parameter that stores the records.
	@discussion	Introduced in FxGrip 0.1.0. The parameter carries no state, is never presented or
				animated, and stays out of the debug view. */
- (void)extAddParameters:(nonnull NSNotification*)notification
{
	NSDictionary *metaData = @{
		kFxParameterProperty_Factory: self,
		@"id": @(kFxParameterId_ParameterData),
		@"name": @"Plugin Parameter Data",
		@"type": kFxParameterType_Custom,
		@"flags": @[kParameterFlagString_DONT_DISPLAY, kParameterFlagString_HIDDEN, kParameterFlagString_NOT_ANIMATABLE, // kParameterFlagString_PRESETNOMETA,
					kParameterFlagString_NO_DEBUG, kParameterFlagString_NO_STATE]
	};
	[notification.userInfo.fxEffectParameters addObject:[metaData mutableCopy]];
}



/*!
	@method		extAddedToDocument:
	@abstract	Loads the stored records from the document's custom parameter.
	@discussion	Introduced in FxGrip 0.1.0. An instance without an add pass, such as a duplicate,
				takes the stored records whole. After an add pass the new records stay, and the
				changes the document saved are laid over them. The host decodes immutable
				dictionaries, so the store holds mutable copies of the records. An entry that is no
				record is skipped. The store does not become dirty, so opening a document does not
				write it. The host is asked outside the lock (Q-FCP-015). */
- (void)extAddedToDocument:(nonnull NSNotification*)notification
{
	NSObject<NSCopying, NSSecureCoding> *object = nil;
	[self.effect.apiManager.paramGetAPIv6 getCustomParameterValue:&object fromParameter:self.parameterID atTime:kCMTimeZero];

	NSMutableDictionary<NSNumber*, NSMutableDictionary<NSString*, id>*> *records = nil;
	if ([object isKindOfClass:NSDictionary.class]) {
		NSDictionary *stored = (NSDictionary *)object;
		records = [NSMutableDictionary dictionaryWithCapacity:stored.count];
		for (id pid in stored) {
			id record = stored[pid];
			if ([pid isKindOfClass:NSNumber.class] && [record isKindOfClass:NSDictionary.class]) {
				records[pid] = [NSMutableDictionary dictionaryWithDictionary:record];
			}
		}
	}
	for (NSNumber *pid in records.allKeys) {
		FxParameterFlags flags = 0;
		if ([records[pid][kExtParameterData_AddedAtRuntime] isEqual:@YES]
			&& ![self.effect.apiManager.paramGetAPIv6 getParameterFlags:&flags fromParameter:pid.unsignedIntValue]) {
			// Final Cut Pro brings no parameter back that the add pass did not add (Q-FCP-017).
			[records removeObjectForKey:pid];
		}
	}

	NSArray<NSNumber*> *menus = nil;
	@synchronized (self) {
		_documentAdded = YES;
		if (!records) {
			return;
		}
		if (!_pData) {
			_pData = NARC_RETAIN(records);
			return;
		}
		menus = [self mergeSavedRecords:records];
	}
	if (menus.count > 0) {
		// Final Cut Pro offers no dynamic parameter API until this callback returns (Q-FCP-017).
		dispatch_async(dispatch_get_main_queue(), ^{
			[self showMenusOfParameters:menus];
		});
	}
}

/*! Gives the host the stored menu of each parameter. Final Cut Pro keeps the selected number across a
	reopen and shows the declared entries, so a selection past them is blank (Q-FCP-017). The entries are
	already localized, so they go to the host's own API. */
- (void)showMenusOfParameters:(NSArray<NSNumber*> *)parameterIDs
{
	id<FxGripEffectHost> effect = self.effect;
	if (!effect) {
		return;
	}
	FxGripOOBParameterAccess *access = [FxGripOOBParameterAccess access:effect];
	for (NSNumber *pid in parameterIDs) {
		NSArray *entries = [self storedMenus:pid.unsignedIntValue];
		NSNumber *defaultIndex = [self objectForKey:kFxParameterProperty_Default fromParameter:pid.unsignedIntValue];
		if (![entries isKindOfClass:NSArray.class]) {
			continue;
		}
		NSError *error = [effect.apiManager.dynamicParamAPIv3_Raw setPopupMenuParameter:pid.unsignedIntValue
																				 entries:entries
																			defaultValue:[defaultIndex isKindOfClass:NSNumber.class] ? defaultIndex.unsignedIntValue : 0];
		if (error) {
			NSLog(@"%s Error: could not restore the menu of parameter %@: %@", __func__, pid, error);
		}
	}
	access.active = NO;
}

/*!
	Lays the changes a document saved over the records of the add pass. Only an entry the instance
	changed is taken, so a parameter that a newer plug-in declares otherwise follows the plug-in. An
	entry that already changed in this session stays. Returns the parameters whose menu came back. The
	caller holds the lock.
*/
- (NSArray<NSNumber*> *)mergeSavedRecords:(NSDictionary<NSNumber*, NSMutableDictionary<NSString*, id>*> *)saved
{
	NSMutableArray<NSNumber*> *menus = [NSMutableArray array];
	for (NSNumber *pid in saved) {
		NSMutableDictionary<NSString*, id> *savedRecord = saved[pid];
		NSMutableDictionary<NSString*, id> *record = _pData[pid];
		if (!record) {
			if ([savedRecord[kExtParameterData_AddedAtRuntime] isEqual:@YES]) {
				_pData[pid] = savedRecord;
			}
			continue;
		}
		NSArray *changed = savedRecord[kExtParameterData_ChangedKeys];
		if (![changed isKindOfClass:NSArray.class]) {
			continue;
		}
		for (NSString *key in changed) {
			if (savedRecord[key] == nil || [record[kExtParameterData_ChangedKeys] containsObject:key]) {
				continue;
			}
			record[key] = savedRecord[key];
			FxGripParameterDataMarkChanged(record, key);
			if ([key isEqual:kFxParameterProperty_MenuItems]) {
				[menus addObject:pid];
			}
		}
	}
	return menus;
}




// The parameter id and properties are read directly from the nested parameter dictionary:
// the guarded accessors require id+type+name together, which the API payloads do not
// always carry, and the outer dictionary holds only the id and the nested parameter.
- (void)extAPIParameterAdd:(nonnull NSNotification*)notification
{
	NSDictionary *parameter = notification.userInfo.fxParameter;
	NSNumber *pid = parameter[kFxParameterProperty_Id] ?: notification.userInfo[kFxParameterProperty_Id];
	if (!pid) {
		return;
	}

	BOOL declared = FxGripHostConfigurationForParameter(self.effect, pid.unsignedIntValue) != nil;
	@synchronized (self) {
		if (!_pData) {
			[self initData];
		}
		NSMutableDictionary<NSString*, id> *record = NARC_AUTORELEASE([parameter mutableCopy]);
		if (_documentAdded && !declared) {
			record[kExtParameterData_AddedAtRuntime] = @YES;
			_isChanged = YES;
		}
		_pData[pid] = record;

		_isCacheDirty = YES;
	}
	if (!flagCache(_parameterFlags) && self.addedToEffect && _documentAdded) {
		[self extFlush:notification];
	}
}



/*!
	@method		extAPIParameterGetFlags:
	@abstract	Merges the stored app-mask flag bits into the flags reported on a flags read.
	@discussion	Introduced in FxGrip 0.1.0. Returns when the parameter has no stored flags. */
- (void)extAPIParameterGetFlags:(nonnull NSNotification*)notification
{
	NSMutableDictionary *parameter = notification.userInfo.mutableFxParameter;
	NSNumber *pid = parameter[kFxParameterProperty_Id];

	NSNumber *storedValue = nil;
	@synchronized (self) {
		storedValue = pid != nil ? _pData[pid][kFxParameterProperty_Flags] : nil;
	}
	if (!storedValue) {
		return;
	}
	FxParameterFlags notified = ((NSNumber*)parameter[kFxParameterProperty_Flags]).unsignedIntValue;
	FxParameterFlags stored = storedValue.unsignedIntValue;
	parameter[kFxParameterProperty_Flags] = @(notified | (stored & kFxParameterFlag_APP_MASK));
}


/*!
	@method		extAPIParameterSetFlags:
	@abstract	Recaptures a parameter's app-mask flags on a flags write.
	@discussion	Introduced in FxGrip 0.1.0. Temporary flag bits are dropped before storing. */
- (void)extAPIParameterSetFlags:(nonnull NSNotification*)notification
{
	NSDictionary *parameter = notification.userInfo.fxParameter;
	NSNumber *pid = parameter[kFxParameterProperty_Id];

	@synchronized (self) {
		if (!pid || !_pData || !_pData[pid]) {
			return;
		}
		NSMutableDictionary<NSString*, id> *record = _pData[pid];
		FxParameterFlags stored = ((NSNumber*)record[kFxParameterProperty_Flags]).unsignedIntValue & kFxParameterFlag_APP_MASK;
		FxParameterFlags notified = ((NSNumber*)parameter[kFxParameterProperty_Flags]).unsignedIntValue & kFxParameterFlag_APP_MASK;
		record[kFxParameterProperty_Flags] = @(notified);
		if (notified != stored) {
			FxGripParameterDataMarkChanged(record, kFxParameterProperty_Flags);
			_isChanged = YES;
		}
		_isCacheDirty = YES;
	}
}


/*! @abstract Recaptures a parameter's menu items and default index on a menu write. */
- (void)extAPIParameterSetMenu:(nonnull NSNotification*)notification
{
	NSDictionary *parameter = notification.userInfo.fxParameter;
	NSNumber *pid = parameter[kFxParameterProperty_Id];

	@synchronized (self) {
		if (!pid || !_pData || !_pData[pid]) {
			return;
		}

		NSMutableDictionary<NSString*, id> *record = _pData[pid];
		NSArray *items = parameter[kFxParameterProperty_MenuItems];
		if (![items isEqual:record[kFxParameterProperty_MenuItems]]) {
			record[kFxParameterProperty_MenuItems] = items;
			FxGripParameterDataMarkChanged(record, kFxParameterProperty_MenuItems);
			_isChanged = YES;
			if (parameter[kFxParameterProperty_Default] != nil) {
				record[kFxParameterProperty_Default] = parameter[kFxParameterProperty_Default];
				FxGripParameterDataMarkChanged(record, kFxParameterProperty_Default);
			}
		}
		_isCacheDirty = YES;
	}
}



// when changing flags.
//

/*!
	@method		extAPIParameterRemove:
	@abstract	Drops a parameter's record and flushes when the instance is live.
	@discussion	Introduced in FxGrip 0.1.0. */
- (void)extAPIParameterRemove:(nonnull NSNotification*)notification
{
	NSNumber *pid = notification.userInfo.fxParameter[kFxParameterProperty_Id];
	
	@synchronized (self) {
		if (!_pData) {
			return;
		}
		[_pData removeObjectForKey:pid];
	
		_isCacheDirty = YES;
		_isChanged = _isChanged || _documentAdded;
	}
	if (!flagCache(_parameterFlags) && self.addedToEffect && _documentAdded) {
		[self extFlush:notification];
	}
}


/*! YES when a value survives a secure archive read with classes. One entry that does not, such as a
	tagged menu entry or the default value of a custom parameter, makes the host read the whole
	store as nil. */
static BOOL FxGripParameterDataIsStorable(id value, NSSet<Class> *classes)
{
	if ([value isKindOfClass:NSString.class] || [value isKindOfClass:NSNumber.class]) {
		return YES;
	}
	NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:NULL];
	return archived != nil && [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:archived error:NULL] != nil;
}

/*!
	@method		extFlush:
	@abstract	Persists the store to the custom parameter when it has unsaved changes.
	@discussion	Introduced in FxGrip 0.1.0. Returns when the store is clean or absent. An entry the
				document cannot give back stays out of the written value and remains in the store. A
				change the host refuses stays unsaved. Motion takes no value before
				pluginInstanceAddedToDocument returns, so the first refused change of an instance in a
				document is written again from the main queue. */
- (void)extFlush:(nonnull NSNotification*)notification
{
	NSMutableDictionary<NSNumber*, NSMutableDictionary<NSString*, id>*> *snapshot = nil;
	BOOL isChanged = NO;
	@synchronized (self) {
		if (!_isCacheDirty || !_pData) {
			return;
		}
		isChanged = _isChanged;
		_isCacheDirty = _isChanged = NO;

		snapshot = [NSMutableDictionary dictionaryWithCapacity:_pData.count];
		for (NSNumber *pid in _pData) {
			snapshot[pid] = NARC_AUTORELEASE([_pData[pid] mutableCopy]);
		}
	}
	NSSet<Class> *classes = self.dataClasses;
	for (NSMutableDictionary<NSString*, id> *record in snapshot.objectEnumerator) {
		for (NSString *key in record.allKeys) {
			if (!FxGripParameterDataIsStorable(record[key], classes)) {
				[record removeObjectForKey:key];
			}
		}
	}
	// The host may answer by asking for render state on another thread, which reads the records, so the
	// write happens outside the lock.
	BOOL written = [self.effect.apiManager.paramSetAPIv5 setCustomParameterValue:snapshot toParameter:self.parameterID atTime:kCMTimeZero];

	BOOL retry = NO;
	@synchronized (self) {
		if (written) {
			_isRetrying = NO;
		} else if (isChanged) {
			// The next add pass makes unchanged records again, so only a change is worth a write.
			_isCacheDirty = _isChanged = YES;
			retry = _documentAdded && !_isRetrying;
			_isRetrying = _isRetrying || retry;
		}
	}
	if (retry) {
		__weak FxGripParameterData *weakSelf = self;
		dispatch_async(dispatch_get_main_queue(), ^{
			id<FxGripEffectHost> effect = weakSelf.effect;
			if (effect != nil) {
				[FxGripOOBParameterAccess access:effect flush:YES].active = NO;
			}
		});
	}
}

@end




/*!
	@abstract	The effect-side accessors for the parameter data extension.
	@discussion	Introduced in FxGrip 0.1.0. parameterData resolves the loaded extension.
*/
@implementation FxGripTileableEffect (ParameterData)

- (FxGripParameterData*)parameterData
{
	return (FxGripParameterData*)[self extensionForClass:FxGripParameterData.class];
}


- (nonnull FxGripParameterData*)newParameterDataExtension
{
	return [FxGripParameterData.alloc init];
}


@end
