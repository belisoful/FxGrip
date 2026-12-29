/*!
	@file       FxGripPresetsParameter.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripPresetsParameter
	@abstract   Implements the presets popup menu, its live refresh, and selection handling.
	@discussion Introduced in FxGrip 0.1.0. The menu builds from the tag's user and plugin presets.
	            A parameter change routes a preset name to the presets API, an action entry to its
	            reveal or save handler, and Default to a recorded default. A path watcher on the
	            managed user preset folder rebuilds the menu and restores the recorded selection.
	            The Browse entry presents the preset browser in the plug-in's host window.
*/

#import <AppKit/AppKit.h>
#import "FxGripPresetsParameter.h"
#import "FxGripTileableEffect.h"
#import "FxGripTileableEffect+Notifications.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import "FxGripAPIAccessing.h"
#import "FxGripPresetsAPI_v1.h"
#import "FxGripParameterData.h"
#import "FxGripMeta.h"
#import "FxGripMetaManager.h"
#import "FxGripOOBParameterAccess.h"
#import "FxGripPresetBrowserView.h"
#import "FxGripWindow.h"
#import <BEFoundation/NSNotification+MutableUserInfo.h>
#import <BEFoundation/BEPathWatcher.h>
#import "FxGrip_ARC.h"

static const CGSize kFxGripPresetBrowserMinimumSize = {420, 320};
static const CGSize kFxGripPresetBrowserMaximumSize = {1280, 960};

@interface FxGripPresetsParameter ()
{
	BEPathWatcher *_userPresetWatcher;
	FxGripPresetBrowserView *_browser;
}

- (void)notifyPresetsParameterChanged:(nonnull NSNotification *)notification;
- (void)userPresetFolderChanged:(nonnull BEPathWatcher *)watcher;

@end


/*!
	@abstract	The popup menu parameter that lists and applies the presets for one tag.
	@discussion	Introduced in FxGrip 0.1.0. The parameter builds the menu at creation, watches the
				user preset folder for changes, and applies or records the selection on change. */
@implementation FxGripPresetsParameter

#pragma mark Host guards

/*! The meta extension is an optional host member; a minimal host records no selection. */
- (BOOL)hostHasMeta:(id<FxGripEffectHost>)effect
{
	return FxGripHostHasMeta(effect);
}

/*! The parameter-data stored menus, or nil for a host without the extension. */
- (nullable NSArray *)hostParameterDataMenusOf:(id<FxGripEffectHost>)effect
{
	return [FxGripHostParameterData(effect) storedMenus:self.parameterID];
}

+ (nullable NSString*)parameterTypeString
{
	return kFxParameterType_Presets;
}

+ (FxParameterType)parameterType
{
	return FxParameterType_Presets;
}

+ (nullable NSString*)presetTagForParameter:(nonnull NSDictionary*)parameter
{
	NSArray *tags = parameter.parameterTags;
	NSString *tag = tags.firstObject;
	return [tag isKindOfClass:NSString.class] ? tag : nil;
}

/*! The window extension is an optional member of the effect; a minimal host has none. */
+ (nullable FxGripWindow*)windowExtensionOf:(id<FxGripEffectHost>)effect
{
	if (![effect respondsToSelector:@selector(windowExtension)]) {
		return nil;
	}
	return [(FxGripTileableEffect *)effect windowExtension];
}

+ (BOOL)showsBrowserForParameter:(nonnull NSDictionary*)parameter
						  effect:(nonnull id<FxGripEffectHost>)effect
{
	id browser = parameter[kFxParameterProperty_PresetBrowser];
	if (![browser respondsToSelector:@selector(boolValue)] || ![browser boolValue]) {
		return NO;
	}
	return [self windowExtensionOf:effect] != nil;
}

/*! @abstract The non-empty names of the given presets, in order. */
+ (NSArray<NSString*>*)presetNames:(NSArray<FxGripPreset*>*)presets
{
	NSMutableArray *names = [NSMutableArray arrayWithCapacity:presets.count];
	for (FxGripPreset *preset in presets) {
		if ([preset.name isKindOfClass:NSString.class] && preset.name.length > 0) {
			[names addObject:preset.name];
		}
	}
	return names;
}

/*!
	@method		menuEntriesForParameter:effect:
	@abstract	Builds the ordered menu entry list for a configuration.
	@return		Default, the user and plugin preset names, and the browse, reveal, and save entries.
	@discussion	Introduced in FxGrip 0.1.0. An empty preset section and its separator are omitted.
				The browse entry is listed when showsBrowserForParameter:effect: answers YES. */
+ (nonnull NSArray<NSString*>*)menuEntriesForParameter:(nonnull NSDictionary*)parameter
											    effect:(nonnull id<FxGripEffectHost>)effect
{
	NSString *tag = [self presetTagForParameter:parameter];
	id<FxGripPresetsAPI_v1> presetsAPI = effect.apiManager.presetsAPIv1;

	NSMutableArray *entries = [NSMutableArray arrayWithObject:NSLocalizedString(kFxPresetsMenuEntry_Default, kFxPresetsMenuEntry_Default)];
	if (tag != nil && presetsAPI != nil) {
		NSArray *userNames = [self presetNames:[presetsAPI userPresetsForTag:tag]];
		if (userNames.count > 0) {
			[entries addObject:kFxPresetsMenuEntry_Separator];
			[entries addObjectsFromArray:userNames];
		}
		NSArray *pluginNames = [self presetNames:[presetsAPI pluginPresetsForTag:tag]];
		if (pluginNames.count > 0) {
			[entries addObject:kFxPresetsMenuEntry_Separator];
			[entries addObjectsFromArray:pluginNames];
		}
	}
	[entries addObject:kFxPresetsMenuEntry_Separator];
	if ([self showsBrowserForParameter:parameter effect:effect]) {
		[entries addObject:NSLocalizedString(kFxPresetsMenuEntry_Browse, kFxPresetsMenuEntry_Browse)];
	}
	[entries addObject:NSLocalizedString(kFxPresetsMenuEntry_Reveal, kFxPresetsMenuEntry_Reveal)];
	[entries addObject:NSLocalizedString(kFxPresetsMenuEntry_Save, kFxPresetsMenuEntry_Save)];
	return entries;
}

/*!
	@method		addParameter:toEffect:
	@abstract	Creates the presets popup menu on the effect with the built entry list.
	@return		YES when the host creates the parameter. */
+ (BOOL)addParameter:(nonnull NSDictionary *)parameter toEffect:(nonnull id<FxGripEffectHost>)effect
{
	return [effect.apiManager.paramCreateAPIv5 addPopupMenuWithName: parameter.parameterName
														parameterID: parameter.parameterID
													   defaultValue: 0
														menuEntries: [self menuEntriesForParameter:parameter effect:effect]
													 parameterFlags: parameter.parameterFlags];
}


#pragma mark Selection Handling

/*!
	@method		installNotifications
	@abstract	Observes parameter-change notifications and attaches the user preset watcher.
	@discussion	Introduced in FxGrip 0.1.0. */
- (void)installNotifications
{
	[super installNotifications];
	[self.effect.notifier addObserver:self
							 selector:@selector(notifyPresetsParameterChanged:)
								 name:FxGripTileableEffectParameterChangedName
							   object:self.effect];
	[self attachUserPresetWatcher];
}

- (void)removeObservers
{
	if (_userPresetWatcher != nil) {
		_userPresetWatcher.isActive = NO;
		NARC_RELEASE(_userPresetWatcher);
	}
	[self forgetBrowser];
	[super removeObservers];
}


#pragma mark Live Menu Refresh

/*!
	Watches the managed per-tag user preset folder; the watcher holds its target weakly
	and this parameter retains the watcher, so no cycle forms. The folder may not exist
	yet; the reveal and save actions re-attach after creating it.
*/
- (void)attachUserPresetWatcher
{
	// A watcher stops for good when its folder is deleted or renamed; a stopped watcher
	// is discarded so a fresh one can attach to the recreated folder.
	if (_userPresetWatcher != nil && !_userPresetWatcher.isActive) {
		NARC_RELEASE(_userPresetWatcher);
	}
	if (_userPresetWatcher != nil) {
		return;
	}
	NSString *tag = [self.class presetTagForParameter:_data];
	if (tag == nil) {
		return;
	}
	id<FxGripPresetsAPI_v1> presetsAPI = self.effect.apiManager.presetsAPIv1;
	NSURL *folderURL = [presetsAPI userPresetURL:tag];
	if (folderURL == nil || ![NSFileManager.defaultManager fileExistsAtPath:folderURL.path]) {
		return;
	}
	BEPathWatcher *watcher = [BEPathWatcher.alloc init];
	if ([watcher watchPath:folderURL.path target:self selector:@selector(userPresetFolderChanged:)]) {
		_userPresetWatcher = watcher;
	} else {
		NARC_RELEASE_RAW(watcher);
	}
}

// Filesystem events arrive off the host's threads; the refresh runs on the main queue
// inside an out-of-band access context.
- (void)userPresetFolderChanged:(nonnull BEPathWatcher *)watcher
{
	dispatch_async(dispatch_get_main_queue(), ^{
		[self refreshMenuEntriesAtTime:kCMTimeZero];
		[self reloadBrowser];
	});
}

/*! Rebuilds the menu on the host and remaps the recorded selection name to its new
	index, so a changed entry list cannot corrupt the selection. */
- (void)refreshMenuEntriesAtTime:(CMTime)time
{
	id<FxGripEffectHost> effect = self.effect;
	if (effect == nil) {
		return;
	}
	FxGripOOBParameterAccess *__attribute__((unused)) accessor = [FxGripOOBParameterAccess access:effect];

	NSArray *entries = [self.class menuEntriesForParameter:_data effect:effect];
	NSError *error = [effect.apiManager.dynamicParamAPIv3 setPopupMenuParameter:self.parameterID
																		 entries:entries
																	defaultValue:0];
	if (error != nil) {
		NSLog(@"%s Error: could not refresh the preset menu for parameter %d: %@", __func__, self.parameterID, error);
		return;
	}
	// The preset files decide the entries, so a document does not bring an older list back.
	[FxGripHostParameterData(effect) forgetMenuChangeOfParameter:self.parameterID];
	[self restoreSelectionAtTime:time];
}

// After the meta trigger (-10) has run its target-preset pass.
- (NSInteger)ncPriority:(nullable NSNotificationName)aName
{
	if ([FxGripTileableEffectParameterChangedName isEqualToString:aName]) {
		return -8;
	}
	return [super ncPriority:aName];
}

/*! The live menu recorded by FxGripParameterData wins over a rebuild, so entries that
	drifted since creation resolve by their recorded position. */
- (nullable NSString*)menuEntryNameAtIndex:(int)index
{
	if (index < 0) {
		return nil;
	}
	id<FxGripEffectHost> effect = self.effect;
	NSArray *entries = [self hostParameterDataMenusOf:effect];
	if (![entries isKindOfClass:NSArray.class]) {
		entries = [self.class menuEntriesForParameter:_data effect:effect];
	}
	if ((NSUInteger)index >= entries.count) {
		return nil;
	}
	NSString *name = entries[index];
	return [name isKindOfClass:NSString.class] ? name : nil;
}

/*! User presets shadow plugin presets of the same name, matching the menu order. */
- (nullable FxGripPreset*)presetNamed:(NSString*)name
{
	NSString *tag = [self.class presetTagForParameter:_data];
	if (tag == nil) {
		return nil;
	}
	id<FxGripPresetsAPI_v1> presetsAPI = self.effect.apiManager.presetsAPIv1;
	for (FxGripPreset *preset in [presetsAPI userPresetsForTag:tag]) {
		if ([preset.name isEqualToString:name]) {
			return preset;
		}
	}
	for (FxGripPreset *preset in [presetsAPI pluginPresetsForTag:tag]) {
		if ([preset.name isEqualToString:name]) {
			return preset;
		}
	}
	return nil;
}

/*! @abstract Records the selected preset name in the instance record when the host has meta. */
- (void)recordSelectedPresetName:(NSString*)name
{
	id<FxGripEffectHost> effect = self.effect;
	if (![self hostHasMeta:effect]) {
		return;
	}
	[FxGripHostMeta(effect) setMeta:name forKey:kFxMetaProperty_SelectedPreset toParameter:self.parameterID];
}

/*! Restores the recorded selection after an action entry, falling back to Default. */
- (void)restoreSelectionAtTime:(CMTime)time
{
	int index = 0;
	id<FxGripEffectHost> effect = self.effect;
	NSString *recorded = [self recordedPresetName];
	if (recorded != nil) {
		NSArray *entries = [self hostParameterDataMenusOf:effect];
		if (![entries isKindOfClass:NSArray.class]) {
			entries = [self.class menuEntriesForParameter:_data effect:effect];
		}
		NSUInteger recordedIndex = [entries indexOfObject:recorded];
		if (recordedIndex != NSNotFound) {
			index = (int)recordedIndex;
		}
	}
	[effect.apiManager.paramSetAPIv5 setIntValue:index toParameter:self.parameterID atTime:time];
}

/*! @abstract The preset name recorded in the instance record, or nil when none is recorded. */
- (nullable NSString*)recordedPresetName
{
	id<FxGripEffectHost> effect = self.effect;
	if (![self hostHasMeta:effect]) {
		return nil;
	}
	NSObject<NSSecureCoding, NSCopying> *recorded = nil;
	[FxGripHostMeta(effect) getMeta:&recorded forKey:kFxMetaProperty_SelectedPreset fromParameter:self.parameterID];
	return [recorded isKindOfClass:NSString.class] ? (NSString *)recorded : nil;
}


#pragma mark Preset Browser

/*!
	@method		browsePresetsAtTime:
	@abstract	Presents the preset browser in the plug-in's host window and restores the selection.
	@discussion	Introduced in FxGrip 0.1.0. The browser becomes the window extension's content
				view. A browser that is already presented is brought up to date. A call off the
				main thread presents on the main queue. */
- (void)browsePresetsAtTime:(CMTime)time
{
	// The host may deliver the change off the main thread, and views are built on it.
	if (NSThread.isMainThread) {
		[self presentBrowser];
	} else {
		dispatch_async(dispatch_get_main_queue(), ^{
			[self presentBrowser];
		});
	}
	[self restoreSelectionAtTime:time];
}

- (void)presentBrowser
{
	FxGripWindow *window = [self.class windowExtensionOf:self.effect];
	if (window == nil) {
		return;
	}
	if (_browser == nil) {
		_browser = [self newBrowser];
	}
	[self reloadBrowser];
	window.contentView = _browser;
	FxParameterId parameterID = self.parameterID;
	[window presentWindowWithMinimumSize:kFxGripPresetBrowserMinimumSize
							 maximumSize:kFxGripPresetBrowserMaximumSize
							  completion:^(NSView *parentView, NSError *error) {
		if (parentView == nil) {
			NSLog(@"%s Error: could not present the preset browser for parameter %d: %@", __func__, parameterID, error);
		}
	}];
}

- (FxGripPresetBrowserView*)newBrowser
{
	NSRect frame = NSMakeRect(0, 0, kFxGripPresetBrowserMinimumSize.width, kFxGripPresetBrowserMinimumSize.height);
	FxGripPresetBrowserView *browser = [[FxGripPresetBrowserView alloc] initWithFrame:frame];
	__weak typeof(self) weakSelf = self;
	__weak FxGripPresetBrowserView *weakBrowser = browser;
	browser.presetHandler = ^(FxGripPreset *preset) {
		[weakSelf applyBrowserPreset:preset];
	};
	// The view also leaves its window when other content replaces it, so the check waits
	// until the replacement is in place.
	browser.closeHandler = ^{
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf browserDidLeaveWindow:weakBrowser];
		});
	};
	return browser;
}

/*! Lists the tag's presets in the browser and highlights the recorded selection. */
- (void)reloadBrowser
{
	if (_browser == nil) {
		return;
	}
	NSString *tag = [self.class presetTagForParameter:_data];
	id<FxGripPresetsAPI_v1> presetsAPI = self.effect.apiManager.presetsAPIv1;
	NSArray<FxGripPreset*> *userPresets = tag != nil ? [presetsAPI userPresetsForTag:tag] : nil;
	NSArray<FxGripPreset*> *pluginPresets = tag != nil ? [presetsAPI pluginPresetsForTag:tag] : nil;
	[_browser setUserPresets:userPresets ?: @[] pluginPresets:pluginPresets ?: @[]];
	_browser.selectedPresetName = [self recordedPresetName];
}

/*! The host does not report that the user closed the window; the browser leaving it does. */
- (void)browserDidLeaveWindow:(nullable FxGripPresetBrowserView*)browser
{
	if (browser == nil || browser != _browser || browser.window != nil) {
		return;
	}
	FxGripWindow *window = [self.class windowExtensionOf:self.effect];
	if (window.contentView == browser) {
		window.contentView = nil;
		[window noteWindowClosed];
	}
	[self forgetBrowser];
}

- (void)forgetBrowser
{
	_browser.presetHandler = nil;
	_browser.closeHandler = nil;
	_browser = nil;
}

/*!
	@method		applyBrowserPreset:
	@abstract	Applies a preset the user selected in the browser.
	@discussion	Introduced in FxGrip 0.1.0. The selection arrives outside a host callback, so the
				preset applies inside an out-of-band access context at the host's current time.
				A successful apply records the name and moves the menu to it. */
- (void)applyBrowserPreset:(FxGripPreset*)preset
{
	id<FxGripEffectHost> effect = self.effect;
	FxGripOOBParameterAccess *accessor = [FxGripOOBParameterAccess access:effect];
	CMTime time = accessor.currentTime;
	if (!CMTIME_IS_NUMERIC(time)) {
		time = kCMTimeZero;
	}
	NSError *error = [effect.apiManager.presetsAPIv1 setPreset:preset options:kFxParameterPreset_Default atTime:time];
	if (error != nil) {
		NSLog(@"%s Error: could not apply the preset %@: %@", __func__, preset.name, error);
	} else {
		[self recordSelectedPresetName:preset.name];
		[self restoreSelectionAtTime:time];
	}
	accessor.active = NO;
}

/*!
	@method		revealUserPresetsAtTime:
	@abstract	Opens the managed user preset folder in Finder and restores the selection.
	@discussion	Introduced in FxGrip 0.1.0. The folder is created on demand, and the watcher
				attaches after creation. */
- (void)revealUserPresetsAtTime:(CMTime)time
{
	id<FxGripPresetsAPI_v1> presetsAPI = self.effect.apiManager.presetsAPIv1;
	NSString *tag = [self.class presetTagForParameter:_data];
	NSURL *folderURL = tag != nil ? [presetsAPI userPresetURL:tag] : [presetsAPI userPresetURL];
	if (folderURL != nil) {
		[NSFileManager.defaultManager createDirectoryAtURL:folderURL
							   withIntermediateDirectories:YES
												attributes:nil
													 error:NULL];
		[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[folderURL]];
	}
	[self attachUserPresetWatcher];
	[self restoreSelectionAtTime:time];
}

/*!
	@method		saveCurrentStateAsPresetAtTime:
	@abstract	Captures the current state as a user preset and refreshes the menu.
	@discussion	Introduced in FxGrip 0.1.0. A successful save tags the preset, attaches the watcher,
				and refreshes the menu. A failure restores the previous selection. */
- (void)saveCurrentStateAsPresetAtTime:(CMTime)time
{
	id<FxGripPresetsAPI_v1> presetsAPI = self.effect.apiManager.presetsAPIv1;
	FxGripPreset *preset = nil;
	NSError *error = [presetsAPI generatePreset:&preset fromLabel:self.parameterName ?: @"Preset"];
	if (error == nil && preset != nil) {
		preset.tag = [self.class presetTagForParameter:_data];
		if ([presetsAPI savePreset:preset remap:nil]) {
			// A watcher attached only now missed the write event; refresh explicitly.
			// refreshMenuEntriesAtTime: also restores the selection.
			[self attachUserPresetWatcher];
			[self refreshMenuEntriesAtTime:time];
			[self reloadBrowser];
			return;
		}
	} else {
		NSLog(@"%s Error: could not capture the preset: %@", __func__, error);
	}
	[self restoreSelectionAtTime:time];
}

/*!
	@method		notifyPresetsParameterChanged:
	@abstract	Routes a change of this parameter to the selected entry's action.
	@param		notification	The parameter-changed notification carrying the parameter ID and time.
	@discussion	Introduced in FxGrip 0.1.0. The handler resolves the selected menu index to an
				entry name.
				<ul>
				<li>Separator entry → no action.</li>
				<li>Browse entry → presents the preset browser.</li>
				<li>Reveal entry → opens the user preset folder.</li>
				<li>Save entry → captures the current state.</li>
				<li>Default entry → records the default selection.</li>
				<li>Preset name → applies the named preset and records its name.</li>
				</ul> */
- (void)notifyPresetsParameterChanged:(nonnull NSNotification *)notification
{
	NSNumber *pid = notification.userInfo[FxGripTileableEffectParameterChangedIDKey];
	if (![pid isKindOfClass:NSNumber.class] || pid.unsignedIntValue != self.parameterID) {
		return;
	}
	CMTime time = kCMTimeZero;
	NSDictionary *timeDict = notification.userInfo[FxGripTileableEffectParameterChangedAtTimeKey];
	if ([timeDict isKindOfClass:NSDictionary.class]) {
		time = CMTimeMakeFromDictionary((__bridge CFDictionaryRef)timeDict);
	}

	id<FxGripEffectHost> effect = self.effect;
	int index = 0;
	if (![effect.apiManager.paramGetAPIv6 getIntValue:&index fromParameter:self.parameterID atTime:time]) {
		return;
	}

	NSString *entry = [self menuEntryNameAtIndex:index];
	if (entry == nil || [entry isEqualToString:kFxPresetsMenuEntry_Separator]) {
		return;
	}
	if ([entry isEqualToString:NSLocalizedString(kFxPresetsMenuEntry_Browse, kFxPresetsMenuEntry_Browse)]) {
		[self browsePresetsAtTime:time];
		return;
	}
	if ([entry isEqualToString:NSLocalizedString(kFxPresetsMenuEntry_Reveal, kFxPresetsMenuEntry_Reveal)]) {
		[self revealUserPresetsAtTime:time];
		return;
	}
	if ([entry isEqualToString:NSLocalizedString(kFxPresetsMenuEntry_Save, kFxPresetsMenuEntry_Save)]) {
		[self saveCurrentStateAsPresetAtTime:time];
		return;
	}
	if ([entry isEqualToString:NSLocalizedString(kFxPresetsMenuEntry_Default, kFxPresetsMenuEntry_Default)]) {
		[self recordSelectedPresetName:entry];
		return;
	}

	FxGripPreset *preset = [self presetNamed:entry];
	if (preset == nil) {
		NSLog(@"%s Error: no preset named %@ for parameter %d.", __func__, entry, self.parameterID);
		return;
	}
	id<FxGripPresetsAPI_v1> presetsAPI = effect.apiManager.presetsAPIv1;
	NSError *error = [presetsAPI setPreset:preset options:kFxParameterPreset_Default atTime:time];
	if (error != nil) {
		NSLog(@"%s Error: could not apply the preset %@: %@", __func__, entry, error);
		return;
	}
	[self recordSelectedPresetName:entry];
}

@end
