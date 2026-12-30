/*!
	@file       FxGripMemoryHost.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripMemoryHost
	@abstract   A host for the tests that keeps parameters in memory.
	@discussion Introduced in FxGrip 0.1.0. The host answers FxPlug's creation, retrieval, setting,
				dynamic-parameter, action, undo, and path protocols, so an effect runs its whole
				add-parameters pass, and a second instance joins the document the first one left.
*/

#import <FxPlug/FxPlugSDK.h>
#import <FxGrip/FxGripTypes.h>
#import <FxGrip/FxGripTileableEffect.h>
#import <PluginManager/PROAPIAccessing.h>

NS_ASSUME_NONNULL_BEGIN

/*! One parameter as the host keeps it. */
@interface FxGripMemoryHostParameter : NSObject
/*! The kind of host control: "float", "bool", "popup", "button", "custom", and so on. */
@property (nonatomic, copy) NSString *kind;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) FxParameterFlags flags;
/*! A number, a string, a custom value, or an array of a color's or point's numbers. */
@property (nonatomic, strong, nullable) id value;
@property (nonatomic, copy, nullable) NSArray *entries;
@end

/*! Keeps the parameters of one effect instance. */
@interface FxGripMemoryHost : NSObject <PROAPIAccessing>

/*! The parameters by ID. */
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, FxGripMemoryHostParameter *> *records;
/*! The parameter IDs in the order they were added. */
@property (nonatomic, strong) NSMutableArray<NSNumber *> *parameterIDs;
/*! The action, undo, and value calls in the order they came. */
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
/*! NO refuses every value that is set. */
@property (nonatomic, assign) BOOL accepts;
/*! The time of the playhead; zero at first. As in Motion for an effect that is not selected, currentTime gives a new
	one only from the next action on. */
@property (nonatomic, assign) CMTime playheadTime;
/*! The parent view of the plug-in's window. The host opens no window without one. */
@property (nonatomic, strong, nullable) NSView *windowParentView;
/*! The paths the path protocol answers: arrays of FxVertex values, boxed, by path number. */
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSArray<NSValue *> *> *paths;
/*! The numbers of the open paths. */
@property (nonatomic, strong) NSMutableSet<NSNumber *> *openPaths;

/*! Makes an effect with its parameters, as a host does for a new instance. */
+ (instancetype)hostWithNewEffect:(Class)effectClass;
/*! Makes an effect in a document that has the parameters already, as a host does for a reopened one. */
+ (instancetype)hostWithEffect:(Class)effectClass reopening:(FxGripMemoryHost *)host;

/*! The instance, or nil once it is dropped. The effect holds its host, so a test that ends an effect drops it. */
@property (nonatomic, readonly, nullable) FxGripTileableEffect *effect;
/*! Lets go of the effect, as a host does when its document closes. */
- (void)dropEffect;

- (nullable id)valueOf:(FxParameterId)parameterID;
/*! Stores a value as the user does: the effect hears of it. */
- (void)changeValue:(nullable id)value of:(FxParameterId)parameterID;

@end

NS_ASSUME_NONNULL_END
