/*!
	@file       FxGripLifetimeTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripLifetimeTests
	@abstract   Tests that an effect goes when its host drops it.
	@discussion The effect holds its parameters, extensions, and API wrappers, and none of them holds the effect.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGrip.h>
#import "FxGripMemoryHost.h"
#import <objc/message.h>

static NSString *const kLifetimeUUID = @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F01";

/*! One parameter of every type a record can name without a file or a store. */
@interface FxGripLifetimeEffect : FxGripTileableEffect <FxCustomParameterViewHost_v2>
@end

@implementation FxGripLifetimeEffect

- (NSDictionary<NSString *, id> *)pluginProperties
{
	return @{
		kProPlugPlugIn_UuidProperty: kLifetimeUUID,
		kProPlugPlugIn_ClassNameProperty: self.className,
		kProPlugPlugIn_GroupUUIDProperty: @"6B0E2C5E-1B7C-4B51-9A65-6A5E0C1E7F02",
		kProPlugPlugInX_ManagedParameterDataProperty: @YES,
		kProPlugPlugInX_ManagedMetaProperty: @YES,
		kProPlugPlugInX_TrackInstancesProperty: @YES,
	};
}

- (NSMutableArray<NSDictionary *> *)parametersConfiguration
{
	return [@[
		@{@"id": @1, @"type": kFxParameterType_Group, @"name": @"Group"},
		@{@"id": @2, @"type": kFxParameterType_Float, @"name": @"Float", @"parentid": @1},
		@{@"id": @3, @"type": kFxParameterType_Custom, @"name": @"Custom", @"default": @{@"a": @1}},
		@{@"id": @4, @"type": kFxParameterType_ImageRef, @"name": @"Image"},
		@{@"id": @5, @"type": kFxParameterType_Presets, @"name": @"Presets", @"presets": @"look"},
		@{@"id": @6, @"type": kFxParameterType_Toggle, @"name": @"Toggle"},
		@{@"id": @7, @"type": kFxParameterType_PathData, @"name": @"Path"},
	] mutableCopy];
}

@end

/*! An effect that is an extension of itself. */
@interface FxGripSelfExtendingEffect : FxGripLifetimeEffect <FxGripExtension>
@end

@implementation FxGripSelfExtendingEffect

- (BOOL)extActive { return YES; }
- (BOOL)extIncludeWhenDisabled { return YES; }
- (NSInteger)extKeyIndex { return 0; }
- (NSInteger)extDefaultPriority { return 0; }
- (void)setExtDefaultPriority:(NSInteger)priority {}
- (NSInteger)ncPriority:(NSNotificationName)aName { return 0; }
- (NSString *)extKey { return @"own"; }
- (BOOL)extLoadWithEffect:(id<FxGripTileableEffect>)effect { return YES; }
- (id<FxGripTileableEffect>)effect { return self; }

@end

/*! An effect that notes whether it is still there after its extensions joined the document. */
@interface FxGripFlushNotingEffect : FxGripLifetimeEffect
@end

static __weak id sFlushed = nil;
static BOOL sFlushedAlive = NO;

@implementation FxGripFlushNotingEffect

- (NSError *)extensionsFlush
{
	sFlushedAlive = sFlushedAlive || sFlushed != nil;
	return [super extensionsFlush];
}

@end

@interface FxGripLifetimeTests : XCTestCase
@end

@implementation FxGripLifetimeTests

/*! @abstract An effect with a group, a slider, a custom, an image, and other parameters goes with its host. */
- (void)testAnEffectWithParametersIsReleased
{
	__weak FxGripTileableEffect *weakEffect = nil;
	__weak id weakParameter = nil;
	@autoreleasepool {
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		weakEffect = host.effect;
		weakParameter = (id)host.effect[3];
		XCTAssertEqual(host.effect.parameters.count >= 7, YES);
		XCTAssertNotNil([(id)host.effect.apiManager customCreationAPIv1]);
		[host changeValue:@0.5 of:2];
		[host dropEffect];
	}
	XCTAssertNil(weakEffect);
	XCTAssertNil(weakParameter);
}

/*! @abstract The host can drop its last reference while the effect joins the document, and the effect finishes first. */
- (void)testAnEffectDroppedWhileItJoinsItsDocumentFinishes
{
	__block FxGripMemoryHost *host = nil;
	__block id token = nil;
	@autoreleasepool {
		host = [FxGripMemoryHost hostWithNewEffect:FxGripFlushNotingEffect.class];
		sFlushed = host.effect;
		sFlushedAlive = NO;
	}
	NSNotificationCenter *center = (NSNotificationCenter *)host.effect.notifier;
	token = [center addObserverForName:FxGripTileableEffectAddedToDocumentName object:host.effect queue:nil usingBlock:^(NSNotification *note) {
		[host dropEffect];
	}];
	@autoreleasepool {
		// FxPlug calls without a reference of its own, so this call takes none either.
		void *raw = NULL;
		@autoreleasepool {
			raw = (__bridge void *)host.effect;
		}
		((void (*)(void *, SEL))objc_msgSend)(raw, @selector(pluginInstanceAddedToDocument));
		XCTAssertTrue(sFlushedAlive);
	}
	[center removeObserver:token];
	XCTAssertNil(sFlushed);
}

/*! @abstract A reopened effect is released too. */
- (void)testAReopenedEffectIsReleased
{
	__weak FxGripTileableEffect *weakEffect = nil;
	@autoreleasepool {
		FxGripMemoryHost *first = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithEffect:FxGripLifetimeEffect.class reopening:first];
		weakEffect = host.effect;
		XCTAssertNotNil(host.effect[2]);
		[first dropEffect];
		[host dropEffect];
	}
	// The stored menus of a reopened document go to the host on the main queue.
	[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	XCTAssertNil(weakEffect);
}

/*! @abstract An effect that is its own extension does not hold itself, and is still found as one. */
- (void)testAnEffectThatIsItsOwnExtensionIsReleased
{
	__weak FxGripTileableEffect *weakEffect = nil;
	@autoreleasepool {
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripSelfExtendingEffect.class];
		weakEffect = host.effect;
		XCTAssertEqual((id)host.effect.extensions[@"own"], host.effect);
		XCTAssertEqual((id)host.effect[@"own"], host.effect);
		[host dropEffect];
	}
	XCTAssertNil(weakEffect);
}

/*! @abstract The tracker names live effects only. */
- (void)testTheTrackerForgetsAReleasedEffect
{
	FxGripMemoryHost *kept = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
	NSUInteger before = kept.effect.instanceCount;
	XCTAssertGreaterThan(before, 0u);
	@autoreleasepool {
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		XCTAssertEqual(kept.effect.instanceCount, before + 1);
		XCTAssertTrue([kept.effect.instances containsObject:host.effect]);
		[host dropEffect];
	}
	XCTAssertEqual(kept.effect.instanceCount, before);
}

/*! @abstract A parameter, a view, and a creation API that outlive the effect find none, and do not crash. */
- (void)testWhatOutlivesTheEffectFindsNone
{
	FxGripFloatParameter *parameter = nil;
	FxGripCustomCreationAPI_v1 *api = nil;
	FxGripRandomView *view = [[FxGripRandomView alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
	@autoreleasepool {
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		parameter = (id)host.effect[2];
		api = [[FxGripCustomCreationAPI_v1 alloc] initWithEffect:host.effect];
		view.parameterEffect = host.effect;
		XCTAssertNotNil(parameter.effect);
		[host dropEffect];
	}
	XCTAssertNil(parameter.effect);
	XCTAssertNil(api.effect);
	XCTAssertNil(view.parameterEffect);
	XCTAssertNoThrow([parameter flagHidden]);
}

/*! @abstract A host that owns an extension system is released with it. */
- (void)testAnExtensionSystemDoesNotHoldItsHost
{
	FxGripExtensionSystem *system = nil;
	@autoreleasepool {
		FxGripMemoryHost *host = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		system = [[FxGripExtensionSystem alloc] initWithHost:host.effect];
		XCTAssertNotNil(system.host);
		[host dropEffect];
	}
	XCTAssertNil(system.host);
}

/*! @abstract An effect that goes on another thread leaves its views to the main thread. */
- (void)testAnEffectMayGoOnAnotherThread
{
	__block FxGripMemoryHost *host = nil;
	__weak FxGripTileableEffect *weakEffect = nil;
	__weak NSView *weakView = nil;
	@autoreleasepool {
		host = [FxGripMemoryHost hostWithNewEffect:FxGripLifetimeEffect.class];
		weakEffect = host.effect;
		NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
		weakView = view;
		[(FxGripParameter *)host.effect[3] attachCustomView:view];
	}
	XCTestExpectation *gone = [self expectationWithDescription:@"released"];
	dispatch_queue_t queue = dispatch_queue_create("lifetime", DISPATCH_QUEUE_SERIAL);
	dispatch_async(queue, ^{
		@autoreleasepool {
			[host dropEffect];
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			[gone fulfill];
		});
	});
	[self waitForExpectations:@[gone] timeout:5];
	XCTAssertNil(weakEffect);
	XCTAssertNil(weakView);
}

@end
