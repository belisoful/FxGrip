/*!
	@file       FxGripTileableEffect.m
	@copyright  Copyright © 2020-2023 Apple, Inc. All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripTileableEffect
	@abstract   Implements the FxPlug tileable-effect base class and its render, parameter, and notification behavior.
	@discussion Introduced in FxGrip 0.1.0. The implementation wires the effect's setup, properties,
	            parameter creation, and render callbacks to the priority notification center so
	            extensions participate at each stage. It encodes render state through an
	            NSKeyedArchiver with an optional compression envelope and decodes it on the render
	            side. It synthesizes per-button click selectors at runtime and dispatches them
	            through parameterClicked:, and it builds parameter objects from configuration
	            records.
*/

#import "FxGripTileableEffect.h"
#import "NSCoder+FxPlug.h"
#import "FxGripAPIAccessing.h"
#import "FxGripTileableEffect+Notifications.h"
#import "FxGripTileableEffect+Extensions.h"
#import "FxGripTileableEffect+Parameters.h"
#import "FxGripTileableEffect+PluginProperties.h"
#import "FxGripTileableEffect+Versioning.h"
#import "FxGripAPINotifications.h"
#import <BEFoundation/NSString+BExtension.h>
#import "FxGripAPIAccessing.h"
#import "NSDictionary+FxGripTileableEffect.h"
#import <BEFoundation/BEMutable.h>
#import <BEFoundation/NSNotification+MutableUserInfo.h>
#import "FxGripParameterData.h"
#import "FxGripCustomExtension.h"
#import "FxGripDictionary.h"

#import "FxGripPluginInfo.h"
#import "FxGripInstanceTracker.h"
#import "FxGripParameterUtility.h"
#import "FxGripMetaManager.h"
#import "FxGripMeta.h"
#import "FxGripDebugMenu.h"
#import "FxGripAboutMenu.h"
#import "FxGripI18N.h"
#import "FxGripRegression.h"
#import "FxGripWorkflowRelay.h"
#import "FxGripGoogleAnalytics.h"
#import "FxGripLicensing.h"
#import "FxGripAnalysis.h"
#import "FxGripTileableGenerator.h"
#import "FxGripImageRefParameter.h"
#import "FxGripMTLDeviceCache.h"
#import "FxGripRect.h"
#import "FxTileImage+FxGrip.h"
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import <os/lock.h>
#import "FxGrip_ARC.h"
#import <FxPlug/FxOnScreenControl.h>
#import <objc/runtime.h>
#import <objc/message.h>


/*! The value display of FxGripTileableEffect+CustomUI.m. */
@interface FxGripTileableEffect (CustomValueDisplay)
- (void)fxg_showCustomValue:(nullable NSObject<NSSecureCoding, NSCopying> *)value ofParameter:(FxParameterId)parameterID;
@end

/*! The class lookup of FxGripTileableEffect+Parameters.m, by a record's type number or name. */
@interface FxGripTileableEffect (ParameterClassLookup)
- (nullable Class)fxg_parameterClassForType:(nullable id)type;
@end


/*!
	@abstract	The concrete base class a FxGrip tileable effect plugin subclasses.
	@discussion	Introduced in FxGrip 0.1.0. The class implements the FxPlug FxTileableEffect
				callbacks and routes each stage through the priority notification center so
				extensions participate. It builds parameters from the plugin configuration,
				encodes render state through an NSKeyedArchiver with optional compression, and
				decodes it on the render side. The class synthesizes per-button click selectors
				at runtime and dispatches them through parameterClicked:.
*/
@implementation FxGripTileableEffect
{
	NSMutableDictionary<NSNumber*, id<FxGripParameter>> *__parameters;
	NSDictionary<NSNumber*, NSDictionary*> *__configParameters;
	NSArray<NSNumber*> *__configParameterOrder;	// creation order; drives host add order
	NSMutableDictionary<NSNumber*, NSDictionary*> *__addedRecords;	// records an API adds outside the configuration
	NSString *_ownExtensionKey;	// the key of an effect that is an extension of itself
	BOOL _instancePrepared;	// parameters added, or joined a document, or prepared as a duplicate
	BOOL _loadedParameters;	// the parameter objects came from the configuration, not the host's add pass
	id _notifierObservers[7];
	os_unfair_lock _imageLock;
	CGSize _imageSize;
	double _imagePixelAspect;
}

//effect properties
@synthesize addedParameters = _addedParameters;
@synthesize finishedProperties = _finishedProperties;
@synthesize needsFullBuffer = _needsFullBuffer;
@synthesize variesWhenParamsAreStatic = _variesWhenParamsAreStatic;
@synthesize changesOutputSize = _changesOutputSize;
@synthesize mayRemapTime = _mayRemapTime;
@synthesize usesNonmatchingTextureLayout = _usesNonmatchingTextureLayout;
@synthesize drawsInScreenSpace = _drawsInScreenSpace;
@synthesize desiredProcessingColorInfo = _desiredProcessingColorInfo;
@synthesize pixelTransformSupport = _pixelTransformSupport;
@synthesize pluginStateCompression = _pluginStateCompression;
@synthesize pluginStateCompressionThreshold = _pluginStateCompressionThreshold;

@synthesize extensions = _extensions;
@synthesize parameters = _parameters;
//
@synthesize defaultFontName = _defaultFontName;

//---------------------------------------------------------
// initWithAPIManager:
//
// This method is called when a plug-in is first loaded, and
// is a good point to conduct any checks for anti-piracy or
// system compatibility. Returning NULL means that a plug-in
// chooses not to be accessible for some reason.
//	@required
//---------------------------------------------------------

/*!
	@abstract	The registration record for an effect instance; an empty dictionary when none is found.
	@param		pluginUUID	The plugin UUID the host vends, or nil when the host vends none.
	@return		The registration record the lookup selects.
	@discussion	The host vends the plugin UUID through an undocumented member of its API manager, so
				the lookup falls back to the effect's class name when the UUID is missing or matches
				no record:

	- A record's `uuid` matches pluginUUID → that record.
	- Exactly one record's `className` names the effect's class → that record, with a logged warning.
	- Otherwise → an empty dictionary, with a logged error when the bundle registers any plugin.

	An empty record leaves the effect without its registered parameters and properties. When
	pluginUUID is nil, the initializer adopts the fallback record's UUID. */
+ (NSDictionary *)fxg_registrationForPluginUUID:(nullable NSString *)pluginUUID
{
	if (pluginUUID != nil) {
		NSDictionary *registration = [FxGripPluginInfo pluginPropertiesByUUID:pluginUUID];
		if (registration.count) {
			return registration;
		}
	}
	NSArray *plugIns = FxGripPluginInfo.plugIns;
	if (plugIns.count == 0) {
		return @{};
	}

	NSString *className = NSStringFromClass(self);
	NSDictionary *classMatch = nil;
	NSUInteger classMatches = 0;
	for (NSDictionary *registration in plugIns) {
		if (![registration isKindOfClass:NSDictionary.class]) {
			continue;
		}
		NSString *registeredClass = registration[kProPlugPlugIn_ClassNameProperty];
		if ([registeredClass isKindOfClass:NSString.class] && [registeredClass caseInsensitiveCompare:className] == NSOrderedSame) {
			classMatch = registration;
			classMatches++;
		}
	}

	if (classMatches == 1) {
		NSLog(@"%s Warning: no registration matches plugin UUID %@; using the registration for class %@.", __func__, pluginUUID, className);
		return classMatch;
	}
	NSLog(@"%s Error: no registration matches plugin UUID %@, and %lu registrations name class %@. The plugin's registered parameters and properties are unavailable.",
		  __func__, pluginUUID, (unsigned long)classMatches, className);
	return @{};
}

/*! @abstract Constructs an effect with no host, which is what a bare `init` means here. */
- (nonnull instancetype)init
{
	return [self initWithAPIManager:nil];
}

/*!
	@method		initWithAPIManager:
	@abstract	Creates the effect, reads its plugin identity and properties, and installs the framework observers.
	@param		apiManager	The host API accessor the FxPlug host supplies.
	@return		The initialized effect, or nil when the plugin declines to load.
	@discussion	Introduced in FxGrip 0.1.0. The initializer wraps the host API accessor, reads the
				plugin UUID, session ID, and registration properties, and sets the default FxPlug
				property values. When the host vends no plugin UUID, or a UUID no registration
				matches, the registration whose class name names the effect's class is used if it is
				the only one; otherwise the effect has no registration and the miss is logged. It
				registers block-based observers for the parameter add, load, flush, policy, group,
				and remove notifications, then installs the extensions and posts the init
				notification. The observer blocks capture self weakly so the
				notification center does not keep the effect alive. */

- (nullable instancetype)initWithAPIManager:(id<PROAPIAccessing>)apiManager;
{
    self = [super init];
    if (self != nil)
    {
		__typeToClassMap = NSMutableDictionary.new;
		
		_apiManager = [[FxGripAPIAccessing alloc] initWithAPIManager:apiManager effect:self];
		_pluginUUID = _apiManager.pluginUUID;
		_sessionID = _apiManager.sessionID;
		
		_pluginProperties = [self.class fxg_registrationForPluginUUID:_pluginUUID];
		if (_pluginUUID == nil && [_pluginProperties[kProPlugPlugIn_UuidProperty] isKindOfClass:NSString.class]) {
			_pluginUUID = [_pluginProperties[kProPlugPlugIn_UuidProperty] copy];
		}
		_pluginDisplayName = _pluginProperties[kProPlugPlugIn_DisplayNameProperty];
		_pluginGroupUUID = _pluginProperties[kProPlugPlugIn_GroupUUIDProperty];
		_pluginInfoString = _pluginProperties[kProPlugPlugIn_InfoStringProperty];
		
		_defaultFontName = self.pluginProperties.pluginDefaultFontName;
		if (!_defaultFontName) {
			_defaultFontName = kFxParameterType_FontNameDefault;
		}
		_extKey = FxGripTileableEffectExtKey;
		_finishedProperties = NO;
		
		// Default Property Values
		_needsFullBuffer = NO;
		_variesWhenParamsAreStatic = NO;
		_changesOutputSize = YES;
		_mayRemapTime = YES;
		_appendsImageParameterRequests = YES;
		_usesNonmatchingTextureLayout = NO;
		_drawsInScreenSpace = NO;
		_desiredProcessingColorInfo = kFxImageColorInfo_RGB_LINEAR;
		_pixelTransformSupport = kFxPixelTransform_ScaleTranslate;
		_pluginStateCompression = FxGripCompressionNone;
		_pluginStateCompressionThreshold = FxGripCompressionEnvelopeThresholdDefault;
		
		_addedParameters = NO;
		_finishedSetup = NO;
		_addedToDocument = NO;
		
		__configParameters = NSMutableDictionary.new;
		__parameters = NSMutableDictionary.new;
		__addedRecords = NSMutableDictionary.new;
		_parameters = nil;
		
		// Parameter Capture
		// We don't use normal object selector for observer because subclasses
		//	 should have full management over that.
		// Thus we use a block to notify the method indirectly.
		//
		// The blocks capture self weakly: the center retains the block, so a strong
		// capture would keep the effect alive for the process lifetime and dealloc
		// (which removes these observers) could never run. A nil weakSelf after
		// teardown makes each block a no-op.
		__weak typeof(self) weakSelf = self;

		_notifierObservers[0] = [self.notifier addObserverForName:FxGripNotifyAPI_ParameterAddPreName object:self priority:-18 queue:nil usingBlock:^(NSNotification *note) {
			// Add initial parameter configuration information
			// like gradient sample size and type
			[weakSelf notifyParameterAddPre:note];
		}];
		_notifierObservers[1] = [self.notifier addObserverForName:FxGripNotifyAPI_ParameterAddName object:self priority:-18 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyParameterAdd:note];
		}];

		_notifierObservers[2] = [self.notifier addObserverForName:FxGripTileableEffectAddedToDocumentName object:self priority:-17 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyParameterLoad:note];
		}];
		_notifierObservers[3] = [self.notifier addObserverForName:FxGripTileableEffectFlushName object:self priority:-14 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyParametersFlush:note];
		}];
		_notifierObservers[5] = [self.notifier addObserverForName:FxGripTileableEffectParameterPolicyName object:self priority:-18 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyParameterPolicy:note];
		}];
		_notifierObservers[6] = [self.notifier addObserverForName:FxGripTileableEffectAddGroupParametersName object:self priority:-18 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyAddGroupParameters:note];
		}];
		_notifierObservers[4] = [self.notifier addObserverForName:FxGripNotifyAPI_ParameterRemoveName object:self priority:-18 queue:nil usingBlock:^(NSNotification *note) {
			[weakSelf notifyParameterRemove:note];
		}];
		
		//Initialize extensions
		[self loadTypeToClassMap];
		NSMutableDictionary<NSString*, id<FxGripExtension>> *extensions = [([self initializeExtensions] ?: @{}) mutableCopy];
		for (NSString *key in [extensions allKeysForObject:(id)self]) {
			// An effect that is its own extension does not hold itself.
			_ownExtensionKey = [key copy];
			[extensions removeObjectForKey:key];
		}
		_extensions = [extensions copy];
		[self.notifier postNotificationName:FxGripTileableEffectInitName object:self userInfo:@{FxGripTileableEffectInitAPIManagerKey:_apiManager}];
    }
    return self;
}

- (void)dealloc
{
	// Teardown does NOT post RemovedFromDocument/Unload here: the notification retains
	// its object, and an autoreleased notification carrying a mid-dealloc self is a
	// resurrection over-release when the pool drains. The posts also matched no
	// observer — the center's object filter is weak and reads nil during dealloc.
	// Extensions that hold effect-keyed state deregister in their own dealloc instead
	// (see FxGripInstanceTracker), which is bounded by this effect's lifetime.
	_addedToDocument = NO;

	for(id<FxGripExtension> extension in _extensions.allValues) {
		[self.notifier removeObserver:extension];
	}
	
	//remove all notifications to the subclass
	for(int i = 0; i < sizeof(_notifierObservers) / sizeof(id); i++) {
		[self.notifier removeObserver:_notifierObservers[i]];
	}
	NARC_RELEASE(__parameters);
	NARC_RELEASE(_parameters);
	NARC_RELEASE(_extensions);
	NARC_RELEASE(__configParameters);
	NARC_RELEASE(__configParameterOrder);
	NARC_RELEASE(__addedRecords);
	NARC_RELEASE(__typeToClassMap);
	
	SUPER_DEALLOC();
}

- (NSDictionary<NSString*, id<FxGripExtension>> *)extensions
{
	if (_ownExtensionKey == nil) {
		return _extensions;
	}
	NSMutableDictionary<NSString*, id<FxGripExtension>> *extensions = [_extensions mutableCopy];
	extensions[_ownExtensionKey] = (id<FxGripExtension>)self;
	return extensions;
}

- (NSPriorityNotificationCenter *)notifier
{
	return [NSPriorityNotificationCenter defaultCenter];
}

- (nullable FxGripTileableEffect *)effectBase
{
	return self;
}




#pragma mark Sub-class implementation Methods

/*!
	@method		loadExtensions
	@abstract	Builds the extension list from the effect's protocol conformances and plugin properties.
	@return		A mutable array of extensions to install.
	@discussion	Introduced in FxGrip 0.1.0. The effect itself joins the list when it conforms to
				FxGripExtension. Instance tracking, parameter-data management, meta management, and
				frame analysis activate from the matching conformance or plugin property. The
				debug menu, about menu, internationalization, Google Analytics, and FxFactory
				extensions are opt-in through plugin properties. The regression extension is added
				only in a DEBUG build. */
- (nullable NSMutableArray<id<FxGripExtension>>*)loadExtensions
{
	NSMutableArray<id<FxGripExtension>> *extensions = [NSMutableArray.alloc initWithCapacity:13];
	
	// FxGripTileableEffect does implements FxGripExtensionBase but not FxGripExtension.
	// If a subclass implements it, then activate.
	if ([self conformsToProtocol:@protocol(FxGripExtension)]) {
		[extensions addObject:(id<FxGripExtension>)self];
	}
	
	if (self.isTrackingInstances) {
		id<FxGripExtension> tracker = self.newFxInstanceTracker;
		[extensions addObject:tracker];
	}

	if (self.pluginProperties.pluginManageParameterData) {
		[extensions addObject:self.newParameterDataExtension];
	}

	if (self.pluginProperties.pluginManageMeta) {
		[extensions addObject:self.newMetaExtension];
	}

	// An effect that declares FxAnalyzer conformance gets per-frame analysis storage.
	if ([self conformsToProtocol:@protocol(FxAnalyzer)]) {
		[extensions addObject:self.newAnalysisExtension];
	}

	// The following extensions are opt-in through plugin properties (default off), matching
	// the gates above. They stay inert for a plugin that does not request them.
	if (self.hasDebugMenu) {
		[extensions addObject:self.newDebugMenuExtension];
	}
	if (self.hasAboutMenu) {
		[extensions addObject:self.newAboutMenuExtension];
	}
	if (self.isInternationalized) {
		[extensions addObject:self.newI18NExtension];
	}
	if (self.isGoogleAnalyticsInstalled) {
		[extensions addObject:self.newGoogleAnalyticsExtension];
	}
	if (self.pluginProperties.pluginLicensing != nil || self.pluginProperties.pluginFxFactory) {
		// nil when the properties name a provider no loaded framework registered.
		FxGripLicensing *licensing = self.newLicensingExtension;
		if (licensing != nil) {
			[extensions addObject:licensing];
		}
	}
	if (self.isWorkflowEnabled) {
		[extensions addObject:self.newWorkflowRelay];
	}
#ifdef DEBUG
	if (self.isRegression) {
		[extensions addObject:self.newRegressionExtension];
	}
#endif
	return extensions;
}

- (BOOL)installExtension:(nonnull id<FxGripExtension>)extension
{
	if (_addedParameters) {
		NSLog(@"%s Error: %@ must load before the effect adds its parameters.", __func__, extension.class);
		return NO;
	}
	const NSInteger index = (NSInteger)[self extensionsForClass:extension.class].count;
	if (![extension extLoadWithEffect:self index:index]) {
		return NO;
	}
	NSMutableDictionary<NSString*, id<FxGripExtension>> *extensions = [_extensions mutableCopy] ?: NSMutableDictionary.new;
	extensions[extension.extKey] = extension;
	NARC_RELEASE(_extensions);
	_extensions = extensions;
	if ([extension respondsToSelector:@selector(extInit:)]) {
		[extension extInit:[NSNotification notificationWithName:FxGripTileableEffectInitName
														 object:self
													   userInfo:@{FxGripTileableEffectInitAPIManagerKey:_apiManager}]];
	}
	return YES;
}

/*!
	@method		parametersConfiguration
	@abstract	Returns the parameter configuration records from the plugin's registration properties.
	@return		A mutable array of parameter configuration dictionaries, empty when none are declared.
	@discussion	Introduced in FxGrip 0.1.0. The base implementation returns the declared plugin
				parameters, so a plugin defines its parameters in the registration record. */
- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	NSArray<NSDictionary *> *declared = self.pluginProperties.pluginParameters;
	if (declared != nil) {
		return [declared mutableCopy];
	}
	return NSMutableArray.new;
}



/*!
	@method		addParametersWithGroupID:error:
	@abstract	Creates the configured parameters whose parent matches the group.
	@param		groupID	The parameter group whose child parameters are created.
	@param		error	Unused by the base implementation.
	@return		YES when every parameter in the group is created; NO when the configuration is missing.
	@discussion	Introduced in FxGrip 0.1.0. The method walks the configuration records in creation
				order, skips records whose parent is not the group and records already created, and
				delegates creation to the parameter class registered for each record's type. A record
				whose type has no class creates no parameter, and is logged once. */
- (BOOL)addParametersWithGroupID:(FxParameterId)groupID error:(NSError*_Nonnull*_Nullable)error
{
	BOOL success = YES;

	NSArray<NSNumber*> *order = nil;
	NSDictionary<NSNumber*, NSDictionary*> *configuration = [self fxg_configurationWithOrder:&order];
	if (!configuration) {
		return NO;
	}
	
	for (NSNumber *pidKey in order) {
		NSDictionary *parameter = configuration[pidKey];
		FxParameterId pid = parameter.parameterID;
		FxParameterType ptype = parameter.parameterType;
		if (parameter.parameterParentID != groupID || self.parameters[@(pid)]) {
			continue;
		}
		Class cls = [self parameterClassWithType:ptype];
		if (cls == nil) {
			[FxGripParameterUtility logOnce:[NSString stringWithFormat:@"parameter %u \"%@\" has the type \"%@\", which has no parameter class. The parameter is not created.",
											 pid, parameter.parameterName, parameter[kFxParameterProperty_Type]]];
		}
		if (![cls addParameter:parameter toEffect:self]) {
			success = NO;
			if (cls != nil) {
				[FxGripParameterUtility logOnce:[NSString stringWithFormat:@"parameter %u \"%@\" was refused. The effect has no such parameter.",
												 pid, parameter.parameterName]];
			}
		}
	}
	
	return success;
}


#pragma mark Effect Properties

- (void)setNeedsFullBuffer:(BOOL)needsFullBuffer
{
	if (!_finishedProperties) {
		_needsFullBuffer = needsFullBuffer;
	}
}

- (void)setVariesWhenParamsAreStatic:(BOOL)variesWhenParamsAreStatic
{
	if (!_finishedProperties) {
		_variesWhenParamsAreStatic = variesWhenParamsAreStatic;
	}
}


- (void)setChangesOutputSize:(BOOL)changesOutputSize
{
	if (!_finishedProperties) {
		_changesOutputSize = changesOutputSize;
	}
}

- (void)setDesiredProcessingColorInfo:(FxImageColorInfo)desiredProcessingColorInfo
{
	if (!_finishedProperties) {
		_desiredProcessingColorInfo = desiredProcessingColorInfo;
	}
}

-(void)setMayRemapTime:(BOOL)mayRemapTime
{
	if (!_finishedProperties) {
		_mayRemapTime = mayRemapTime;
	}
}

-(void)setUsesNonmatchingTextureLayout:(BOOL)usesNonmatchingTextureLayout
{
	if (!_finishedProperties) {
		_usesNonmatchingTextureLayout = usesNonmatchingTextureLayout;
	}
}

-(void)setDrawsInScreenSpace:(BOOL)drawsInScreenSpace
{
	if (!_finishedProperties) {
		_drawsInScreenSpace = drawsInScreenSpace;
	}
}

-(void)setPixelTransformSupport:(FxPixelTransformSupport)pixelTransformSupport
{
	if (!_finishedProperties) {
		_pixelTransformSupport = pixelTransformSupport;
	}
}

#pragma mark FxTileableEffect Implementation

//---------------------------------------------------------
// properties
//
// This method should return an NSDictionary defining the
// properties of the effect.
//	@required
//---------------------------------------------------------

/*!
	@method		properties:error:
	@abstract	Builds the effect's FxPlug property dictionary and posts it for extension processing.
	@param		properties	On entry, any host-supplied properties. On return, the effect's property dictionary.
	@param		error		On failure, the error returned by a notification observer.
	@return		NO when the properties pointer is nil; YES otherwise.
	@discussion	Introduced in FxGrip 0.1.0. The method merges the Info.plist effect properties and
				the incoming properties, marks finishedProperties YES to lock further changes, and
				writes each FxPlug property key from the effect's current setting. It posts the
				properties notification so extensions revise the dictionary, then returns an
				immutable copy. */
- (BOOL)properties:(NSDictionary * _Nonnull *)properties
             error:(NSError * _Nullable *)error
{
	if (properties == nil) {
		//No reference for properties
		if (error != nil) {
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_InvalidParameter
									 userInfo:@{ NSLocalizedFailureReasonErrorKey :
													 @"properties pointer is nil" }];
		}
		return NO;
	}
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	
	NSUInteger initCount = 10;
	NSDictionary *effectProperties = nil;
	
	if (*properties) {
		NSUInteger count = [*properties count];
		if (initCount < count) {
			initCount = count;
		}
	}
	if (self.isEffectPropertiesInInfo) {
		effectProperties = self.pluginProperties.pluginEffectProperties;
		if (effectProperties) {
			NSUInteger count = [effectProperties count];
			if (initCount < count) {
				initCount = count;
			}
		}
	}
	
	NSMutableDictionary *props = NARC_AUTORELEASE([NSMutableDictionary.alloc initWithCapacity:initCount]);
	
	if (effectProperties) {
		// If the effect properties are in the Info.plist
		[props addEntriesFromDictionary:effectProperties];
		effectProperties = nil;
	}
	
	if (*properties) {
		// If there are existing properties
		[props addEntriesFromDictionary:*properties];
	}
	
	// Stop any changes from being made to the properties
	_finishedProperties = YES;
	
	NSNumber *value = [props objectForKey:kFxPropertyKey_NeedsFullBuffer];
	if (value != nil) {
		_needsFullBuffer = [value boolValue];
	} else if (_needsFullBuffer) {// set when not: default @NO  --  aka. when YES
		[props setObject:[NSNumber numberWithBool:_needsFullBuffer] forKey:kFxPropertyKey_NeedsFullBuffer];
	}
	
	value = [props objectForKey:kFxPropertyKey_VariesWhenParamsAreStatic];
	if (value != nil) {
		_variesWhenParamsAreStatic = [value boolValue];
	} else if (_variesWhenParamsAreStatic) { // set when not: default @NO  --  aka. when YES
		[props setObject:[NSNumber numberWithBool:_variesWhenParamsAreStatic] forKey:kFxPropertyKey_VariesWhenParamsAreStatic];
	}
	
	value = [props objectForKey:kFxPropertyKey_ChangesOutputSize];
	if (value != nil) {
		_changesOutputSize = [value boolValue];
	} else if (!_changesOutputSize) {
		[props setObject:[NSNumber numberWithBool:_changesOutputSize] forKey:kFxPropertyKey_ChangesOutputSize];
	}
	
	
	value = [props objectForKey:kFxPropertyKey_MayRemapTime];
	if (value != nil) {
		_mayRemapTime = [value boolValue];
	} else if (!_mayRemapTime) {
		[props setObject:[NSNumber numberWithBool:_mayRemapTime] forKey:kFxPropertyKey_MayRemapTime];
	}
	
	value = [props objectForKey:kFxPropertyKey_UsesNonmatchingTextureLayout];
	if (value != nil) {
		_usesNonmatchingTextureLayout = [value boolValue];
	} else if (_usesNonmatchingTextureLayout) {
		[props setObject:[NSNumber numberWithBool:_usesNonmatchingTextureLayout] forKey:kFxPropertyKey_UsesNonmatchingTextureLayout];
	}
	
	value = [props objectForKey:kFxPropertyKey_DrawsInScreenSpace];
	if (value != nil) {
		_drawsInScreenSpace = [value boolValue];
	} else if (_drawsInScreenSpace) {
		[props setObject:[NSNumber numberWithBool:_drawsInScreenSpace] forKey:kFxPropertyKey_DrawsInScreenSpace];
	}
	
	value = [props objectForKey:kFxPropertyKey_DesiredProcessingColorInfo];
	if (value != nil) {
		_desiredProcessingColorInfo = [value unsignedIntValue];
	} else if (_desiredProcessingColorInfo != kFxImageColorInfo_RGB_LINEAR) {
		[props setObject:[NSNumber numberWithUnsignedLong:_desiredProcessingColorInfo] forKey:kFxPropertyKey_DesiredProcessingColorInfo];
	}
	
	value = [props objectForKey:kFxPropertyKey_PixelTransformSupport];
	if (value != nil) {
		_pixelTransformSupport = [value unsignedLongValue];
	} else {
		// Motion treats a missing key as scale only, not as the documented ScaleTranslate default, and then
		// gives the effect tiles centered on the origin. The key is always written.
		[props setObject:[NSNumber numberWithUnsignedLong:_pixelTransformSupport] forKey:kFxPropertyKey_PixelTransformSupport];
	}
	
	// Process properties by extensions
	NSMutableDictionary *userInfo = @{FxGripTileableEffectPropertiesKey: props}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectPropertiesName object:self userInfo:userInfo];
	props = userInfo.fxEffectProperties;
	
	if (![props isKindOfClass:NSMutableDictionary.class]) {
		NSLog (@"%s Error: Expecting NSMutableDictionary for Effect Properties but got %@.", __func__, props.className);
	}
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but got %@.", __func__, (*error).className);
	}
	
	//Make an immutable copy
	*properties = [props copy];
	
	return YES;
}

//---------------------------------------------------------
// addParametersWithError
//
// This method is where a plug-in defines its list of parameters.
//	@required
//---------------------------------------------------------

/*!
	@method		addParametersWithError:
	@abstract	Creates the effect's parameters from configuration and registers them with the host.
	@param		error	On failure, the error from a notification observer or parameter creation.
	@return		YES when every parameter is created and validated; NO on failure.
	@discussion	Introduced in FxGrip 0.1.0. The method posts the add-parameters notification so
				extensions add configuration records, flattens and applies target-preset defaults
				to the records, then keys them by parameter ID with a preserved creation order. It
				creates the top-level group's parameters, validates each created parameter, and
				flushes the extensions. */
- (BOOL)addParametersWithError:(NSError**)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	@synchronized (self) {
		_addingParameters = YES;
		if (_loadedParameters) {
			// Objects built from the configuration would make the add pass skip their parameters.
			_loadedParameters = NO;
			@synchronized (__parameters) {
				[__parameters removeAllObjects];
				NARC_RELEASE(_parameters);
			}
		}
	}
	[self fxg_resolveConfigurationWithError:error];

	[self addParametersWithGroupID:kFxParameterId_TopLevelGroup error:error];

	BOOL success = *error == NULL;
	for (id<FxGripParameter> p in self.parameters.allValues) {
		if ([p respondsToSelector:@selector(validate)]) {
			success = [p validate] && success;
		}
	}
	[self extensionsFlush];

	@synchronized (self) {
		_addingParameters = NO;
		_addedParameters = YES;
		_instancePrepared = YES;
	}
	[self fxg_invalidateParameters];

	return success;
}

/*! Resolves the parameter configuration of the effect and its extensions, in creation order. It calls
	no host API, so it also serves an instance the host never asks to add parameters. */
- (void)fxg_resolveConfigurationWithError:(NSError * _Nullable __autoreleasing * _Nonnull)error
{
	NSMutableArray<NSMutableDictionary*> *parameters = [self parametersConfiguration].mutableCopyRecursive;
	
	NSMutableDictionary *userInfo = @{FxGripTileableEffectParametersKey: parameters}.mutableCopy;
	void (^prepare)(NSMutableArray *) = ^(NSMutableArray *records) {
		[FxGripParameterUtility flattenDictionaryParameters:records];
		[self fxg_resolveTypeNamesOfRecords:records];
		// Runs on the flattened list so extension-added parameters participate.
		[FxGripParameterUtility applyTargetPresetDefaults:records
											pluginPresets:self.pluginProperties.pluginPresets];
	};
	__block BOOL prepared = NO;
	[self.notifier postNotificationName:FxGripTileableEffectAddParametersName object:self userInfo:userInfo postBlock:^(NSNotification * _Nonnull notification) {
		prepare(notification.userInfo.fxEffectParameters);
		prepared = YES;
	}];
	// The block runs after each observer, so an effect without extensions never reaches it.
	if (!prepared) {
		prepare(userInfo.fxEffectParameters);
	}
	
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
	}
	
	parameters = userInfo.fxEffectParameters;

	NSMutableDictionary<NSNumber*, NSDictionary*> *configParameters = NSMutableDictionary.new;
	NSMutableArray<NSNumber*> *configOrder = NSMutableArray.new;
	for (NSDictionary *parameter in parameters) {
		NSNumber *pid = @(parameter.parameterID);
		[FxGripParameterUtility logProblemsOfParameter:parameter];
		if (!configParameters[pid]) {
			[configOrder addObject:pid];
		}
		configParameters[pid] = parameter;
	}
	// FxPlug gives the end of a parameter group the ID 9998, and refuses a parameter of that ID added after it.
	NSNumber *parameterData = @(kFxParameterId_ParameterData);
	if (configParameters[parameterData]) {
		[configOrder removeObject:parameterData];
		[configOrder insertObject:parameterData atIndex:0];
	}
	[self fxg_setConfiguration:configParameters order:configOrder];
}

/*! Replaces a type name that only this effect knows, such as the name of a class registered with
	registerParameterType:, by the type's number, which every reader of a record understands. */
- (void)fxg_resolveTypeNamesOfRecords:(nullable NSMutableArray<NSMutableDictionary*> *)records
{
	for (NSMutableDictionary *record in records) {
		NSString *name = record[kFxParameterProperty_Type];
		if (![name isKindOfClass:NSString.class]) {
			continue;
		}
		FxParameterType type = [self parameterTypeWithString:name];
		if (type != FxParameterType_None && type != name.parameterType) {
			record[kFxParameterProperty_Type] = @(type);
		}
	}
}

/*! The configuration records by parameter ID, with their creation order. A host thread that adds
	parameters or asks for render state can read them while another replaces both. */
- (nullable NSDictionary<NSNumber*, NSDictionary*> *)fxg_configurationWithOrder:(NSArray<NSNumber*> * _Nullable * _Nullable)order
{
	@synchronized (__parameters) {
		if (order != NULL) {
			*order = NARC_RETAIN_AUTORELEASE(__configParameterOrder ?: __configParameters.allKeys);
		}
		return NARC_RETAIN_AUTORELEASE(__configParameters);
	}
}

/*! Replaces the configuration records and their creation order together. */
- (void)fxg_setConfiguration:(NSDictionary<NSNumber*, NSDictionary*> *)configuration order:(NSArray<NSNumber*> *)order
{
	@synchronized (__parameters) {
		NARC_RELEASE(__configParameters);
		__configParameters = [configuration copy];
		NARC_RELEASE(__configParameterOrder);
		__configParameterOrder = [order copy];
	}
}

/*!
	@method		fxg_prepareDuplicatedInstance
	@abstract	Loads the parameters and the extensions' stored data of an instance the host duplicated.
	@discussion	Introduced in FxGrip 0.1.0. Motion creates the copy of a duplicated effect with
				initWithAPIManager: and properties:error: alone. It sends the copy neither
				addParametersWithError: nor pluginInstanceAddedToDocument, although the copy is in the
				document and its host parameters hold the copied values. The first callback that needs
				the parameters runs the added-to-document pass instead. No lock is held while the
				extensions read from the host; callbacks that arrive together each run the pass, and
				each finds the data loaded when it returns. Final Cut Pro asks for render state while
				pluginInstanceAddedToDocument still waits for the host, so the two do arrive together
				there, and the state request must not wait for the other callback. */
- (void)fxg_prepareDuplicatedInstance
{
	@synchronized (self) {
		if (_instancePrepared || _addingParameters) {
			return;
		}
	}
	[self.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:self];
	@synchronized (self) {
		_addedToDocument = YES;
		_instancePrepared = YES;
	}
}


//---------------------------------------------------------
// finishInitialSetup
//
// Wraps up any initialization within Motion.
// No document yet.  Called only once to finalize the initial setup
// @optional
//---------------------------------------------------------

/*!
	@method		finishInitialSetup:
	@abstract	Finalizes the effect's setup before it belongs to a document.
	@param		error	On failure, the error returned by a notification observer.
	@return		YES when setup completes without an observer error; NO otherwise.
	@discussion	Introduced in FxGrip 0.1.0. The method marks finishedSetup YES and posts the
				finish-initial-setup notification. */
- (BOOL)finishInitialSetup:(NSError * _Nullable *)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	_finishedSetup = YES;
	
	NSMutableDictionary *userInfo = @{}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectFinishInitialSetupName object:self userInfo:userInfo];
	
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
	}
	
	return *error == NULL;
}


/*!
	@method     -pluginInstanceAddedToDocument
	@abstract   Notifies your plug-in when it becomes part of user's document.
	@discussion Called when a new plug-in instance is created or a document is loaded and an
				existing instance is deserialized. When the host calls this method, the plug-in is
				a part of the document and the various API objects work as expected. The FxPlug
				protocol declares it optional.
 */
- (void) pluginInstanceAddedToDocument
{
	// FxPlug can release its reference while an extension waits for the host (FXB-035).
	CFAutorelease(CFBridgingRetain(self));
	_finishedSetup = YES;
	_addedToDocument = YES;
	NSError *error = nil;
	[self checkVersion:&error];
	
	[self.notifier postNotificationName:FxGripTileableEffectAddedToDocumentName object:self];
	@synchronized (self) {
		_instancePrepared = YES;
	}
	
	[self extensionsFlush];
}

/*!
	@method		classForCustomParameterID:
	@abstract	Returns the value class the host uses to decode a custom parameter.
	@param		parameterID	The custom parameter's ID.
	@return		The value class, or nil when the parameter is not a framework custom parameter.
	@discussion	Introduced in FxGrip 0.1.0. The instance-meta parameter decodes as
				FxGripMetaManager. */
// @optional
- (Class)classForCustomParameterID:(UInt32)parameterID
{
	if (parameterID == kFxParameterId_InstanceMeta) {
		return FxGripMetaManager.class;
	}
	return nil;
}

/*!
	@method		classesForCustomParameterID:
	@abstract	Returns the set of value classes the host uses to decode a custom parameter.
	@param		parameterID	The custom parameter's ID.
	@return		The set of value classes, or nil when the parameter declares none.
	@discussion	Introduced in FxGrip 0.1.0. The instance-meta parameter contributes
				FxGripMetaManager and its registered classes. The parameter of an installed
				custom extension contributes the extension's dataClasses. Any other custom
				parameter reads its value classes from the parameter class registered for its
				configured type. Final Cut Pro answers a read with nil when a class in the value
				is not declared here (Q-FCP-016). */
// @optional
- (NSSet<Class>*)classesForCustomParameterID:(UInt32)parameterID
{
	if (parameterID == kFxParameterId_InstanceMeta) {
		NSMutableSet<Class> *classes = [NSMutableSet setWithObject:FxGripMetaManager.class];
		[classes unionSet:FxGripMetaManager.classesForParameter.set];
		return classes.copy;
	}
	for (id<FxGripExtension> extension in self.extensions.allValues) {
		if ([extension isKindOfClass:FxGripCustomExtension.class]
			&& ((FxGripCustomExtension *)extension).parameterID == parameterID) {
			return ((FxGripCustomExtension *)extension).dataClasses;
		}
	}
	// The parameter class registered for the configured type declares its value classes.
	NSDictionary *configuration = [self configurationForParameter:parameterID];
	Class parameterClass = [self fxg_parameterClassForType:configuration[kFxParameterProperty_Type]];
	NSSet<Class> *classes = [parameterClass respondsToSelector:@selector(customValueClasses)]
		? [parameterClass customValueClasses] : nil;
	if (classes == nil && configuration[kFxParameterProperty_Default] != nil) {
		// The declared default is a property list, and Final Cut Pro reads no class that is not named.
		return FxGripDictionary.classesForParameter.set;
	}
	return classes;
}



typedef BOOL (*FxGripManagedSelectorIMP)(id, SEL, FxParameterId, CMTime, NSError **);

/*! The object that implements a parameter's managed selector, or nil when none does. The
	candidates, in order: the configuration's selector object, the parameter's factory, the
	effect, then the installed extensions. A configuration reconstructed from a document carries
	no factory, so the extension that declared the parameter is found by the extension search. */
- (nullable id)fxg_targetForManagedSelector:(SEL)selector configuration:(NSDictionary *)configuration
{
	NSMutableArray *candidates = [NSMutableArray array];
	if (configuration.parameterSelectorObject) {
		[candidates addObject:configuration.parameterSelectorObject];
	}
	if (configuration[kFxParameterProperty_Factory]) {
		[candidates addObject:configuration[kFxParameterProperty_Factory]];
	}
	[candidates addObject:self];
	[candidates addObjectsFromArray:self.extensions.allValues];
	for (id candidate in candidates) {
		if ([candidate respondsToSelector:selector]) {
			return candidate;
		}
	}
	return nil;
}

/*! Performs the managed selector a parameter's configuration declares. A "selector" with the
	manage prefix names `<selector>:atTime:error:`, which answers NO to refuse the change. A
	configuration without one, or with a selector of another form, answers YES. */
- (BOOL)fxg_performManagedSelectorForParameter:(FxParameterId)parameterID
										atTime:(CMTime)time
										 error:(NSError **)error
{
	NSDictionary *configuration = [self configurationForParameter:parameterID];
	NSString *declaredName = configuration.parameterSelector;
	if (![declaredName isKindOfClass:NSString.class] || ![declaredName hasPrefix:kFxParameterProperty_ManagePrefix]) {
		return YES;
	}
	SEL selector = NSSelectorFromString([declaredName stringByAppendingString:@":atTime:error:"]);
	id target = [self fxg_targetForManagedSelector:selector configuration:configuration];
	if (target == nil) {
		NSLog(@"%s Error: no object implements %@ for parameter %u.", __func__, NSStringFromSelector(selector), parameterID);
		return YES;
	}
	return ((FxGripManagedSelectorIMP)objc_msgSend)(target, selector, parameterID, time, error);
}

/*!
	@method		parameterChanged:atTime:error:
	@abstract	Runs the changed parameter's hooks, posts the parameter-changed notification, and flushes the extensions.
	@param		paramID	The ID of the changed parameter.
	@param		time	The time at which the change occurs.
	@param		error	On failure, the error from a parameter hook, the managed selector, a notification observer, or the flush.
	@return		YES when the change is processed without error; NO otherwise.
	@discussion	Introduced in FxGrip 0.1.0. The notification carries the parameter ID and the
				change time so extensions observe the edit. The steps run in this order, and a
				failing step returns NO without running the later steps:

	1. The parameter object's `startChangedTime:error:`.
	2. The managed selector the parameter's configuration declares, on the first of the selector
	  object, the factory, the effect, and the extensions that implements it.
	3. The parameter-changed notification.
	4. The parameter object's `endChangedTime:error:`.
	5. The extension flush. */
// optional
- (BOOL)parameterChanged:(UInt32)paramID
				 atTime:(CMTime)time
				  error:(NSError**)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	[self fxg_prepareDuplicatedInstance];
	id<FxGripParameter> parameter = self.parameters[@(paramID)];
	if ([parameter respondsToSelector:@selector(startChangedTime:error:)] && ![parameter startChangedTime:time error:error]) {
		return NO;
	}
	if (![self fxg_performManagedSelectorForParameter:paramID atTime:time error:error]) {
		return NO;
	}

	NSMutableDictionary *userInfo = @{}.mutableCopy;
	userInfo[FxGripTileableEffectParameterChangedIDKey] = @(paramID);
	NSDictionary *timeDict = (__bridge_transfer NSDictionary *)CMTimeCopyAsDictionary(time, kCFAllocatorDefault);
	if (timeDict) {
		userInfo[FxGripTileableEffectParameterChangedAtTimeKey] = timeDict;
	}
	[self.notifier postNotificationName:FxGripTileableEffectParameterChangedName object:self userInfo:userInfo];
	
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
		return NO;
	} else if (*error) {
		NSLog (@"%s Error: Error returned from Parameter Changed Notification %@", __func__, *error);
		return NO;
	}

	if ([parameter respondsToSelector:@selector(endChangedTime:error:)] && ![parameter endChangedTime:time error:error]) {
		return NO;
	}

	if ([parameter respondsToSelector:@selector(customView)] && [(FxGripParameter *)parameter customView] != nil) {
		NSObject<NSSecureCoding, NSCopying> *value = nil;
		[self.apiManager.paramGetAPIv6 getCustomParameterValue:&value fromParameter:paramID atTime:time];
		[self fxg_showCustomValue:value ofParameter:paramID];
	}

	*error = [self extensionsFlush];

	return *error == NULL;
}


#pragma mark Parameter Clicks

// Trampoline for the synthesized button selectors. The host performs the zero-argument
// selector registered at parameter creation; the parameter ID is decoded from _cmd.
/*! The IMP installed for a synthesized button selector. It decodes the parameter ID from the
	selector and dispatches to parameterClicked:. */
static void FxGripParameterClickTrampoline(id self, SEL _cmd)
{
	FxParameterId parameterID = 0;
	if ([FxGripParameterUtility getParameterID:&parameterID fromClickSelector:_cmd]) {
		[(FxGripTileableEffect*)self parameterClicked:parameterID];
	}
}

/*!
	@method		resolveInstanceMethod:
	@abstract	Installs the click trampoline for a synthesized button selector.
	@param		sel	The selector the runtime cannot resolve.
	@return		YES when the selector encodes a parameter click and the trampoline is installed; otherwise the superclass result.
	@discussion	Introduced in FxGrip 0.1.0. A button parameter registers a synthesized selector
				that encodes its ID, and this method binds that selector to the trampoline so one
				handler serves every button. */
+ (BOOL)resolveInstanceMethod:(SEL)sel
{
	FxParameterId parameterID = 0;
	if ([FxGripParameterUtility getParameterID:&parameterID fromClickSelector:sel]) {
		class_addMethod(self, sel, (IMP)FxGripParameterClickTrampoline, "v@:");
		return YES;
	}
	return [super resolveInstanceMethod:sel];
}

- (NSDictionary *_Nullable)configurationForParameter:(FxParameterId)parameterID
{
	return [self fxg_configurationWithOrder:NULL][@(parameterID)];
}

/*! Applies the effect's parameter policy to a declared configuration: a font menu without a
	declared font takes the effect's default, and a color declaring a color space converts to the
	effect's working gamut. Observed on FxGripTileableEffectParameterPolicyName. */
- (void)notifyParameterPolicy:(NSNotification *)notification
{
	NSMutableDictionary *config = notification.userInfo.mutableFxParameter;
	if (config == nil) {
		return;
	}
	FxParameterType type = config.parameterType;

	if (type == FxParameterType_FontMenu) {
		NSString *font = config.parameterDefaultValue;
		if (![font isKindOfClass:NSString.class] || font.length == 0
			|| [font isEqualToString:kFxParameterType_FontNameDefault]) {
			config[kFxParameterProperty_Default] = self.defaultFontName;
		}
		return;
	}

	if (type == FxParameterType_RGBA || type == FxParameterType_RGB) {
		NSMutableDictionary *colors = config[kFxParameterProperty_Default];
		if (![colors isKindOfClass:NSMutableDictionary.class]) {
			return;
		}
		NSNumber *space = colors.parameterColorSpace;
		if (space == nil) {
			return;
		}
		int convertGamma = 0;
		if (space.intValue == 1 && self.isLinearColorParameters) {
			convertGamma = -1;
		} else if (space.intValue == 0 && self.isGammaColorParameters) {
			convertGamma = 1;
		}
		if (convertGamma == 0) {
			return;
		}
		const double gamma = 2.2;
		double exponent = convertGamma > 0 ? gamma : 1.0 / gamma;
		for (NSString *key in @[kFxParameterProperty_Red, kFxParameterProperty_Green, kFxParameterProperty_Blue]) {
			NSNumber *component = colors[key];
			if ([component isKindOfClass:NSNumber.class]) {
				colors[key] = @(pow(component.doubleValue, exponent));
			}
		}
	}
}

/*! Adds a group's configured children when a group parameter announces its subgroup. Observed on
	FxGripTileableEffectAddGroupParametersName. */
- (void)notifyAddGroupParameters:(NSNotification *)notification
{
	NSNumber *groupID = notification.userInfo[FxGripTileableEffectGroupIDKey];
	if (![groupID isKindOfClass:NSNumber.class]) {
		return;
	}
	NSError *error = nil;
	if (![self addParametersWithGroupID:groupID.unsignedIntValue error:&error] && error != nil) {
		((NSMutableDictionary *)notification.userInfo).fxError = error;
	}
}

/*!
	@method		parameterClicked:
	@abstract	Dispatches a button or help-button click to the subclass hook or the parameter's default action.
	@param		parameterID	The clicked parameter's ID.
	@return		NO when a notification observer reports an error; YES otherwise.
	@discussion	Introduced in FxGrip 0.1.0. The dispatch brackets with the action API's
				startAction: and endAction: unless the effect is an on-screen control. It posts the
				parameter-clicked notification, performs the configuration-declared selector when
				the subclass implements it, and otherwise performs the parameter's
				defaultParameterAction. */
- (BOOL)parameterClicked:(FxParameterId)parameterID
{
	// OSC plug-ins must not bracket with startAction/endAction; the host already expects
	// parameter changes.
	id<FxCustomParameterActionAPI_v4> actionAPI = nil;
	if (![self conformsToProtocol:@protocol(FxOnScreenControl_v4)]) {
		actionAPI = self.apiManager.customParameterActionAPIv4;
		[actionAPI startAction:self];
	}
	[self fxg_prepareDuplicatedInstance];

	NSMutableDictionary *userInfo = @{FxGripTileableEffectParameterClickedIDKey: @(parameterID)}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectParameterClickedName object:self userInfo:userInfo];

	NSError *error = userInfo.fxError;
	if (error && ![error isKindOfClass:NSError.class]) {
		NSLog(@"%s Error: Error returned from notification is not NSError class but %@.", __func__, error.className);
	} else if (error) {
		NSLog(@"%s Error: Error returned from Parameter Clicked Notification %@", __func__, error);
	}

	// The configuration's "selector" names the subclass hook; the method is optional. A
	// strict-form synthesized name never dispatches here (it would re-enter the trampoline).
	NSString *declaredName = [self configurationForParameter:parameterID].parameterSelector;
	SEL declared = declaredName ? NSSelectorFromString(declaredName) : NULL;
	FxParameterId declaredPid = 0;
	if (declared && [FxGripParameterUtility getParameterID:&declaredPid fromClickSelector:declared]) {
		declared = NULL;
	}

	if (declared && [self respondsToSelector:declared]) {
		((void (*)(id, SEL))objc_msgSend)(self, declared);
	} else {
		id<FxGripParameter> parameter = self.parameters[@(parameterID)];
		if ([parameter respondsToSelector:@selector(defaultParameterAction)]) {
			[(id)parameter defaultParameterAction];
		}
	}

	[actionAPI endAction:self];
	return error == nil;
}

//---------------------------------------------------------
// pluginState:atTime:quality:error
//
// Your plug-in should get its parameter values, do any calculations it needs to
// from those values, and package up the result to be used later with rendering.
// The host application will call this method before rendering. The
// FxParameterRetrievalAPI* is valid during this call. Use it to get the values of
// your plug-in's parameters, then put those values or the results of any calculations
// you need to do with those parameters to render into an NSData that you return
// to the host application. The host will pass it back to you during subsequent calls.
// Do not re-use the NSData; always create a new one as this method may be called
// on multiple threads at the same time.
//	@required
//---------------------------------------------------------

/*! Builds a reading unarchiver for a pluginState blob, decompressing an FxGrip compression
	envelope first when the blob carries one. A blob without an envelope reads directly, so
	an effect that leaves pluginStateCompression at None is unaffected. */
- (nullable NSKeyedUnarchiver *)fxg_unarchiverForPluginState:(NSData *)pluginState error:(NSError **)error
{
	NSData *decoded = FxGripEnvelopeDecompressedData(pluginState, error);
	if (decoded == nil) {
		return nil;
	}
	return NARC_AUTORELEASE([NSKeyedUnarchiver.alloc initForReadingFromData:decoded error:error]);
}

/*!
	@method		pluginState:atTime:quality:error:
	@abstract	Encodes the render-time state the host later passes to the render callbacks.
	@param		pluginState	On return, the encoded state, compressed when the compression settings apply.
	@param		renderTime	The render time.
	@param		qualityLevel	The render quality level.
	@param		error	On failure, the error from a parameter, the coder callback, or an observer.
	@return		YES when the state is encoded; NO on failure.
	@discussion	Introduced in FxGrip 0.1.0. The method archives the values of stateful parameters,
				because the render thread cannot use the retrieval API. It invokes the subclass
				coder callback when the effect conforms to FxGripTileableEffectCoderState, posts
				the plugin-state notification, and applies the compression envelope to the encoded
				data. A new NSData is produced on each call, so the method is render-thread safe. */
- (BOOL)pluginState:(NSData**)pluginState
             atTime:(CMTime)renderTime
            quality:(FxQuality)qualityLevel
              error:(NSError**)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	if (pluginState == NULL) {
		*error = [NSError errorWithDomain:FxGripPlugErrorDomain
									 code:kFxError_InvalidParameter
								 userInfo:@{ NSLocalizedFailureReasonErrorKey : @"pluginState pointer is nil" }];
		return NO;
	}
	[self fxg_prepareDuplicatedInstance];
	NSKeyedArchiver *state = [NSKeyedArchiver.alloc initRequiringSecureCoding:true];
	state.outputFormat = NSPropertyListBinaryFormat_v1_0;
	
	state.renderTime = renderTime;
	state.qualityLevel = qualityLevel;

	// The render thread cannot use the retrieval API, so parameters with state
	// encode their values here for the render-side coder to read back.
	for (id<FxGripParameter> parameter in self.parameters.allValues) {
		if (parameter.hasState) {
			[parameter encodeWithCoder:state];
		}
	}

	// If the child has a pluginStateWithCoder
	if ([self conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]) {
		if (![self pluginCoder:state atTime:renderTime quality:qualityLevel error:error] || *error) {
			return NO;
		}
	}
	
	NSMutableDictionary *userInfo = @{FxGripTileableEffectPluginStateCoderKey: state}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectPluginStateName object:self userInfo:userInfo];
	
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
		return NO;
	} else if (*error) {
		NSLog (@"%s Error: Error returned from Plugin State Notification %@", __func__, *error);
		return NO;
	}
	
	[state finishEncoding];
	*pluginState = FxGripEnvelopeCompressedData(state.encodedData,
											   self.pluginStateCompression,
											   self.pluginStateCompressionThreshold);

	return *pluginState != nil;
}



//---------------------------------------------------------
// renderDestinationImage:sourceImages:pluginState:atTime:error:
//
// The host will call this method when it wants your plug-in to render an image
// tile of the output image. It will pass in each of the input tiles needed as well
// as the plug-in state needed for the calculations. Your plug-in should do all its
// rendering in this method. It should not attempt to use the FxParameterRetrievalAPI*
// object as it is invalid at this time. Note that this method will be called on
// multiple threads at the same time.
// @optional
//---------------------------------------------------------
/*!
	@method		scheduleInputs:withPluginState:atTime:error:
	@abstract	Builds the input tile requests the host delivers before rendering.
	@param		inputImageRequests	On return, the input requests when the effect schedules any.
	@param		pluginState	The encoded render state from pluginState:atTime:quality:error:.
	@param		renderTime	The render time.
	@param		error	On failure, the error from decoding, the coder callback, or an observer.
	@return		YES when scheduling succeeds; NO on failure or a nil plugin state.
	@discussion	Introduced in FxGrip 0.1.0. The method decodes the plugin state, invokes the
				subclass coder callback when implemented, and posts the schedule-inputs
				notification. It appends a request for each image-ref parameter in ascending
				parameter-ID order. When the effect schedules its own inputs and is not a
				generator, it prepends a request for the effect clip so the main input still
				reaches the render side. */
- (BOOL)scheduleInputs:(NSArray<FxImageTileRequest*>* _Nullable * _Nullable)inputImageRequests
	   withPluginState:(NSData* _Nullable)pluginState
				atTime:(CMTime)renderTime
				 error:(NSError**)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	if (pluginState == nil)
	{
		if (error != nil)
		{
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_ThirdPartyDeveloperStart + 1
									 userInfo:@{ NSLocalizedDescriptionKey : [NSString stringWithFormat:@"Invalid pluginState in %s", __func__] }];
		}
		return NO;
	}
	
	NSKeyedUnarchiver *state = [self fxg_unarchiverForPluginState:pluginState error:error];
	if (*error || !state) {
		return NO;
	}
	if ([self conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]) {
		state.renderTime = renderTime;
	}

	// The requests reach the host only when the subclass schedules; leaving the out
	// parameter untouched keeps the host's default input delivery.
	BOOL scheduled = NO;
	NSMutableArray *mutableInputImageRequests = NARC_AUTORELEASE([NSMutableArray.alloc initWithCapacity:5]);
	if ([self respondsToSelector:@selector(scheduleInputs:pluginCoder:atTime:error:)]) {
		if (![self scheduleInputs:&mutableInputImageRequests
					  pluginCoder:state
						   atTime:renderTime
							error:error]) {
			return NO;
		}
		// The signature lets an override return an array that nothing can be added to.
		mutableInputImageRequests = [NSMutableArray arrayWithArray:mutableInputImageRequests ?: @[]];
		scheduled = YES;
	} else {
		NSArray<FxImageTileRequest *> *classRequests = [self fxg_inputRequestsWithPluginCoder:state atTime:renderTime];
		if (classRequests != nil) {
			[mutableInputImageRequests addObjectsFromArray:classRequests];
			scheduled = YES;
		}
	}

	NSMutableDictionary *userInfo = @{FxGripTileableEffectPluginStateCoderKey: state}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectScheduleInputsName object:self userInfo:userInfo];

	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
		return NO;
	} else if (*error) {
		NSLog (@"%s Error: Error returned from Schedule Inputs Notification %@", __func__, *error);
		return NO;
	}

	// An image-ref parameter delivers a tile only when it is requested, here or by the effect. The requests
	// follow the scheduled inputs in ascending parameter-ID order, so the render side
	// finds the main clip first and each image reference after it.
	NSDictionary<NSNumber *, id<FxGripParameter>> *parameters = self.appendsImageParameterRequests ? self.parameters : @{};
	NSMutableArray<FxGripImageRefParameter *> *imageRefParameters = [NSMutableArray array];
	for (NSNumber *parameterID in [parameters.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
		id<FxGripParameter> parameter = parameters[parameterID];
		if ([parameter isKindOfClass:FxGripImageRefParameter.class] && ![self fxg_schedulesImageParameter:parameterID.unsignedIntValue]) {
			[imageRefParameters addObject:(FxGripImageRefParameter *)parameter];
		}
	}
	if (imageRefParameters.count) {
		// Once the plug-in schedules, the host abandons default input delivery; a
		// filter that has not scheduled its own inputs gains the effect clip first.
		if (!scheduled && ![self isKindOfClass:FxGripTileableGenerator.class]) {
			FxImageTileRequest *mainInput = [FxImageTileRequest.alloc initWithSource:kFxImageTileRequestSourceEffectClip
																				time:renderTime
																	  includeFilters:YES
																		 parameterID:0];
			[mutableInputImageRequests insertObject:NARC_AUTORELEASE(mainInput) atIndex:0];
		}
		for (FxGripImageRefParameter *imageRefParameter in imageRefParameters) {
			FxImageTileRequest *request = [FxImageTileRequest.alloc initWithSource:kFxImageTileRequestSourceParameter
																			  time:renderTime
																	includeFilters:imageRefParameter.includeFilters
																	   parameterID:imageRefParameter.parameterID];
			[mutableInputImageRequests addObject:NARC_AUTORELEASE(request)];
		}
		scheduled = YES;
	}

	if (scheduled && mutableInputImageRequests) {
		*inputImageRequests = [mutableInputImageRequests copy];
	}
	return YES;
}

/*! The requests an effect class makes for a subclass that implements no scheduling callback; nil keeps the
	host's default input delivery. FxGripShaderEffect returns the frames its metadata declares. */
- (nullable NSArray<FxImageTileRequest *> *)fxg_inputRequestsWithPluginCoder:(NSCoder *)pluginCoder atTime:(CMTime)renderTime
{
	return nil;
}

/*! YES when the requests of an effect class already hold the image parameter, which then gets none at the render time. */
- (BOOL)fxg_schedulesImageParameter:(FxParameterId)parameterID
{
	return NO;
}

//---------------------------------------------------------
// destinationImageRect:sourceImages:destinationImage:pluginState:atTime:error
//
// This method will calculate the rectangular bounds of the output
// image given the various inputs and plug-in state
// at the given render time.
// It will pass in an array of images, the plug-in state
// returned from your plug-in's -pluginStateAtTime:error: method,
// and the render time.
//	@required
//---------------------------------------------------------

/*! Keeps the full-resolution size and pixel aspect of the effect's image. A tile whose pixel transform turns,
	skews, or projects the image states no size, because its bounds are those of the placed image. */
- (void)fxg_noteImageOfSourceImages:(NSArray<FxImageTile *> *)sourceImages destinationImage:(FxImageTile *)destinationImage
{
	FxImageTile *image = destinationImage;
	for (FxImageTile *sourceImage in sourceImages) {
		if (sourceImage.parameterID == 0 && !FxGripRectIsEmpty(sourceImage.imagePixelBounds)) {
			image = sourceImage;
			break;
		}
	}
	CGSize size = CGSizeZero;
	double pixelAspect = 1.0;
	if (!FxGripRectIsEmpty(image.imagePixelBounds)) {
		const double reach = 1000.0, tolerance = 1e-3;
		FxMatrix44 *transform = image.pixelTransform;
		FxPoint2D origin = { 0.0, 0.0 }, right = { reach, 0.0 }, up = { 0.0, reach }, corner = { reach, reach };
		if (transform != nil) {
			origin = [transform transform2DPoint:origin];
			right = [transform transform2DPoint:right];
			up = [transform transform2DPoint:up];
			corner = [transform transform2DPoint:corner];
		}
		double width = fabs(right.x - origin.x), height = fabs(up.y - origin.y);
		BOOL upright = width > 0.0 && height > 0.0
			&& fabs(right.y - origin.y) <= tolerance && fabs(up.x - origin.x) <= tolerance
			&& fabs(corner.x - right.x) <= tolerance && fabs(corner.y - up.y) <= tolerance;
		if (upright) {
			size = FxGripImageRectForPixelBounds(image.imagePixelBounds, image.inversePixelTransform).size;
			pixelAspect = height / width;
		}
	}
	os_unfair_lock_lock(&_imageLock);
	_imageSize = size;
	_imagePixelAspect = pixelAspect;
	os_unfair_lock_unlock(&_imageLock);
}

- (CGSize)imageSize
{
	os_unfair_lock_lock(&_imageLock);
	CGSize size = _imageSize;
	os_unfair_lock_unlock(&_imageLock);
	return size;
}

- (double)imagePixelAspect
{
	os_unfair_lock_lock(&_imageLock);
	double pixelAspect = _imagePixelAspect;
	os_unfair_lock_unlock(&_imageLock);
	return pixelAspect > 0.0 ? pixelAspect : 1.0;
}

/*! The union of the source images' bounds in the destination's pixel space. A source with no area, such as a
	frame outside the clip or an unset image well, adds nothing. No sources → the destination image's bounds. */
- (FxRect)fxg_unionOfSourceImages:(NSArray<FxImageTile *> *)sourceImages destinationImage:(FxImageTile *)destinationImage
{
	if (sourceImages.count == 0) {
		return destinationImage.imagePixelBounds;
	}
	FxRect unionRect = kFxRect_Empty;
	for (FxImageTile *sourceImage in sourceImages) {
		FxRect bounds = sourceImage.imagePixelBounds;
		if (FxGripRectIsEmpty(bounds)) {
			continue;
		}
		CGRect imageRect = FxGripImageRectForPixelBounds(bounds, sourceImage.inversePixelTransform);
		unionRect = FxGripRectUnion(unionRect, FxGripPixelBoundsForImageRect(imageRect, destinationImage.pixelTransform));
	}
	return unionRect;
}

/*!
	@method		destinationImageRect:sourceImages:destinationImage:pluginState:atTime:error:
	@abstract	Computes the output image bounds for the render time.
	@param		destinationImageRect	On return, the output image bounds in the destination's pixel space.
	@param		sourceImages	The source image tiles.
	@param		destinationImage	The destination image tile.
	@param		pluginState	The encoded render state.
	@param		renderTime	The render time.
	@param		error	On failure, the error from decoding, the coder callback, or an observer.
	@return		YES when the bounds are computed; NO on failure.
	@discussion	Introduced in FxGrip 0.1.0. The method defaults the output rect to the union of
				the sources that have an area, decodes the plugin state, invokes the subclass coder
				callback when implemented, and posts the destination-image-rect notification. */
- (BOOL)destinationImageRect:(FxRect *)destinationImageRect
                sourceImages:(NSArray<FxImageTile *> *)sourceImages
            destinationImage:(nonnull FxImageTile *)destinationImage
                 pluginState:(NSData *)pluginState
                      atTime:(CMTime)renderTime
                       error:(NSError * _Nullable *)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	// Assigned before dispatch so the rect is defined even when neither the subclass
	// nor an observer writes it.
	*destinationImageRect = [self fxg_unionOfSourceImages:sourceImages destinationImage:destinationImage];
	[self fxg_noteImageOfSourceImages:sourceImages destinationImage:destinationImage];

	NSKeyedUnarchiver *state = [self fxg_unarchiverForPluginState:pluginState error:error];
	if (*error || !state) {
		return NO;
	}

	if ([self conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]) {
		state.renderTime = renderTime;
	}

	if ([self respondsToSelector:@selector(destinationImageRect:sourceImages:destinationImage:pluginCoder:atTime:error:)]) {
		if (![self destinationImageRect:destinationImageRect
						   sourceImages:sourceImages
					   destinationImage:destinationImage
							pluginCoder:state
								 atTime:renderTime
								  error:error]) {
			return NO;
		}
	}

	NSMutableDictionary *userInfo = @{FxGripTileableEffectPluginStateCoderKey: state}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectDestinationImageRectName object:self userInfo:userInfo];

	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
		return NO;
	} else if (*error) {
		NSLog (@"%s Error: Error returned from Destination Image Rect Notification %@", __func__, *error);
		return NO;
	}

    return YES;

}

//---------------------------------------------------------
// sourceTileRect:sourceImageIndex:sourceImages:destinationTileRect:destinationImage:pluginState:atTime:error
//
// Calculate tile of the source image we need
// to render the given output tile.
//	@required
//---------------------------------------------------------

/*!
	@method		sourceTileRect:sourceImageIndex:sourceImages:destinationTileRect:destinationImage:pluginState:atTime:error:
	@abstract	Computes the region of a source image needed to render an output tile.
	@param		sourceTileRect	On return, the required source tile in the source's pixel space.
	@param		sourceImageIndex	The index of the source image.
	@param		sourceImages	The source image tiles.
	@param		destinationTileRect	The output tile being rendered.
	@param		destinationImage	The destination image tile.
	@param		pluginState	The encoded render state.
	@param		renderTime	The render time.
	@param		error	On failure, the error from an out-of-range index, decoding, the coder callback, or an observer.
	@return		YES when the source tile is computed; NO on failure.
	@discussion	Introduced in FxGrip 0.1.0. An effect that does not change output size maps the
				source tile to the destination tile, and the subclass coder callback still runs so
				a filter can pad its sample region. An effect that changes output size round-trips
				the destination tile through image space into the indexed source's pixel space. The
				method decodes the plugin state, invokes the subclass coder callback when
				implemented, and posts the source-tile-rect notification. The callback and the
				observers receive the whole region, so a filter pads it at the edge of the source as it
				does elsewhere. A region they leave unchanged is trimmed to the source image, and a
				source with no area gives the empty rectangle. */
- (BOOL)sourceTileRect:(FxRect *)sourceTileRect
      sourceImageIndex:(NSUInteger)sourceImageIndex
          sourceImages:(NSArray<FxImageTile *> *)sourceImages
   destinationTileRect:(FxRect)destinationTileRect
      destinationImage:(FxImageTile *)destinationImage
           pluginState:(NSData *)pluginState
                atTime:(CMTime)renderTime
                 error:(NSError * _Nullable *)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	if (!self.changesOutputSize) {
		// Same-size default: the source tile mirrors the destination tile. The
		// subclass coder method below still runs so a filter can pad its tiles
		// (a blur reading beyond the destination) without changing output size.
		*sourceTileRect = destinationTileRect;
	} else {
		if (sourceImageIndex >= sourceImages.count) {
			if (error) {
				*error = [NSError errorWithDomain:FxGripPlugErrorDomain
											 code:kFxError_InvalidParameter
										 userInfo:@{ NSLocalizedDescriptionKey :
											 [NSString stringWithFormat:@"Source image index %lu out of range in %s",
											  (unsigned long)sourceImageIndex, __func__] }];
			}
			return NO;
		}

		// Round-trip the destination tile through image space into the indexed
		// source's pixel space.
		CGRect imageRect = FxGripImageRectForPixelBounds(destinationTileRect, destinationImage.inversePixelTransform);
		*sourceTileRect = FxGripPixelBoundsForImageRect(imageRect, sourceImages[sourceImageIndex].pixelTransform);
	}
	FxRect defaultTileRect = *sourceTileRect;

	NSKeyedUnarchiver *state = [self fxg_unarchiverForPluginState:pluginState error:error];
	if (*error || !state) {
		return NO;
	}

	if ([self conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]) {
		state.renderTime = renderTime;
	}

	if ([self respondsToSelector:@selector(sourceTileRect:sourceImageIndex:sourceImages:destinationTileRect:destinationImage:pluginCoder:atTime:error:)]) {
		if (![self sourceTileRect:sourceTileRect
				 sourceImageIndex:sourceImageIndex
					 sourceImages:sourceImages
			  destinationTileRect:destinationTileRect
				 destinationImage:destinationImage
					  pluginCoder:state
						   atTime:renderTime
							error:error]) {
			return NO;
		}
	}

	NSMutableDictionary *userInfo = @{FxGripTileableEffectPluginStateCoderKey: state}.mutableCopy;
	[self.notifier postNotificationName:FxGripTileableEffectSourceTileRectName object:self userInfo:userInfo];
	
	if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
		NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
		return NO;
	} else if (*error) {
		NSLog (@"%s Error: Error returned from Source Tile Rect Notification %@", __func__, *error);
		return NO;
	}

	if (sourceImageIndex < sourceImages.count && FxGripRectEqualToRect(*sourceTileRect, defaultTileRect)) {
		*sourceTileRect = FxGripRectIntersection(defaultTileRect, sourceImages[sourceImageIndex].imagePixelBounds);
	}
	return YES;
}

//---------------------------------------------------------
// renderDestinationImage:sourceImages:pluginState:atTime:error:
//
// The host will call this method when it wants your plug-in to render an image
// tile of the output image. It will pass in each of the input tiles needed as well
// as the plug-in state needed for the calculations. Your plug-in should do all its
// rendering in this method. It should not attempt to use the FxParameterRetrievalAPI*
// object as it is invalid at this time. Note that this method will be called on
// multiple threads at the same time.
//	@required
//---------------------------------------------------------

/*!
	@method		renderDestinationImage:sourceImages:pluginState:atTime:error:
	@abstract	Renders an output tile from the source tiles and the encoded render state.
	@param		destinationImage	The destination image tile to render into.
	@param		sourceImages	The source image tiles.
	@param		pluginState	The encoded render state.
	@param		renderTime	The render time.
	@param		error	On failure, the error from a nil state, a missing surface, the coder callback, or an observer.
	@return		YES when the tile renders; NO on failure.
	@discussion	Introduced in FxGrip 0.1.0. An effect that conforms to
				FxGripTileableEffectCoderState decodes the state and invokes the subclass render
				callback. An effect that is neither a coder-state effect nor a generator renders
				the passthrough blit. On success the method posts the render-destination-image
				notification. This method runs on multiple threads at once. */
- (BOOL)renderDestinationImage:(FxImageTile *)destinationImage
                  sourceImages:(NSArray<FxImageTile *> *)sourceImages
                   pluginState:(NSData *)pluginState
                        atTime:(CMTime)renderTime
                         error:(NSError * _Nullable *)error
{
	NSError * __autoreleasing discardedError = nil;
	if (error == NULL) {
		error = &discardedError;
	}
	if (pluginState == nil) {
		NSLog(@"%s Error No pluginState", __func__);
		NSDictionary*   userInfo    = @{ NSLocalizedDescriptionKey : @"Invalid plugin state received from host" };
		if (error) {
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_InvalidParameter
									 userInfo:userInfo];
		}
		return NO;
	}
	
	if (destinationImage.ioSurface == nil)
	{
		NSLog(@"%s Error: No destinationImage ioSurface", __func__);
		NSDictionary*   userInfo = @{ NSLocalizedDescriptionKey : @"Invalid No Destination ioSurface" };
		if (error) {
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_InvalidParameter
									 userInfo:userInfo];
		}
		return NO;
	}
    
	
	BOOL success = YES;
	NSKeyedUnarchiver *state = nil;
	if ([self conformsToProtocol:@protocol(FxGripTileableEffectCoderState)]) {
		state = [self fxg_unarchiverForPluginState:pluginState error:error];
		if (*error || !state) {
			return NO;
		}

		state.renderTime = renderTime;

		success = [self renderDestinationImage:destinationImage
								  sourceImages:sourceImages
								   pluginCoder:state
										atTime:renderTime
										 error:error];
	} else if (![self isKindOfClass:FxGripTileableGenerator.class]) {
		success = [self renderPassthroughDestinationImage:destinationImage
											 sourceImages:sourceImages
													error:error];
	}
	if (success) {
		NSMutableDictionary *userInfo = [NSMutableDictionary dictionary];
		userInfo[FxGripTileableEffectPluginStateCoderKey] = state;
		userInfo[FxGripTileableEffectRenderDestinationImageKey] = destinationImage;
		if (sourceImages) {
			userInfo[FxGripTileableEffectRenderSourceImagesKey] = sourceImages;
		}
		NSDictionary *renderTimeDict = (__bridge_transfer NSDictionary *)CMTimeCopyAsDictionary(renderTime, kCFAllocatorDefault);
		if (renderTimeDict) {
			userInfo[FxGripTileableEffectRenderAtTimeKey] = renderTimeDict;
		}
		[self.notifier postNotificationName:FxGripTileableEffectRenderDestinationImageName object:self userInfo:userInfo];

		if ((*error = userInfo.fxError) && ![*error isKindOfClass:NSError.class]) {
			NSLog (@"%s Error: Error returned from notification is not NSError class but %@.", __func__, (*error).className);
			success = NO;
		} else if (*error) {
			NSLog (@"%s Error: Error returned from Render Destination Image Notification %@", __func__, *error);
			success = NO;
		}
	}
	return success;
}

/*!
	The default filter render: a bilinear blit of the first source tile into the
	destination, so a filter without a coder-state render passes its input through.
	A sample past the source's edge reads the edge pixel, so an enlarged image keeps
	its border opaque.
*/
- (BOOL)renderPassthroughDestinationImage:(FxImageTile *)destinationImage
							 sourceImages:(NSArray<FxImageTile *> *)sourceImages
									error:(NSError * _Nullable *)error
{
	int srcIndex = 0;
	if (sourceImages.count == 0 || sourceImages[srcIndex].ioSurface == nil) {
		NSLog(@"%s Error: No source image to pass through", __func__);
		if (error) {
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_InvalidParameter
									 userInfo:@{ NSLocalizedDescriptionKey : @"Invalid No Source Image ioSurface" }];
		}
		return NO;
	}

	FxGripMTLDeviceCache *deviceCache = [FxGripMTLDeviceCache deviceCache];
	FxGripMTLDeviceCacheItem *srcDevice = [deviceCache deviceWithRegistryID:sourceImages[srcIndex].deviceRegistryID];
	id<MTLDevice> destDevice = [FxGripMTLDeviceCache metalDeviceFromID:destinationImage.deviceRegistryID];

	id<MTLCommandQueue> commandQueue = [srcDevice getNextFreeCommandQueue];
	if (commandQueue == nil) {
		NSLog(@"%s Error: No command queue", __func__);
		if (error) {
			*error = [NSError errorWithDomain:FxGripPlugErrorDomain
										 code:kFxError_InvalidParameter
									 userInfo:@{ NSLocalizedDescriptionKey : @"No Metal command queue" }];
		}
		return NO;
	}

	MPSImageBilinearScale *scaleEncoder = NARC_AUTORELEASE([MPSImageBilinearScale.alloc initWithDevice:srcDevice.gpuDevice]);
	scaleEncoder.edgeMode = MPSImageEdgeModeClamp;
	id<MTLCommandBuffer> commandBuffer = [commandQueue commandBuffer];
	commandBuffer.label = @"FxGripTileableEffect Passthrough Blit";
	[commandBuffer enqueue];

	id<MTLTexture> inputTexture = [sourceImages[srcIndex] metalTextureForDevice:srcDevice.gpuDevice];
	id<MTLTexture> outputTexture = [destinationImage metalTextureForDevice:destDevice];
	[scaleEncoder encodeToCommandBuffer:commandBuffer sourceTexture:inputTexture destinationTexture:outputTexture];

	[commandBuffer commit];
	[commandBuffer waitUntilCompleted];
	[deviceCache returnCommandQueueToCache:commandQueue];

	if (commandBuffer.status == MTLCommandBufferStatusError || commandBuffer.error) {
		NSLog(@"%s Metal Blit Error %@", __func__, commandBuffer.error);
		if (error) {
			*error = commandBuffer.error;
		}
		return NO;
	}
	return YES;
}


#pragma mark Parameters


- (NSDictionary<NSNumber*, id<FxGripParameter>> *)parameters
{
	// The host asks for render state on several threads, and the first of them builds the snapshot.
	@synchronized (__parameters) {
		if (!_parameters) {
			_parameters = [__parameters copy];
		}
		return NARC_RETAIN_AUTORELEASE(_parameters);
	}
}

/*! Discards the parameters snapshot so the next read rebuilds it. */
- (void)fxg_invalidateParameters
{
	@synchronized (__parameters) {
		NARC_RELEASE(_parameters);
	}
}

- (UInt32)parameterCount
{
	return [[self.apiManager apiForProtocol:@protocol(FxDynamicParameterAPI_v3)] parameterCount];
}


// This gives FxGripTileableEffect the ability to [] its parameters by parameter ID.
//	Negative values are an index into the arrey of parameters, starting with 0 and going to (-n + 1).
// Thus to access by index, [0] is the first parameter, [-1] is the second, [-2] is the third.  Until nil is returned.
// 0 is an invalid parameter ID.  so by iterating 0 backwards
- (id<FxGripParameter> _Nullable)objectAtIndexedSubscript:(NSInteger)index
{
	if (index <= 0) {
		index = -index;
		id<FxDynamicParameterAPI_v3> dyParam = [self.apiManager apiForProtocol:@protocol(FxDynamicParameterAPI_v3)];
		
		UInt32 count = [dyParam parameterCount];
		if (index >= count)
			return nil;
		index = [dyParam parameterIDAtIndex:(UInt32)index];
	}
	// The getter rebuilds the cache constructParameter: invalidates; the ivar is nil
	// after every registration.
	return [self.parameters objectForKey:@(index)];
}


- (id _Nullable)objectForKeyedSubscript:(id _Nullable)key
{
	if (!key) {
		return nil;
	}
	if ([key isKindOfClass:NSNumber.class] || ([key isKindOfClass:NSString.class] && [(NSString*)key isDigits])) {
		return [self objectAtIndexedSubscript:[key intValue]];
	}
	if ([key isKindOfClass:NSString.class]) {
		return [self.extensions objectForKey:key];
	}
	return nil;
}


- (NSUInteger) countByEnumeratingWithState: (NSFastEnumerationState *) enumerationState
								   objects: (id __unsafe_unretained []) stackBuffer
									 count: (NSUInteger) len
{
	// A registration discards the parameters snapshot, on this thread or another. The loop walks one
	// list of IDs from its first step. The autorelease pool around the loop keeps that list alive,
	// because the runtime does not report a loop that ends early.
	if (enumerationState->state == 0) {
		CFTypeRef identifiers = CFAutorelease(CFBridgingRetain(self.parameters.allKeys ?: @[]));
		enumerationState->extra[0] = (unsigned long)identifiers;
		enumerationState->extra[1] = 0;
		enumerationState->mutationsPtr = &enumerationState->extra[1];
	}
	NSArray<NSNumber*> *identifiers = (__bridge NSArray*)(CFTypeRef)enumerationState->extra[0];
	NSUInteger position = enumerationState->state;
	NSUInteger count = MIN(len, identifiers.count - position);

	[identifiers getObjects:stackBuffer range:NSMakeRange(position, count)];
	enumerationState->itemsPtr = stackBuffer;
	enumerationState->state = position + count;
	return count;
}

#pragma mark API Parameters


/*! Copies type-dependent configuration onto a parameter as it is created: the extension key for
	every parameter, and the gradient sample data and depth for a gradient. Observed on
	FxGripNotifyAPI_ParameterAddPreName. */
- (void)notifyParameterAddPre:(NSNotification*)notification
{
	NSMutableDictionary *parameter = notification.userInfo.mutableFxParameter;
	int pid = parameter.parameterID;
	if (!pid) {
		return;
	}
	
	NSDictionary *addedRecord = [self fxg_addedRecordForParameter:pid];
	if (addedRecord != nil) {
		// No configuration names this type, so the record itself carries it.
		parameter[kFxParameterProperty_DeclaredType] = addedRecord[kFxParameterProperty_Type];
	}

	NSDictionary *initialParam = [self configurationForParameter:pid];
	if (!initialParam) {
		return;
	}
	
	//Pass through:
	//	- Extension Parameter
	if (initialParam.parameterExtensionKey) {
		parameter[kFxParameterProperty_ExtensionKey] = initialParam.parameterExtensionKey;
	}
	FxParameterType ptype = parameter.parameterType;
	
	//	- type dependent variables Parameter
	switch (ptype) {
		case FxParameterType_Gradient:
			if (initialParam.parameterGradientSamples) {
				parameter[kFxParameterProperty_GradientSamples] = initialParam.parameterGradientSamples;
				parameter[kFxParameterProperty_GradientDepth] = @(initialParam.parameterGradientDepth);
			}
			break;
		default:
			break;
	}
}

/*! Constructs the parameter object once the host reports the parameter added. Observed on
	FxGripNotifyAPI_ParameterAddName. */
- (void)notifyParameterAdd:(NSNotification*)notification
{
	// The creation wrappers nest the record under the parameter key.
	NSDictionary *record = notification.userInfo.fxParameter ?: notification.userInfo;

	NSDictionary *declared = [self configurationForParameter:record.parameterID] ?: [self fxg_addedRecordForParameter:record.parameterID];
	id declaredType = [self fxg_declaredTypeOfHostRecord:record declared:declared];
	if (declaredType != nil) {
		// The host's record knows nothing of the keys of the type, such as the tags of a presets menu.
		NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:declared ?: @{}];
		[merged removeObjectForKey:kFxParameterProperty_ClassName];
		[merged addEntriesFromDictionary:record];
		merged[kFxParameterProperty_Type] = declaredType;
		record = merged;
	}
	[self constructParameter:record];
}

/*!
	The type to build a parameter object from when the host's record has another one, or nil when the
	host's type stands. FxPlug knows only its own controls, so a presets menu comes back as a menu, an
	analyzer button as a push button, and a control with a view as a custom parameter. The type comes from
	the configuration, or from the record itself for a parameter that was added outside it.
*/
- (nullable id)fxg_declaredTypeOfHostRecord:(NSDictionary *)record declared:(nullable NSDictionary *)declared
{
	id declaredType = declared[kFxParameterProperty_Type] ?: record[kFxParameterProperty_DeclaredType];
	if (declaredType == nil) {
		return nil;
	}
	if (record.parameterType == FxParameterType_Custom) {
		return declaredType;
	}
	FxParameterType type = [declaredType parameterType];
	BOOL isHostControl = type >= FxParameterType_None && type <= FxParameterType_Group;
	return isHostControl ? nil : declaredType;
}

/*! Adds a parameter whose record is not in the configuration, and keeps the record's type through the
	host's own creation call. */
- (BOOL)fxg_addParameterRecord:(NSDictionary *)record ofClass:(Class)parameterClass
{
	NSNumber *pid = @(record.parameterID);
	@synchronized (__parameters) {
		__addedRecords[pid] = record;
	}
	BOOL added = [parameterClass addParameter:record toEffect:self];
	@synchronized (__parameters) {
		[__addedRecords removeObjectForKey:pid];
	}
	return added;
}

- (nullable NSDictionary *)fxg_addedRecordForParameter:(FxParameterId)parameterID
{
	@synchronized (__parameters) {
		return NARC_RETAIN_AUTORELEASE(__addedRecords[@(parameterID)]);
	}
}

/*! Builds the parameter objects of an instance that joins a document without an add-parameters pass.
	Observed on FxGripTileableEffectAddedToDocumentName, after the parameter-data extension loaded its
	records. */
- (void)notifyParameterLoad:(NSNotification*)notification
{
	@synchronized (self) {
		if (_addedParameters) {
			return;
		}
		if ([self fxg_configurationWithOrder:NULL].count == 0) {
			NSError * __autoreleasing error = nil;
			[self fxg_resolveConfigurationWithError:&error];
		}
		[self fxg_applyStoredParameterRecords];
		[self reconstructParametersWithGroupID:kFxParameterId_TopLevelGroup];

		_loadedParameters = YES;
		_addedParameters = YES;
	}
}

/*! Lays the records the parameter-data extension stored over the configuration. The stored records name
	the parameters the instance has: one added while the effect ran joins the configuration, and one
	removed leaves it. */
- (void)fxg_applyStoredParameterRecords
{
	NSDictionary<NSNumber*, NSDictionary*> *stored = self.parameterData.data;
	if (stored.count == 0) {
		return;
	}
	NSMutableDictionary<NSNumber*, NSDictionary*> *merged = NSMutableDictionary.dictionary;
	NSMutableArray<NSNumber*> *order = NSMutableArray.array;
	NSArray<NSNumber*> *declaredOrder = nil;
	NSDictionary<NSNumber*, NSDictionary*> *declared = [self fxg_configurationWithOrder:&declaredOrder];
	for (NSNumber *pid in declaredOrder) {
		if (stored[pid]) {
			[order addObject:pid];
		}
	}
	for (NSNumber *pid in [stored.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
		if (![order containsObject:pid]) {
			[order addObject:pid];
		}
	}
	for (NSNumber *pid in order) {
		NSMutableDictionary *record = [NSMutableDictionary dictionaryWithDictionary:declared[pid] ?: @{}];
		[record addEntriesFromDictionary:stored[pid]];
		id declaredType = [self fxg_declaredTypeOfHostRecord:stored[pid] declared:declared[pid]];
		if (declaredType != nil) {
			record[kFxParameterProperty_Type] = declaredType;
		}
		merged[pid] = record;
	}
	[self fxg_setConfiguration:merged order:order];
}

/*! Reconstructs a group's parameter objects from configuration and recurses into subgroups. */
- (BOOL)reconstructParametersWithGroupID:(FxParameterId)groupID
{
	NSArray<NSNumber*> *order = nil;
	NSDictionary<NSNumber*, NSDictionary*> *configuration = [self fxg_configurationWithOrder:&order];
	for (NSNumber *pid in order) {
		NSDictionary *parameter = configuration[pid];
		
		if (parameter.parameterParentID != groupID || self.parameters[pid]) {
			continue;
		}
		[self constructParameter:parameter];
		
		if (parameter.parameterType == FxParameterType_Group) {
			[self reconstructParametersWithGroupID:pid.intValue];
		}
	}
	return YES;
}

/*! Builds a parameter object from a configuration record, registers it by ID, and attaches it to
	its parent group when the record declares one. */
- (void)constructParameter:(NSDictionary*)parameter
{
	id<FxGripParameter> paramObj = [self parameterForDictionary:parameter];
	
	@synchronized (__parameters) {
		__parameters[@(parameter.parameterID)] = paramObj;
		NARC_RELEASE(_parameters);
	}
	
	FxParameterId parentID = paramObj.parameterParentID;
	if (parentID) {
		id<FxGripSubParameters> parent = (id<FxGripSubParameters>)self[parentID];
		if ([parent conformsToProtocol:@protocol(FxGripSubParameters)]) {
			[((id<FxGripSubParameters>)self[parentID]) addChildParameter:paramObj];
		} else {
			NSLog(@"Error: %d Has parent %d that does not contain sub parameters", paramObj.parameterID, parentID);
		}
	}
}


/*! Removes the parameter object when the host reports a parameter removed. Observed on
	FxGripNotifyAPI_ParameterRemoveName. */
- (void)notifyParameterRemove:(NSNotification*)notification
{
	NSDictionary *parameter = notification.userInfo.fxParameter;
	// The remove payload carries only the id, so the guarded parameterID accessor
	// (which needs id+type+name together) returns kFxParameterId_None and would remove
	// nothing — leaving the dead parameter object registered and observing. Read the
	// raw id key with the top-level fallback, matching the extension handlers.
	NSNumber *pid = parameter[kFxParameterProperty_Id] ?: notification.userInfo[kFxParameterProperty_Id];
	if (pid == nil) {
		return;
	}
	@synchronized (__parameters) {
		[__parameters removeObjectForKey:pid];
		NARC_RELEASE(_parameters);
	}
}

/*! Flushes every parameter's cached state. Observed on FxGripTileableEffectFlushName. */
- (void)notifyParametersFlush:(NSNotification*)notification
{
	for (id<FxGripParameter> parameter in self.parameters.allValues) {
		[parameter parameterFlush];
	}
}

@end
