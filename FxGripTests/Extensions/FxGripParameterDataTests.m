/*!
	@file       FxGripParameterDataTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripParameterDataTests
	@abstract   Unit tests for the FxGripParameterData extension record cache.
	@discussion Introduced in FxGrip 0.1.0. Stub host API objects supply the stored document value and record the flush writes. The tests cover the hidden ParameterData parameter registration and handler priorities, the record seeding from the creation-API payload, the flag merge and store passes, the menu-item store, the stored accessors, removal, document load, the changes a reopened document lays over the add pass, direct record access, and the flush that persists the cache.
*/

#import <XCTest/XCTest.h>
#import <CoreMedia/CoreMedia.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripParameterFlags.h>
#import <FxGrip/FxGripAPINotifications.h>
#import <FxGrip/FxGripTileableEffect+Notifications.h>
#import <FxGrip/FxGripParameterData.h>

static const FxParameterId kPDataTestParamA = 21;
static const FxParameterId kPDataTestParamB = 22;

// The test target links only FxGrip and XCTest, so NSPriorityNotificationCenter
// (from BEFoundation) is resolved at runtime by name to avoid an unlinked symbol.
static NSNotificationCenter *FxGripPDataTestMakePriorityCenter(void)
{
	Class cls = NSClassFromString(@"NSPriorityNotificationCenter");
	return [[cls alloc] init];
}

/*!
	The payload the creation API posts: the parameter dictionary sits under
	FxGripNotifyAPI_ParameterKey and the top level repeats the ID. The nested dictionary is
	mutable, matching FxGripParameterCreationAPI_v5.
*/
static NSMutableDictionary *FxGripPDataTestAddUserInfo(FxParameterId parameterID)
{
	return @{
		kFxParameterProperty_Id: @(parameterID),
		FxGripNotifyAPI_ParameterKey: @{
			kFxParameterProperty_Id: @(parameterID),
			kFxParameterProperty_Type: @(FxParameterType_Float),
			kFxParameterProperty_Name: @"Test Parameter",
			kFxParameterProperty_ParentId: @(kFxParameterId_TopLevelGroup),
			kFxParameterProperty_Flags: @(kFxParameterFlag_DISABLED | kFxParameterFlag_NOT_ANIMATABLE),
			kFxParameterProperty_Selector: @"clickTestParameter"
		}.mutableCopy
	}.mutableCopy;
}

static NSNotification *FxGripPDataTestNotification(NSNotificationName name, id object, NSDictionary *userInfo)
{
	return [NSNotification notificationWithName:name object:object userInfo:userInfo];
}

/*! Builds the userInfo shape the flag and menu handlers read. */
static NSMutableDictionary *FxGripPDataTestParameterUserInfo(FxParameterId parameterID, NSDictionary *entries)
{
	NSMutableDictionary *parameter = @{kFxParameterProperty_Id: @(parameterID)}.mutableCopy;
	[parameter addEntriesFromDictionary:entries];
	return @{
		kFxParameterProperty_Id: @(parameterID),
		FxGripNotifyAPI_ParameterKey: parameter
	}.mutableCopy;
}

#pragma mark - Test doubles

// Records every custom-value write the flush performs.
@interface FxGripPDataTestStubSetAPI : NSObject
@property (nonatomic, strong) NSMutableArray *values;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *parameterIDs;
@property (nonatomic, assign) BOOL refuses;
@property (nonatomic, assign) NSUInteger refusedCount;
@end

@implementation FxGripPDataTestStubSetAPI

- (instancetype)init
{
	self = [super init];
	if (self) {
		_values = NSMutableArray.new;
		_parameterIDs = NSMutableArray.new;
	}
	return self;
}

- (BOOL)setCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> *)value
					toParameter:(UInt32)parameterID
						 atTime:(CMTime)time
{
	if (self.refuses) {
		self.refusedCount += 1;
		return NO;
	}
	[self.values addObject:value ?: NSNull.null];
	[self.parameterIDs addObject:@(parameterID)];
	return YES;
}

@end

// Hands the extension the dictionary stored in the document.
@interface FxGripPDataTestStubGetAPI : NSObject
@property (nonatomic, strong) NSObject<NSSecureCoding, NSCopying> *storedValue;
@property (nonatomic, assign) FxParameterId lastRequestedParameter;
@property (nonatomic, assign) NSUInteger requestCount;
@property (nonatomic, strong) NSSet<NSNumber *> *missingParameters;
@end

@implementation FxGripPDataTestStubGetAPI

- (BOOL)getParameterFlags:(FxParameterFlags *)flags fromParameter:(UInt32)parameterID
{
	return ![self.missingParameters containsObject:@(parameterID)];
}

- (BOOL)getCustomParameterValue:(NSObject<NSSecureCoding, NSCopying> * _Nullable * _Nonnull)value
				  fromParameter:(UInt32)parameterID
						 atTime:(CMTime)time
{
	self.lastRequestedParameter = parameterID;
	self.requestCount += 1;
	if (!self.storedValue) {
		return NO;
	}
	*value = self.storedValue;
	return YES;
}

@end

// Counts the open host actions.
@interface FxGripPDataTestStubActionAPI : NSObject
@property (nonatomic, assign) NSInteger openActions;
@end

@implementation FxGripPDataTestStubActionAPI

- (void)startAction:(id)sender
{
	self.openActions += 1;
}

- (void)endAction:(id)sender
{
	self.openActions -= 1;
}

- (CMTime)currentTime
{
	return kCMTimeZero;
}

@end

// Records the menus written to the host, and whether an action was open.
@interface FxGripPDataTestStubDynamicAPI : NSObject
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *menus;
@property (nonatomic, weak) FxGripPDataTestStubActionAPI *actionAPI;
@end

@implementation FxGripPDataTestStubDynamicAPI

- (NSError *)setPopupMenuParameter:(UInt32)parameterID entries:(NSArray *)entries defaultValue:(UInt32)defaultValue
{
	self.menus = self.menus ?: [NSMutableArray array];
	[self.menus addObject:@{ @"id": @(parameterID), @"entries": entries, @"default": @(defaultValue),
							 @"action": @(self.actionAPI.openActions) }];
	return nil;
}

@end

@interface FxGripPDataTestStubAPIManager : NSObject
@property (nonatomic, strong) FxGripPDataTestStubDynamicAPI *dynamicParamAPIv3_Raw;
@property (nonatomic, strong) FxGripPDataTestStubActionAPI *customParameterActionAPIv4;
@property (nonatomic, strong) FxGripPDataTestStubGetAPI *paramGetAPIv6;
@property (nonatomic, strong) FxGripPDataTestStubSetAPI *paramSetAPIv5;
@end

@implementation FxGripPDataTestStubAPIManager
@end

// FxGripTileableEffect's designated initializer registers into the process-wide
// notification center, so the extension is exercised against a stub exposing the
// members FxGripParameterData reads.
@interface FxGripPDataTestStubEffect : NSObject
@property (nonatomic, assign) BOOL addedToDocument;
@property (nonatomic, assign) BOOL addedParameters;
@property (nonatomic, strong) NSNotificationCenter *notifier;
@property (nonatomic, strong) FxGripPDataTestStubAPIManager *apiManager;
@property (nonatomic, strong) NSDictionary<NSNumber *, NSDictionary *> *configuration;
@end

@implementation FxGripPDataTestStubEffect

- (NSDictionary *)configurationForParameter:(FxParameterId)parameterID
{
	return self.configuration[@(parameterID)];
}

- (id)effectBase
{
	// The stub plays the full effect; rich reads route back to it, as the old cast did.
	return self;
}


- (instancetype)init
{
	self = [super init];
	if (self) {
		_notifier = FxGripPDataTestMakePriorityCenter();
		_apiManager = FxGripPDataTestStubAPIManager.new;
		_apiManager.paramGetAPIv6 = FxGripPDataTestStubGetAPI.new;
		_apiManager.paramSetAPIv5 = FxGripPDataTestStubSetAPI.new;
		_apiManager.dynamicParamAPIv3_Raw = FxGripPDataTestStubDynamicAPI.new;
		_apiManager.customParameterActionAPIv4 = FxGripPDataTestStubActionAPI.new;
		_apiManager.dynamicParamAPIv3_Raw.actionAPI = _apiManager.customParameterActionAPIv4;
	}
	return self;
}

@end

#pragma mark - Tests

@interface FxGripParameterDataTests : XCTestCase
@property (nonatomic, strong) FxGripParameterData *extension;
@property (nonatomic, strong) FxGripPDataTestStubEffect *effect;
@end

@implementation FxGripParameterDataTests

- (void)setUp
{
	[super setUp];
	self.extension = [FxGripParameterData.alloc init];
	self.effect = [FxGripPDataTestStubEffect.alloc init];
	[self.extension extLoadWithEffect:(id)self.effect];
}

- (void)tearDown
{
	self.extension = nil;
	self.effect = nil;
	[super tearDown];
}

- (FxGripPDataTestStubSetAPI *)setAPI
{
	return self.effect.apiManager.paramSetAPIv5;
}

- (FxGripPDataTestStubGetAPI *)getAPI
{
	return self.effect.apiManager.paramGetAPIv6;
}

/*! Drives one creation-API notification, returning the payload that was posted. */
- (NSMutableDictionary *)seedParameter:(FxParameterId)parameterID
{
	NSMutableDictionary *userInfo = FxGripPDataTestAddUserInfo(parameterID);
	[self.extension extAPIParameterAdd:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterAddName,
															   self.effect,
															   userInfo)];
	return userInfo;
}

/*! Marks the extension as belonging to a live parameter so the handlers flush eagerly. */
- (void)attachToLiveParameter
{
	[self.extension parameterForDictionary:@{
		kFxParameterProperty_Id: @(kFxParameterId_ParameterData),
		kFxParameterProperty_Type: kFxParameterType_Custom,
		kFxParameterProperty_Name: @"Plugin Parameter Data",
		kFxParameterProperty_Flags: @(0)
	}];
	// The extension tracks document entry from the notification, as it does under the base.
	[self.effect.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:self.effect];
}

#pragma mark Registration

/*! @abstract A freshly initialized extension targets the ParameterData parameter id, starts unloaded and clean, and keys to its class name. */
- (void)testInitTargetsTheParameterDataParameterAndStartsUnloaded
{
	FxGripParameterData *extension = [FxGripParameterData.alloc init];

	XCTAssertEqual(extension.parameterID, (FxParameterId)kFxParameterId_ParameterData);
	XCTAssertEqual(extension.parameterID, (FxParameterId)9998);
	XCTAssertFalse(extension.isLoaded);
	XCTAssertFalse(extension.isCacheDirty);
	XCTAssertNil(extension.data);
	XCTAssertEqualObjects(extension.extKey, @"FxGripParameterData");
}

/*! @abstract The handler priorities order the add, added-to-document, and flush passes around the effect's own passes. */
- (void)testHandlerPriorityOrdersTheRecordPassesAroundTheEffect
{
	XCTAssertEqual([self.extension ncPriority:FxGripNotifyAPI_ParameterAddName], (NSInteger)-20);
	XCTAssertEqual([self.extension ncPriority:FxGripTileableEffectAddedToDocumentName], (NSInteger)-18);
	// Flush persists AFTER the base's −14 flag flush so it captures the flag words that
	// pass writes; a value at or before −14 would flush a store re-dirtied moments later.
	XCTAssertEqual([self.extension ncPriority:FxGripTileableEffectFlushName], (NSInteger)-13);
	XCTAssertEqual([self.extension ncPriority:FxGripTileableEffectInitName], FxGripExtensionDefaultPriority);
	XCTAssertEqual([self.extension ncPriority:nil], FxGripExtensionDefaultPriority);
}

/*! @abstract Adding parameters registers the hidden custom ParameterData parameter with its factory and hidden, no-state flags. */
- (void)testExtAddParametersRegistersTheHiddenParameterDataParameter
{
	NSMutableArray *parameters = NSMutableArray.new;

	[self.extension extAddParameters:FxGripPDataTestNotification(FxGripTileableEffectAddParametersName,
															 self.effect,
															 @{FxGripTileableEffectParametersKey: parameters})];

	XCTAssertEqual(parameters.count, (NSUInteger)1);

	NSDictionary *parameter = parameters.firstObject;
	XCTAssertTrue([parameter isKindOfClass:NSMutableDictionary.class],
				  @"the effect edits the registration entry in place");
	XCTAssertEqualObjects(parameter[kFxParameterProperty_Factory], self.extension);
	XCTAssertEqualObjects(parameter[kFxParameterProperty_Id], @(kFxParameterId_ParameterData));
	XCTAssertEqualObjects(parameter[kFxParameterProperty_Name], @"Plugin Parameter Data");
	XCTAssertEqualObjects(parameter[kFxParameterProperty_Type], kFxParameterType_Custom);

	NSArray *flags = parameter[kFxParameterProperty_Flags];
	XCTAssertTrue([flags containsObject:kParameterFlagString_DONT_DISPLAY]);
	XCTAssertTrue([flags containsObject:kParameterFlagString_HIDDEN]);
	XCTAssertTrue([flags containsObject:kParameterFlagString_NOT_ANIMATABLE]);
	XCTAssertTrue([flags containsObject:kParameterFlagString_NO_DEBUG]);
	XCTAssertTrue([flags containsObject:kParameterFlagString_NO_STATE]);
}

#pragma mark Record Seeding

/*! @abstract A parameter add seeds the record from the nested payload and marks the cache loaded and dirty. */
- (void)testParameterAddSeedsTheRecordFromTheNestedPayload
{
	[self seedParameter:kPDataTestParamA];

	XCTAssertTrue(self.extension.isLoaded);
	XCTAssertTrue(self.extension.isCacheDirty);

	NSDictionary *record = self.extension.data[@(kPDataTestParamA)];
	XCTAssertNotNil(record);
	XCTAssertEqualObjects(record[kFxParameterProperty_Id], @(kPDataTestParamA));
	XCTAssertEqualObjects(record[kFxParameterProperty_Name], @"Test Parameter");
}

/*! @abstract A parameter add falls back to the top-level id when the nested payload omits it. */
- (void)testParameterAddFallsBackToTheTopLevelIdWhenTheNestedPayloadOmitsIt
{
	NSMutableDictionary *userInfo = @{
		kFxParameterProperty_Id: @(kPDataTestParamA),
		FxGripNotifyAPI_ParameterKey: @{kFxParameterProperty_Name: @"No Nested Id"}.mutableCopy
	}.mutableCopy;

	[self.extension extAPIParameterAdd:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterAddName,
															   self.effect,
															   userInfo)];

	XCTAssertNotNil(self.extension.data[@(kPDataTestParamA)]);
	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamA)][kFxParameterProperty_Name], @"No Nested Id");
}

/*! @abstract A parameter add carrying no id at either level seeds nothing and leaves the cache unloaded. */
- (void)testParameterAddWithoutAnyIdSeedsNothing
{
	[self.extension extAPIParameterAdd:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterAddName,
															   self.effect,
															   @{FxGripNotifyAPI_ParameterKey: @{}.mutableCopy})];

	XCTAssertFalse(self.extension.isLoaded);
	XCTAssertFalse(self.extension.isCacheDirty);
}

/*! @abstract A parameter add stores a copy detached from the posted payload, so mutating the payload afterward does not change the record. */
- (void)testParameterAddStoresACopyDetachedFromThePostedPayload
{
	NSMutableDictionary *userInfo = [self seedParameter:kPDataTestParamA];

	NSMutableDictionary *posted = userInfo[FxGripNotifyAPI_ParameterKey];
	posted[kFxParameterProperty_Name] = @"Renamed After The Post";

	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamA)][kFxParameterProperty_Name],
						  @"Test Parameter");
}

/*! @abstract A parameter add replaces an earlier record for the same parameter, discarding its stored custom entries. */
- (void)testParameterAddReplacesAnEarlierRecordForTheSameParameter
{
	[self seedParameter:kPDataTestParamA];
	[self.extension setObject:@"stale" forKey:@"custom" toParameter:kPDataTestParamA];

	[self seedParameter:kPDataTestParamA];

	XCTAssertNil([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA]);
	XCTAssertEqual(self.extension.data.count, (NSUInteger)1);
}

/*! @abstract A parameter add flushes the cache immediately once the parameter is live in the document. */
- (void)testParameterAddFlushesImmediatelyOnceTheParameterIsLiveInTheDocument
{
	[self attachToLiveParameter];

	[self seedParameter:kPDataTestParamA];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)1);
	XCTAssertEqualObjects(self.setAPI.parameterIDs.firstObject, @(kFxParameterId_ParameterData));
	XCTAssertFalse(self.extension.isCacheDirty);
}

/*! @abstract A parameter add defers the write and leaves the cache dirty while the effect is not yet in the document. */
- (void)testParameterAddDefersTheWriteWhileTheEffectIsNotInTheDocument
{
	[self seedParameter:kPDataTestParamA];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)0);
	XCTAssertTrue(self.extension.isCacheDirty);
}

#pragma mark Stored Accessors

/*! @abstract The stored accessors read back the type, flags, parent id, and selector the seeding stored, with nil menus. */
- (void)testStoredAccessorsReadBackTheEntriesTheSeedingStored
{
	[self seedParameter:kPDataTestParamA];

	XCTAssertEqual([self.extension storedType:kPDataTestParamA], FxParameterType_Float);
	XCTAssertEqual([self.extension storedFlags:kPDataTestParamA],
				   (FxParameterFlags)(kFxParameterFlag_DISABLED | kFxParameterFlag_NOT_ANIMATABLE));
	XCTAssertEqual([self.extension storedParentId:kPDataTestParamA], (FxParameterId)kFxParameterId_TopLevelGroup);
	XCTAssertEqualObjects([self.extension storedSelector:kPDataTestParamA], @"clickTestParameter");
	XCTAssertNil([self.extension storedMenus:kPDataTestParamA]);
}

/*! @abstract The record key constants equal the matching parameter-property key constants. */
- (void)testStoredAccessorsAndTheRecordKeysNameTheSameEntries
{
	XCTAssertEqualObjects(kExtParameterData_Type, kFxParameterProperty_Type);
	XCTAssertEqualObjects(kExtParameterData_Flag, kFxParameterProperty_Flags);
	XCTAssertEqualObjects(kExtParameterData_SubGroup, kFxParameterProperty_ParentId);
	XCTAssertEqualObjects(kExtParameterData_MenuItems, kFxParameterProperty_MenuItems);
	XCTAssertEqualObjects(kExtParameterData_Selector, kFxParameterProperty_Selector);
	XCTAssertEqualObjects(kExtParameterData_MenuItems, @"items");
}

/*! @abstract The stored accessors return sentinel values before anything is seeded. */
- (void)testStoredAccessorsReturnSentinelsBeforeAnythingIsSeeded
{
	XCTAssertEqual([self.extension storedType:kPDataTestParamA], (FxParameterType)0);
	XCTAssertEqual([self.extension storedFlags:kPDataTestParamA], (FxParameterFlags)0);
	XCTAssertEqual([self.extension storedParentId:kPDataTestParamA], (FxParameterId)-1);
	XCTAssertNil([self.extension storedMenus:kPDataTestParamA]);
	XCTAssertNil([self.extension storedSelector:kPDataTestParamA]);
}

/*! @abstract The stored accessors return sentinel values for a parameter with no record. */
- (void)testStoredAccessorsReturnSentinelsForAnUnknownParameter
{
	[self seedParameter:kPDataTestParamA];

	XCTAssertEqual([self.extension storedType:kPDataTestParamB], (FxParameterType)0);
	XCTAssertEqual([self.extension storedFlags:kPDataTestParamB], (FxParameterFlags)0);
	XCTAssertEqual([self.extension storedParentId:kPDataTestParamB], (FxParameterId)-1);
	XCTAssertNil([self.extension storedMenus:kPDataTestParamB]);
	XCTAssertNil([self.extension storedSelector:kPDataTestParamB]);
}

#pragma mark Flags

/*! @abstract The get-flags handler merges the stored application flag bits into the host payload flags. */
- (void)testGetFlagsMergesTheStoredApplicationBitsIntoThePayload
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extAPIParameterSetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetFlagsName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA,
				@{kFxParameterProperty_Flags: @(kFxParameterFlag_NO_DEBUG | kFxParameterFlag_HIDDEN_PROXY)}))];

	NSMutableDictionary *userInfo = FxGripPDataTestParameterUserInfo(kPDataTestParamA,
		@{kFxParameterProperty_Flags: @(kFxParameterFlag_DISABLED)});
	[self.extension extAPIParameterGetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterGetFlagsName, self.effect, userInfo)];

	FxParameterFlags merged = ((NSNumber *)userInfo.fxParameter[kFxParameterProperty_Flags]).unsignedIntValue;
	XCTAssertEqual(merged, (FxParameterFlags)(kFxParameterFlag_DISABLED
											  | kFxParameterFlag_NO_DEBUG
											  | kFxParameterFlag_HIDDEN_PROXY));
}

/*! @abstract The get-flags handler leaves the host flags unchanged when the record carries no flags. */
- (void)testGetFlagsLeavesTheHostBitsAloneWhenTheRecordCarriesNoFlags
{
	[self.extension extAPIParameterAdd:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterAddName, self.effect,
		@{
			kFxParameterProperty_Id: @(kPDataTestParamA),
			FxGripNotifyAPI_ParameterKey: @{kFxParameterProperty_Id: @(kPDataTestParamA)}.mutableCopy
		})];

	NSMutableDictionary *userInfo = FxGripPDataTestParameterUserInfo(kPDataTestParamA,
		@{kFxParameterProperty_Flags: @(kFxParameterFlag_DISABLED)});
	[self.extension extAPIParameterGetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterGetFlagsName, self.effect, userInfo)];

	XCTAssertEqualObjects(userInfo.fxParameter[kFxParameterProperty_Flags], @(kFxParameterFlag_DISABLED));
}

/*! @abstract The get-flags handler leaves the host flags unchanged for a parameter with no record. */
- (void)testGetFlagsLeavesTheHostBitsAloneForAnUnknownParameter
{
	[self seedParameter:kPDataTestParamA];

	NSMutableDictionary *userInfo = FxGripPDataTestParameterUserInfo(kPDataTestParamB,
		@{kFxParameterProperty_Flags: @(kFxParameterFlag_DISABLED)});
	[self.extension extAPIParameterGetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterGetFlagsName, self.effect, userInfo)];

	XCTAssertEqualObjects(userInfo.fxParameter[kFxParameterProperty_Flags], @(kFxParameterFlag_DISABLED));
}

/*! @abstract The set-flags handler stores only the application flag bits, dropping the host and temporary bits, and marks the cache dirty. */
- (void)testSetFlagsStoresOnlyTheApplicationBits
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	FxParameterFlags notified = kFxParameterFlag_DISABLED			// host bit, dropped
							  | kFxParameterFlag_CACHE				// temp bit, dropped
							  | kFxParameterFlag_CACHEDIRTY			// temp bit, dropped
							  | kFxParameterFlag_SAVING				// temp bit, dropped
							  | kFxParameterFlag_NO_DEBUG			// application bit, kept
							  | kFxParameterFlag_PRESETNOMETA;		// application bit, kept
	[self.extension extAPIParameterSetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetFlagsName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{kFxParameterProperty_Flags: @(notified)}))];

	XCTAssertEqual([self.extension storedFlags:kPDataTestParamA],
				   (FxParameterFlags)(kFxParameterFlag_NO_DEBUG | kFxParameterFlag_PRESETNOMETA));
	XCTAssertTrue(self.extension.isCacheDirty);
}

/*! @abstract The set-flags handler ignores a parameter with no record and leaves the cache clean. */
- (void)testSetFlagsIgnoresAParameterWithNoRecord
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self.extension extAPIParameterSetFlags:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetFlagsName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamB, @{kFxParameterProperty_Flags: @(kFxParameterFlag_NO_DEBUG)}))];

	XCTAssertNil(self.extension.data[@(kPDataTestParamB)]);
	XCTAssertFalse(self.extension.isCacheDirty);
}

#pragma mark Menus

/*! @abstract The set-menu handler stores the items under the menu-items key the accessor reads and marks the cache dirty. */
- (void)testSetMenuStoresTheItemsUnderTheKeyTheAccessorReads
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	NSArray *items = @[@"First", @"-", @"Second"];
	[self.extension extAPIParameterSetMenu:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetMenuName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{kFxParameterProperty_MenuItems: items}))];

	XCTAssertEqualObjects([self.extension storedMenus:kPDataTestParamA], items);
	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamA)][kExtParameterData_MenuItems], items);
	XCTAssertTrue(self.extension.isCacheDirty);
}

/*! @abstract The set-menu handler ignores a parameter with no record and leaves the cache clean. */
- (void)testSetMenuIgnoresAParameterWithNoRecord
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self.extension extAPIParameterSetMenu:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetMenuName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamB, @{kFxParameterProperty_MenuItems: @[@"x"]}))];

	XCTAssertNil([self.extension storedMenus:kPDataTestParamB]);
	XCTAssertFalse(self.extension.isCacheDirty);
}

#pragma mark Removal

/*! @abstract A parameter remove drops the record the dynamic API names and leaves the others, marking the cache dirty. */
- (void)testParameterRemoveDropsTheRecordTheDynamicAPINames
{
	[self seedParameter:kPDataTestParamA];
	[self seedParameter:kPDataTestParamB];

	[self.extension extAPIParameterRemove:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterRemoveName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{}))];

	XCTAssertNil(self.extension.data[@(kPDataTestParamA)]);
	XCTAssertNotNil(self.extension.data[@(kPDataTestParamB)]);
	XCTAssertTrue(self.extension.isCacheDirty);
}

/*! @abstract A parameter remove before anything is loaded leaves the cache unloaded and clean. */
- (void)testParameterRemoveBeforeAnythingIsLoadedDoesNothing
{
	[self.extension extAPIParameterRemove:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterRemoveName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{}))];

	XCTAssertFalse(self.extension.isLoaded);
	XCTAssertFalse(self.extension.isCacheDirty);
}

/*! @abstract A parameter remove flushes the cache immediately once the parameter is live in the document. */
- (void)testParameterRemoveFlushesImmediatelyOnceTheParameterIsLiveInTheDocument
{
	[self seedParameter:kPDataTestParamA];
	[self attachToLiveParameter];

	[self.extension extAPIParameterRemove:
		FxGripPDataTestNotification(FxGripNotifyAPI_ParameterRemoveName, self.effect,
			FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{}))];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)1);
	XCTAssertFalse(self.extension.isCacheDirty);
}

#pragma mark Persistence

/*! @abstract Flush writes the cache to the ParameterData parameter once per dirty cycle and skips an unchanged cache. */
- (void)testFlushWritesTheCacheOncePerDirtyCycle
{
	[self seedParameter:kPDataTestParamA];
	XCTAssertTrue(self.extension.isCacheDirty);

	NSNotification *flush = FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil);
	[self.extension extFlush:flush];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)1);
	XCTAssertEqualObjects(self.setAPI.parameterIDs.firstObject, @(kFxParameterId_ParameterData));
	XCTAssertEqualObjects(self.setAPI.values.firstObject, self.extension.data);
	XCTAssertFalse(self.extension.isCacheDirty);

	[self.extension extFlush:flush];
	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)1, @"an unchanged cache is not written again");

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self.extension extFlush:flush];
	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)2);
}

/*! Runs the blocks waiting on the main queue. */
- (void)runMainQueue
{
	XCTestExpectation *ran = [self expectationWithDescription:@"main queue"];
	dispatch_async(dispatch_get_main_queue(), ^{
		[ran fulfill];
	});
	[self waitForExpectations:@[ran] timeout:5];
}

/*! @abstract A change made where the host takes no value is written once from the main queue, as Motion needs for a change made in pluginInstanceAddedToDocument. */
- (void)testAChangeTheHostRefusesIsWrittenAfterwards
{
	[self seedParameter:kPDataTestParamA];
	[self attachToLiveParameter];
	FxGripPDataTestStubSetAPI *setAPI = self.setAPI;
	self.effect.apiManager.paramSetAPIv5 = nil;

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	XCTAssertTrue(self.extension.isCacheDirty, @"a refused change is not saved");

	self.effect.apiManager.paramSetAPIv5 = setAPI;
	[self runMainQueue];
	XCTAssertEqual(setAPI.values.count, (NSUInteger)1);
	XCTAssertEqualObjects([(NSDictionary *)setAPI.values.lastObject objectForKey:@(kPDataTestParamA)][@"custom"], @"value");
	XCTAssertFalse(self.extension.isCacheDirty);

	[self runMainQueue];
	XCTAssertEqual(setAPI.values.count, (NSUInteger)1);
}

/*! @abstract A host that keeps refusing gets one repeated write, and the change waits for the next flush. */
- (void)testAHostThatKeepsRefusingIsAskedOnceMore
{
	[self seedParameter:kPDataTestParamA];
	[self attachToLiveParameter];
	self.setAPI.refuses = YES;
	const NSUInteger before = self.setAPI.refusedCount;

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	[self runMainQueue];
	[self runMainQueue];
	XCTAssertEqual(self.setAPI.refusedCount - before, (NSUInteger)2);

	self.setAPI.refuses = NO;
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	XCTAssertEqualObjects([(NSDictionary *)self.setAPI.values.lastObject objectForKey:@(kPDataTestParamA)][@"custom"], @"value");
}

/*! @abstract The records of the add pass are made again on every open, so a refusal of them leaves an untouched document alone. */
- (void)testRefusedRecordsOfTheAddPassAreNotWrittenAfterwards
{
	self.setAPI.refuses = YES;
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	self.setAPI.refuses = NO;
	[self attachToLiveParameter];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	[self runMainQueue];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)0);
}

/*! @abstract Flush writes nothing before anything is loaded. */
- (void)testFlushWritesNothingBeforeAnythingIsLoaded
{
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)0);
}

#pragma mark Document Load

/*! @abstract Added-to-document adopts the dictionary stored in the document and reads its records through the stored accessors. */
- (void)testAddedToDocumentAdoptsTheDictionaryStoredInTheDocument
{
	NSMutableDictionary *stored = @{
		@(kPDataTestParamA): @{kFxParameterProperty_Selector: @"storedSelector"}.mutableCopy
	}.mutableCopy;
	self.getAPI.storedValue = stored;

	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];

	XCTAssertTrue(self.extension.isLoaded);
	XCTAssertEqualObjects(self.extension.data, stored);
	XCTAssertEqual(self.getAPI.lastRequestedParameter, (FxParameterId)kFxParameterId_ParameterData);
	XCTAssertEqualObjects([self.extension storedSelector:kPDataTestParamA], @"storedSelector");
}

/*! @abstract Added-to-document keeps the records of the add pass. An entry the document saved without a change, and a parameter the plug-in no longer declares, stay out. */
- (void)testAddedToDocumentKeepsWhatTheAddPassDeclares
{
	[self seedParameter:kPDataTestParamA];
	self.getAPI.storedValue = @{
		@(kPDataTestParamA): @{ kFxParameterProperty_Name: @"Older Name", kFxParameterProperty_Selector: @"olderSelector" },
		@(kPDataTestParamB): @{ kFxParameterProperty_Name: @"No Longer Declared" }
	};

	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];

	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamA)][kFxParameterProperty_Name], @"Test Parameter");
	XCTAssertEqualObjects([self.extension storedSelector:kPDataTestParamA], @"clickTestParameter");
	XCTAssertNil(self.extension.data[@(kPDataTestParamB)]);
}

/*! The value the last flush wrote, after the archive a document puts it through. */
- (NSDictionary *)savedValue
{
	NSError *error = nil;
	NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:self.setAPI.values.lastObject requiringSecureCoding:YES error:&error];
	NSDictionary *read = [NSKeyedUnarchiver unarchivedObjectOfClasses:self.extension.dataClasses fromData:archived error:&error];
	XCTAssertNotNil(read, @"%@", error);
	return read;
}

/*! Starts a second instance on a document that holds a saved value: the add pass, its flush, then the document. */
- (void)reopenWithSavedValue:(NSDictionary *)saved declaring:(NSArray<NSNumber *> *)parameterIDs
{
	self.extension = [FxGripParameterData.alloc init];
	self.effect = [FxGripPDataTestStubEffect.alloc init];
	[self.extension extLoadWithEffect:(id)self.effect];
	for (NSNumber *parameterID in parameterIDs) {
		[self seedParameter:parameterID.unsignedIntValue];
	}
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	self.getAPI.storedValue = saved;
	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName, self.effect, nil)];
}

/*! @abstract The flags, menu, custom entry, and parameter that changed while the instance ran are back after the document reopens, and once more after a second reopen. */
- (void)testChangesMadeWhileRunningAreBackAfterAReopen
{
	[self seedParameter:kPDataTestParamA];
	[self attachToLiveParameter];
	[self.extension extAPIParameterSetFlags:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetFlagsName, self.effect,
		FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{ kFxParameterProperty_Flags: @(kFxParameterFlag_NO_DEBUG) }))];
	[self.extension extAPIParameterSetMenu:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetMenuName, self.effect,
		FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{ kFxParameterProperty_MenuItems: @[@"One", @"Two"] }))];
	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self seedParameter:kPDataTestParamB];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	for (NSUInteger reopen = 0; reopen < 2; reopen++) {
		[self reopenWithSavedValue:self.savedValue declaring:@[@(kPDataTestParamA)]];

		XCTAssertEqual([self.extension storedFlags:kPDataTestParamA], (FxParameterFlags)kFxParameterFlag_NO_DEBUG);
		XCTAssertEqualObjects([self.extension storedMenus:kPDataTestParamA], (@[@"One", @"Two"]));
		XCTAssertEqualObjects([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA], @"value");
		XCTAssertEqualObjects([self.extension storedSelector:kPDataTestParamA], @"clickTestParameter");
		XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamB)][kFxParameterProperty_Name], @"Test Parameter");

		[self.extension setObject:@(reopen) forKey:@"reopen" toParameter:kPDataTestParamA];
		[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	}
}

/*! Changes the menu of a parameter while the instance runs. */
- (void)changeMenu:(NSArray *)items defaultIndex:(NSUInteger)defaultIndex
{
	[self.extension extAPIParameterSetMenu:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetMenuName, self.effect,
		FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{ kFxParameterProperty_MenuItems: items,
															  kFxParameterProperty_Default: @(defaultIndex) }))];
}

/*! Runs the work queued on the main queue so far. */
- (void)drainMainQueue
{
	XCTestExpectation *drained = [self expectationWithDescription:@"main queue"];
	dispatch_async(dispatch_get_main_queue(), ^{
		[drained fulfill];
	});
	[self waitForExpectations:@[drained] timeout:10];
}

/*! @abstract The host shows the declared menu when a document opens and takes a new one only after the callback (Q-FCP-017). It receives the changed menu inside an action, once, and no other. */
- (void)testAChangedMenuGoesBackToTheHostAfterAReopen
{
	[self seedParameter:kPDataTestParamA];
	[self seedParameter:kPDataTestParamB];
	[self attachToLiveParameter];
	[self changeMenu:@[@"One", @"Two"] defaultIndex:1];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self reopenWithSavedValue:self.savedValue declaring:@[@(kPDataTestParamA), @(kPDataTestParamB)]];

	XCTAssertNil(self.effect.apiManager.dynamicParamAPIv3_Raw.menus, @"nothing is written inside the callback");
	[self drainMainQueue];
	XCTAssertEqualObjects(self.effect.apiManager.dynamicParamAPIv3_Raw.menus,
						  (@[@{ @"id": @(kPDataTestParamA), @"entries": @[@"One", @"Two"], @"default": @1, @"action": @1 }]));
	XCTAssertEqual(self.effect.apiManager.customParameterActionAPIv4.openActions, (NSInteger)0);
	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName, self.effect, nil)];
	[self drainMainQueue];
	XCTAssertEqual(self.effect.apiManager.dynamicParamAPIv3_Raw.menus.count, (NSUInteger)1);
}

/*! @abstract A menu the plug-in builds on every open is forgotten, and other changes of the parameter stay. */
- (void)testAForgottenMenuChangeDoesNotComeBack
{
	[self seedParameter:kPDataTestParamA];
	[self attachToLiveParameter];
	NSArray *declared = [self.extension storedMenus:kPDataTestParamA];
	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self changeMenu:@[@"One", @"Two"] defaultIndex:1];
	[self.extension forgetMenuChangeOfParameter:kPDataTestParamA];
	[self.extension forgetMenuChangeOfParameter:kPDataTestParamB];
	XCTAssertEqualObjects([self.extension storedMenus:kPDataTestParamA], (@[@"One", @"Two"]));
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self reopenWithSavedValue:self.savedValue declaring:@[@(kPDataTestParamA)]];

	XCTAssertEqualObjects([self.extension storedMenus:kPDataTestParamA], declared);
	XCTAssertEqualObjects([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA], @"value");
	[self drainMainQueue];
	XCTAssertNil(self.effect.apiManager.dynamicParamAPIv3_Raw.menus);
}

/*! @abstract The record of a parameter added while the instance ran is dropped when the host no longer has the parameter. */
- (void)testARuntimeParameterTheHostDroppedHasNoRecord
{
	[self seedParameter:kPDataTestParamA];
	self.getAPI.missingParameters = [NSSet setWithObject:@(kPDataTestParamB)];
	self.getAPI.storedValue = @{ @(kPDataTestParamB): @{ kFxParameterProperty_Name: @"Runtime", kExtParameterData_AddedAtRuntime: @YES } };

	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName, self.effect, nil)];

	XCTAssertNotNil(self.extension.data[@(kPDataTestParamA)]);
	XCTAssertNil(self.extension.data[@(kPDataTestParamB)]);
}

/*! @abstract Opening a document writes nothing after the add pass, although its changes join the records. */
- (void)testOpeningADocumentWritesNothing
{
	[self reopenWithSavedValue:@{ @(kPDataTestParamA): @{ @"custom": @"value", kExtParameterData_ChangedKeys: @[@"custom"] } }
					 declaring:@[@(kPDataTestParamA)]];

	XCTAssertEqualObjects([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA], @"value");
	XCTAssertFalse(self.extension.isCacheDirty);
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
	XCTAssertEqual(self.setAPI.values.count, (NSUInteger)1, @"only the add pass wrote");
}

/*! @abstract A change made before a later added-to-document pass stays, and that pass brings back the rest. */
- (void)testAChangeInThisSessionOutlivesALaterDocumentPass
{
	NSDictionary *saved = @{ @(kPDataTestParamA): @{ @"first": @"saved", @"second": @"saved", kExtParameterData_ChangedKeys: @[@"first", @"second"] } };
	[self seedParameter:kPDataTestParamA];
	[self.extension setObject:@"new" forKey:@"first" toParameter:kPDataTestParamA];
	self.getAPI.storedValue = saved;

	for (NSUInteger pass = 0; pass < 2; pass++) {
		[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName, self.effect, nil)];
	}

	XCTAssertEqualObjects([self.extension objectForKey:@"first" fromParameter:kPDataTestParamA], @"new");
	XCTAssertEqualObjects([self.extension objectForKey:@"second" fromParameter:kPDataTestParamA], @"saved");
}

/*! @abstract A list of changes that is damaged, or names an entry the document could not hold, changes nothing. */
- (void)testADamagedListOfChangesIsIgnored
{
	[self reopenWithSavedValue:@{ @(kPDataTestParamA): @{ kFxParameterProperty_Name: @"Saved", kExtParameterData_ChangedKeys: @"name" },
								  @(kPDataTestParamB): @{ kExtParameterData_ChangedKeys: @[kFxParameterProperty_Name, @7] } }
					 declaring:@[@(kPDataTestParamA), @(kPDataTestParamB)]];

	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamA)][kFxParameterProperty_Name], @"Test Parameter");
	XCTAssertEqualObjects(self.extension.data[@(kPDataTestParamB)][kFxParameterProperty_Name], @"Test Parameter");
}

/*! @abstract A write that repeats the declared flags or menu counts as no change, so a newer plug-in's declaration wins later. */
- (void)testAWriteOfTheDeclaredValuesIsNoChange
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extAPIParameterSetFlags:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterSetFlagsName, self.effect,
		FxGripPDataTestParameterUserInfo(kPDataTestParamA, @{ kFxParameterProperty_Flags: @(kFxParameterFlag_DISABLED | kFxParameterFlag_SAVING) }))];

	XCTAssertNil([self.extension objectForKey:kExtParameterData_ChangedKeys fromParameter:kPDataTestParamA]);
}

/*! @abstract Only a parameter the configuration does not declare counts as added while the instance ran, so an add pass that comes late marks none. */
- (void)testADeclaredParameterAddedLateIsNotMarkedAsARuntimeParameter
{
	self.effect.configuration = @{ @(kPDataTestParamA): @{ kFxParameterProperty_Id: @(kPDataTestParamA) } };
	[self.effect.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:self.effect];

	[self seedParameter:kPDataTestParamA];
	[self seedParameter:kPDataTestParamB];

	XCTAssertNil([self.extension objectForKey:kExtParameterData_AddedAtRuntime fromParameter:kPDataTestParamA]);
	XCTAssertEqualObjects([self.extension objectForKey:kExtParameterData_AddedAtRuntime fromParameter:kPDataTestParamB], @YES);
}

/*! @abstract Added-to-document leaves the cache unloaded when the document holds nothing, after one host read. */
- (void)testAddedToDocumentLeavesTheCacheUnloadedWhenTheDocumentHoldsNothing
{
	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];

	XCTAssertFalse(self.extension.isLoaded);
	XCTAssertEqual(self.getAPI.requestCount, (NSUInteger)1);
}

/*! @abstract A document's records arrive as immutable dictionaries, and the store still takes later changes. */
- (void)testRecordsReadFromTheDocumentTakeLaterChanges
{
	self.getAPI.storedValue = @{ @(kPDataTestParamA): @{ kFxParameterProperty_Name: @"Stored" } };

	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];
	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self seedParameter:kPDataTestParamB];

	XCTAssertEqualObjects([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA], @"value");
	XCTAssertEqual(self.extension.data.count, (NSUInteger)2);
}

/*! @abstract A document value that is no dictionary leaves the store unloaded, and an entry that is no record is skipped. */
- (void)testAValueThatHoldsNoRecordsIsNotAdopted
{
	self.getAPI.storedValue = @"not a store";
	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];
	XCTAssertFalse(self.extension.isLoaded);

	self.getAPI.storedValue = @{ @(kPDataTestParamA): @"not a record", @"text": @{}, @(kPDataTestParamB): @{} };
	[self.extension extAddedToDocument:FxGripPDataTestNotification(FxGripTileableEffectAddedToDocumentName,
															   self.effect, nil)];
	XCTAssertEqualObjects(self.extension.data, @{ @(kPDataTestParamB): @{} });
}

/*! @abstract A flush leaves out the entries the document cannot give back, so the rest of the store survives an archive. */
- (void)testAFlushWritesOnlyEntriesTheDocumentGivesBack
{
	[self seedParameter:kPDataTestParamA];
	[self.extension setObject:@[@"One", @"Two"] forKey:kFxParameterProperty_MenuItems toParameter:kPDataTestParamA];
	[self.extension setObject:NSObject.new forKey:@"object" toParameter:kPDataTestParamA];
	[self.extension setObject:@[@"One", NSObject.new] forKey:@"mixed" toParameter:kPDataTestParamA];
	[self.extension setObject:[NSAttributedString.alloc initWithString:@"text"] forKey:kFxParameterProperty_Default toParameter:kPDataTestParamA];

	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	NSError *error = nil;
	NSData *archived = [NSKeyedArchiver archivedDataWithRootObject:self.setAPI.values.lastObject requiringSecureCoding:YES error:&error];
	XCTAssertNotNil(archived, @"%@", error);
	NSDictionary *read = [NSKeyedUnarchiver unarchivedObjectOfClasses:self.extension.dataClasses fromData:archived error:&error];
	NSDictionary *record = read[@(kPDataTestParamA)];
	XCTAssertEqualObjects(record[kFxParameterProperty_Name], @"Test Parameter", @"%@", error);
	XCTAssertEqualObjects(record[kFxParameterProperty_MenuItems], (@[@"One", @"Two"]));
	XCTAssertNil(record[@"object"]);
	XCTAssertNil(record[@"mixed"]);
	XCTAssertNil(record[kFxParameterProperty_Default]);
	XCTAssertNotNil([self.extension objectForKey:@"object" fromParameter:kPDataTestParamA]);
}

#pragma mark Direct Record Access

/*! @abstract setObject:forKey:toParameter: and objectForKey:fromParameter: round-trip a value on a seeded record and mark the cache dirty. */
- (void)testSetObjectAndObjectForKeyRoundTripOnASeededRecord
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];

	XCTAssertEqualObjects([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA], @"value");
	XCTAssertTrue(self.extension.isCacheDirty);
}

/*! @abstract Writing the same value for a key leaves the cache clean and schedules no write. */
- (void)testSetObjectWithTheSameValueLeavesTheCacheClean
{
	[self seedParameter:kPDataTestParamA];
	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamA];

	XCTAssertFalse(self.extension.isCacheDirty, @"an unchanged entry does not schedule a write");
}

/*! @abstract objectForKey:fromParameter: returns nil for an unknown parameter or an absent key. */
- (void)testObjectForKeyReturnsNilForAnUnknownParameter
{
	[self seedParameter:kPDataTestParamA];

	XCTAssertNil([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamB]);
	XCTAssertNil([self.extension objectForKey:@"missing" fromParameter:kPDataTestParamA]);
}

/*!
	setObject:forKey:toParameter: writes through the record dictionary, so a parameter that
	was never announced has nowhere to store the entry. The write is dropped, no record
	appears, and the cache stays clean.
*/
/*! @abstract setObject:forKey:toParameter: for a parameter with no record stores nothing and leaves the cache clean. */
- (void)testSetObjectForAParameterWithNoRecordStoresNothing
{
	[self seedParameter:kPDataTestParamA];
	[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];

	[self.extension setObject:@"value" forKey:@"custom" toParameter:kPDataTestParamB];

	XCTAssertNil([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamB]);
	XCTAssertNil(self.extension.data[@(kPDataTestParamB)]);
	XCTAssertFalse(self.extension.isCacheDirty);
}

#pragma mark Threads

/*! @abstract Threads read the records while others add, change, and persist them. */
- (void)testRecordsReadWhileOthersChange
{
	NSObject *writer = NSObject.new;
	[self seedParameter:kPDataTestParamA];
	dispatch_apply(2000, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t index) {
		FxParameterId parameterID = (FxParameterId)(1000 + index % 40);
		if (index % 5 == 0) {
			[self.extension extAPIParameterAdd:FxGripPDataTestNotification(FxGripNotifyAPI_ParameterAddName, self.effect,
																		   FxGripPDataTestAddUserInfo(parameterID))];
		} else if (index % 5 == 1) {
			[self.extension setObject:@(index) forKey:@"custom" toParameter:kPDataTestParamA];
		} else if (index % 5 == 2) {
			// The stub host records the writes in an array of its own, so one thread flushes at a time.
			@synchronized (writer) {
				[self.extension extFlush:FxGripPDataTestNotification(FxGripTileableEffectFlushName, self.effect, nil)];
			}
		} else {
			[self.extension objectForKey:@"custom" fromParameter:parameterID];
			[self.extension storedFlags:kPDataTestParamA];
			XCTAssertTrue(self.extension.isLoaded);
		}
	});

	XCTAssertNotNil(self.extension.data[@(kPDataTestParamA)]);
	XCTAssertNotNil([self.extension objectForKey:@"custom" fromParameter:kPDataTestParamA]);
}

#pragma mark Effect Category

/*! @abstract FxGripTileableEffect exposes the parameterData accessor and its new-extension factory. */
- (void)testTheEffectCategoryBuildsAParameterDataExtension
{
	XCTAssertTrue([FxGripTileableEffect instancesRespondToSelector:@selector(parameterData)]);
	XCTAssertTrue([FxGripTileableEffect instancesRespondToSelector:@selector(newParameterDataExtension)]);
}

@end
