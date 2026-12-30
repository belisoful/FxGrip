/*!
	@file       FxGripWindowTests.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripWindowTests
	@abstract   Unit tests for the FxGripWindow remote-window extension lifecycle.
	@discussion Introduced in FxGrip 0.1.0. Stubbed FxRemoteWindowAPI versions reply synchronously with a staged parent view or error, so no waiting is needed. The tests cover the host reply, content-view installation, size and swapping, the v2 ranged-size present with its v1 fixed-size fallback, the v3 close with its no-v3 behavior, and the closed-window reset.
*/

#import <XCTest/XCTest.h>
#import <FxGrip/FxGripWindow.h>
#import <FxGrip/FxGripErrors.h>
#import <FxGrip/FxGripExtension.h>
#import <FxGrip/FxGripTileableEffect.h>

static NSView *FxGripWindowTestView(void)
{
	return [[NSClassFromString(@"NSView") alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
}

#pragma mark - Stubs

/*! A remote-window API stub: replies synchronously with a staged parent view or error, and
	counts calls. Which protocol versions it admits to is configured per test. */
@interface FxGripWindowStubAPI : NSObject
@property (nonatomic, strong, nullable) NSView *stagedParentView;
@property (nonatomic, strong, nullable) NSError *stagedError;
@property (nonatomic, assign) NSUInteger fixedRequests;
@property (nonatomic, assign) NSUInteger rangedRequests;
@property (nonatomic, assign) NSUInteger closeRequests;
@property (nonatomic, assign) CGSize lastMinSize;
@property (nonatomic, assign) CGSize lastMaxSize;
@end

@implementation FxGripWindowStubAPI

- (void)remoteWindowOfSize:(CGSize)contentSize reply:(void (^)(NSView *, NSError *))reply
{
	self.fixedRequests += 1;
	self.lastMinSize = contentSize;
	reply(self.stagedParentView, self.stagedError);
}

- (void)remoteWindowWithMinimumSize:(CGSize)minContentSize
						maximumSize:(CGSize)maxContentSize
							  reply:(void (^)(NSView *, NSError *))reply
{
	self.rangedRequests += 1;
	self.lastMinSize = minContentSize;
	self.lastMaxSize = maxContentSize;
	reply(self.stagedParentView, self.stagedError);
}

- (void)closeRemoteWindow
{
	self.closeRequests += 1;
}

@end

/*! The API-manager stub: vends the window stub at the versions a test enables. */
@interface FxGripWindowStubAPIManager : NSObject
@property (nonatomic, strong, nullable) FxGripWindowStubAPI *windowAPI;
@property (nonatomic, assign) BOOL vendsV2;
@property (nonatomic, assign) BOOL vendsV3;
@end

@implementation FxGripWindowStubAPIManager
- (id)remoteWindowAPIv1 { return self.windowAPI; }
- (id)remoteWindowAPIv2 { return self.vendsV2 ? self.windowAPI : nil; }
- (id)customParameterActionAPIv4 { return nil; }
- (id)remoteWindowAPIv3 { return self.vendsV3 ? self.windowAPI : nil; }
@end

/*! The effect stub: only the apiManager the extension reaches. */
@interface FxGripWindowStubEffect : NSObject
@property (nonatomic, strong) FxGripWindowStubAPIManager *manager;
@end

@implementation FxGripWindowStubEffect

- (id)effectBase
{
	// The stub plays the full effect; rich reads route back to it, as the old cast did.
	return self;
}

- (id)apiManager { return self.manager; }
@end

#pragma mark - Tests

/*! A real effect that installs the window extension. */
@interface FxGripWindowTestHostEffect : FxGripTileableEffect
@end

@implementation FxGripWindowTestHostEffect

- (NSMutableArray<id<FxGripExtension>> *)loadExtensions
{
	NSMutableArray<id<FxGripExtension>> *extensions = [super loadExtensions];
	[extensions addObject:(id<FxGripExtension>)[self newWindowExtension]];
	return extensions;
}

@end

/*! A real effect that installs no window extension. */
@interface FxGripWindowTestPlainEffect : FxGripTileableEffect
@end

@implementation FxGripWindowTestPlainEffect
@end

@interface FxGripWindowTests : XCTestCase
@property (nonatomic, strong) FxGripWindow *window;
@property (nonatomic, strong) FxGripWindowStubEffect *effect;
@property (nonatomic, strong) FxGripWindowStubAPI *api;
@end

@implementation FxGripWindowTests

- (void)setUp
{
	[super setUp];
	self.api = [FxGripWindowStubAPI new];
	self.effect = [FxGripWindowStubEffect new];
	self.effect.manager = [FxGripWindowStubAPIManager new];
	self.effect.manager.windowAPI = self.api;
	self.window = [FxGripWindow new];
	[self.window extLoadWithEffect:(id)self.effect];
}

- (void)tearDown
{
	self.window = nil;
	[super tearDown];
}

/*! @abstract The extension key equals the shared FxGripWindow extension key constant. */
- (void)testTheExtensionKeyIsStable
{
	XCTAssertEqualObjects(self.window.extKey, FxGripWindowExtensionKey);
	XCTAssertEqualObjects(FxGripWindowExtensionKey, @"FxGripWindow");
}

/*! @abstract Presenting stores the host parent view, installs the content view in it, and reports presented. */
- (void)testPresentingStoresTheParentAndInstallsTheContent
{
	NSView *parent = FxGripWindowTestView();
	NSView *content = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	self.window.contentView = content;

	__block NSView *repliedParent = nil;
	[self.window presentWindowOfSize:CGSizeMake(320, 200)
						  completion:^(NSView *parentView, NSError *error) {
		repliedParent = parentView;
	}];

	XCTAssertTrue(self.window.isWindowPresented);
	XCTAssertEqual(self.window.windowParentView, parent);
	XCTAssertEqual(repliedParent, parent);
	XCTAssertEqual(content.superview, parent);
	XCTAssertEqual(self.api.fixedRequests, 1u);
}

/*! @abstract A failed presentation reports the host error and leaves the window closed with no parent view. */
- (void)testAFailedPresentationReportsTheErrorAndStaysClosed
{
	self.api.stagedError = [NSError errorWithDomain:@"test" code:7 userInfo:nil];

	__block NSError *replied = nil;
	[self.window presentWindowOfSize:CGSizeMake(320, 200)
						  completion:^(NSView *parentView, NSError *error) {
		replied = error;
	}];

	XCTAssertFalse(self.window.isWindowPresented);
	XCTAssertNil(self.window.windowParentView);
	XCTAssertEqual(replied.code, 7);
}

/*! @abstract Presenting with no remote-window API fails with the window-API-unavailable error and stays closed. */
- (void)testPresentingWithoutTheAPIFailsWithTheWindowError
{
	self.effect.manager.windowAPI = nil;

	__block NSError *replied = nil;
	[self.window presentWindowOfSize:CGSizeMake(320, 200)
						  completion:^(NSView *parentView, NSError *error) {
		replied = error;
	}];

	XCTAssertFalse(self.window.isWindowPresented);
	XCTAssertEqual(replied.code, kFxGripError_WindowAPIUnavailable);
}

/*! @abstract A ranged present uses the v2 minimum/maximum-size API when the host vends v2. */
- (void)testARangedPresentUsesV2WhenVended
{
	self.effect.manager.vendsV2 = YES;
	self.api.stagedParentView = FxGripWindowTestView();

	[self.window presentWindowWithMinimumSize:CGSizeMake(200, 100)
								  maximumSize:CGSizeMake(800, 600)
								   completion:nil];

	XCTAssertEqual(self.api.rangedRequests, 1u);
	XCTAssertEqual(self.api.fixedRequests, 0u);
	XCTAssertEqualWithAccuracy(self.api.lastMaxSize.width, 800, 1e-9);
	XCTAssertTrue(self.window.isWindowPresented);
}

/*! @abstract A ranged present falls back to a fixed v1 window at the minimum size when the host does not vend v2. */
- (void)testARangedPresentFallsBackToAFixedV1Window
{
	self.effect.manager.vendsV2 = NO;
	self.api.stagedParentView = FxGripWindowTestView();

	[self.window presentWindowWithMinimumSize:CGSizeMake(200, 100)
								  maximumSize:CGSizeMake(800, 600)
								   completion:nil];

	XCTAssertEqual(self.api.rangedRequests, 0u);
	XCTAssertEqual(self.api.fixedRequests, 1u, @"v1 fallback at the minimum size");
	XCTAssertEqualWithAccuracy(self.api.lastMinSize.width, 200, 1e-9);
}

/*! @abstract Setting the content view while presented removes the old content and installs the new one in the parent. */
- (void)testSettingTheContentViewWhilePresentedSwapsIt
{
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	NSView *first = FxGripWindowTestView();
	self.window.contentView = first;
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	XCTAssertEqual(first.superview, parent);

	NSView *second = FxGripWindowTestView();
	self.window.contentView = second;
	XCTAssertNil(first.superview, @"the old content leaves the window");
	XCTAssertEqual(second.superview, parent, @"the new content installs in place");
}

/*! @abstract Closing calls the v3 close API, clears the presented state and parent, and removes the content view. */
- (void)testCloseUsesV3AndClearsState
{
	self.effect.manager.vendsV3 = YES;
	self.api.stagedParentView = FxGripWindowTestView();
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];

	XCTAssertTrue([self.window closeWindow]);
	XCTAssertEqual(self.api.closeRequests, 1u);
	XCTAssertFalse(self.window.isWindowPresented);
	XCTAssertNil(self.window.windowParentView);
	XCTAssertNil(content.superview);
}

/*! @abstract Closing without a v3 API clears the presented state and returns NO without calling the host. */
- (void)testCloseWithoutV3ClearsStateAndReturnsNO
{
	self.effect.manager.vendsV3 = NO;
	self.api.stagedParentView = FxGripWindowTestView();
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];

	XCTAssertFalse([self.window closeWindow]);
	XCTAssertEqual(self.api.closeRequests, 0u);
	XCTAssertFalse(self.window.isWindowPresented, @"state clears even when the host cannot close");
}

/*! @abstract noteWindowClosed clears the presented state and parent view so a later present starts fresh. */
- (void)testNoteWindowClosedResetsForTheNextPresent
{
	self.api.stagedParentView = FxGripWindowTestView();
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	XCTAssertTrue(self.window.isWindowPresented);

	[self.window noteWindowClosed];
	XCTAssertFalse(self.window.isWindowPresented);
	XCTAssertNil(self.window.windowParentView);
}

#pragma mark A close by the user

/*! Runs the main queue until what it holds now is done. */
- (void)drainTheMainQueue
{
	XCTestExpectation *drained = [self expectationWithDescription:@"the main queue"];
	dispatch_async(dispatch_get_main_queue(), ^{
		[drained fulfill];
	});
	[self waitForExpectations:@[ drained ] timeout:5.0];
}

/*! A window that is not on screen, with the host's parent view in it. */
- (NSWindow *)hostWindowWithParent:(NSView *)parent
{
	NSWindow *hostWindow = [[NSClassFromString(@"NSWindow") alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200) styleMask:NSWindowStyleMaskBorderless
																				 backing:NSBackingStoreBuffered defer:YES];
	hostWindow.releasedWhenClosed = NO;
	[hostWindow.contentView addSubview:parent];
	return hostWindow;
}

/*! @abstract When the host's view leaves its window, the state clears and the close handler runs once. */
- (void)testAWindowTheUserClosesRunsTheCloseHandler
{
	NSView *parent = FxGripWindowTestView();
	NSWindow *hostWindow = [self hostWindowWithParent:parent];
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;
	__block NSUInteger closed = 0;
	__weak FxGripWindow *window = self.window;
	self.window.closeHandler = ^{
		XCTAssertFalse(window.isWindowPresented);
		closed += 1;
	};
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];

	[parent removeFromSuperview];
	XCTAssertEqual(closed, (NSUInteger)0, @"the view may be on its way to another window");
	[self drainTheMainQueue];
	XCTAssertEqual(closed, (NSUInteger)1);
	XCTAssertNil(self.window.windowParentView);
	XCTAssertNil(content.superview);

	// Presented again, and closed after its content already noted the close, as the preset browser does.
	[hostWindow.contentView addSubview:parent];
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	XCTAssertTrue(self.window.isWindowPresented);
	[parent removeFromSuperview];
	[self.window noteWindowClosed];
	[self drainTheMainQueue];
	XCTAssertEqual(closed, (NSUInteger)2);
}

/*! @abstract A move to another window, a close by the plug-in, and a noted close do not run the close handler. */
- (void)testOnlyTheUserRunsTheCloseHandler
{
	NSView *parent = FxGripWindowTestView();
	NSWindow *hostWindow = [self hostWindowWithParent:parent];
	NSWindow *otherWindow = [self hostWindowWithParent:FxGripWindowTestView()];
	self.api.stagedParentView = parent;
	self.effect.manager.vendsV3 = YES;
	__block NSUInteger closed = 0;
	self.window.closeHandler = ^{
		closed += 1;
	};

	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	[parent removeFromSuperview];
	[otherWindow.contentView addSubview:parent];
	[self drainTheMainQueue];
	XCTAssertTrue(self.window.isWindowPresented);

	[self.window closeWindow];
	[parent removeFromSuperview];
	[self drainTheMainQueue];
	[hostWindow.contentView addSubview:parent];
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	[self.window noteWindowClosed];
	[parent removeFromSuperview];
	[self drainTheMainQueue];
	XCTAssertEqual(closed, (NSUInteger)0);
}

#pragma mark The content view

/*! @abstract The content view reads back what was set and setting the same view again is a no-op. */
- (void)testTheContentViewReadsBackAndIgnoresARepeatedSet
{
	XCTAssertNil(self.window.contentView);

	NSView *view = FxGripWindowTestView();
	self.window.contentView = view;
	XCTAssertEqual(self.window.contentView, view);

	self.window.contentView = view;
	XCTAssertEqual(self.window.contentView, view, @"setting the same view changes nothing");
}

/*! @abstract Clearing the content view while presented removes it from the host's parent view. */
- (void)testClearingTheContentViewWhilePresentedRemovesItFromTheParent
{
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;
	[self.window presentWindowOfSize:CGSizeMake(320, 200) completion:nil];
	XCTAssertEqualObjects(content.superview, parent);

	self.window.contentView = nil;

	XCTAssertNil(self.window.contentView);
	XCTAssertNil(content.superview, @"the outgoing view leaves the host's parent view");
	XCTAssertFalse([parent.subviews containsObject:content]);
}

#pragma mark The size of the content view

/*! @abstract In a fixed-size window the content view has the requested size, also when the host's parent view is larger. */
- (void)testAFixedWindowKeepsTheRequestedContentSize
{
	NSView *parent = FxGripWindowTestView();
	parent.frame = NSMakeRect(11, 0, 222, 200);
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 200, 200)), @"%@", NSStringFromRect(content.frame));

	[parent setFrameSize:NSMakeSize(400, 300)];
	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 200, 200)), @"%@", NSStringFromRect(content.frame));
}

/*! @abstract A content view set while a fixed-size window is presented has the requested size too. */
- (void)testASwappedContentViewKeepsTheRequestedSize
{
	NSView *parent = FxGripWindowTestView();
	parent.frame = NSMakeRect(11, 0, 222, 200);
	self.api.stagedParentView = parent;
	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];

	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;

	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 200, 200)), @"%@", NSStringFromRect(content.frame));
}

/*! @abstract The fixed window that replaces a ranged one on a v1 host has the minimum size. */
- (void)testTheV1FallbackKeepsTheMinimumContentSize
{
	self.effect.manager.vendsV2 = NO;
	NSView *parent = FxGripWindowTestView();
	parent.frame = NSMakeRect(11, 0, 222, 100);
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;

	[self.window presentWindowWithMinimumSize:CGSizeMake(200, 100)
								  maximumSize:CGSizeMake(800, 600)
								   completion:nil];

	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 200, 100)), @"%@", NSStringFromRect(content.frame));
}

/*! @abstract In a resizable window the content view fills the host's parent view and follows its size, also after a fixed-size present. */
- (void)testAResizableWindowFillsAndFollowsTheParent
{
	self.effect.manager.vendsV2 = YES;
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;
	[self.window presentWindowOfSize:CGSizeMake(200, 100) completion:nil];

	[self.window presentWindowWithMinimumSize:CGSizeMake(200, 100)
								  maximumSize:CGSizeMake(800, 600)
								   completion:nil];
	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 320, 200)), @"%@", NSStringFromRect(content.frame));

	[parent setFrameSize:NSMakeSize(500, 400)];
	XCTAssertTrue(NSEqualRects(content.frame, NSMakeRect(0, 0, 500, 400)), @"%@", NSStringFromRect(content.frame));
}

#pragma mark The first view in the host's parent view

/*! @abstract The content is the first view in the parent, because Final Cut Pro gives the parent the size of that view. */
- (void)testTheContentIsTheFirstViewInTheParent
{
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	NSView *content = FxGripWindowTestView();
	self.window.contentView = content;

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	XCTAssertEqual(parent.subviews.firstObject, content);

	NSView *swapped = FxGripWindowTestView();
	self.window.contentView = swapped;
	XCTAssertEqual(parent.subviews.firstObject, swapped);

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	XCTAssertEqual(parent.subviews.firstObject, swapped);
}

/*! @abstract A view that the completion adds itself is the first view in the parent too. */
- (void)testAViewAddedByTheCompletionIsTheFirstView
{
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	NSView *added = FxGripWindowTestView();

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:^(NSView *parentView, NSError *error) {
		[parentView addSubview:added];
	}];
	XCTAssertEqual(parent.subviews.firstObject, added);
}

/*! @abstract Without content, no view in the parent is empty and none takes a click. */
- (void)testAWindowWithoutContentKeepsItsSizeAndItsClicks
{
	self.effect.manager.vendsV2 = YES;
	NSView *parent = FxGripWindowTestView();
	parent.frame = NSMakeRect(0, 0, 222, 200);
	self.api.stagedParentView = parent;

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:nil];
	XCTAssertTrue(NSEqualSizes(parent.subviews.firstObject.frame.size, NSMakeSize(200, 200)));
	XCTAssertEqual([parent hitTest:NSMakePoint(50, 50)], parent);

	[self.window noteWindowClosed];
	[self.window presentWindowWithMinimumSize:CGSizeMake(200, 100) maximumSize:CGSizeMake(800, 600) completion:nil];
	[parent setFrameSize:NSMakeSize(500, 400)];
	XCTAssertTrue(NSEqualSizes(parent.subviews.firstObject.frame.size, NSMakeSize(500, 400)));
}

/*! @abstract A completion that closes the window leaves nothing in the host's parent view. */
- (void)testACompletionThatClosesTheWindowLeavesTheParentEmpty
{
	NSView *parent = FxGripWindowTestView();
	self.api.stagedParentView = parent;
	self.window.contentView = FxGripWindowTestView();
	__weak FxGripWindow *window = self.window;

	[self.window presentWindowOfSize:CGSizeMake(200, 200) completion:^(NSView *parentView, NSError *error) {
		[window noteWindowClosed];
	}];
	XCTAssertEqual(parent.subviews.count, (NSUInteger)0);
}

#pragma mark The effect-side accessors

/*! @abstract An effect that installs the window extension resolves it and reports it present. */
- (void)testAnEffectThatInstallsTheWindowExtensionResolvesIt
{
	FxGripWindowTestHostEffect *effect = [FxGripWindowTestHostEffect.alloc initWithAPIManager:(id _Nonnull)nil];

	XCTAssertTrue(effect.hasWindowExtension);
	XCTAssertNotNil(effect.windowExtension);
	XCTAssertTrue([[effect newWindowExtension] isKindOfClass:FxGripWindow.class]);
}

/*! @abstract An effect that installs no window extension reports none. */
- (void)testAnEffectWithoutTheWindowExtensionReportsNone
{
	FxGripWindowTestPlainEffect *effect = [FxGripWindowTestPlainEffect.alloc initWithAPIManager:(id _Nonnull)nil];

	XCTAssertFalse(effect.hasWindowExtension);
	XCTAssertNil(effect.windowExtension);
}

@end
