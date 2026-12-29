// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "Support/AEInterface.h"

#include "Support/FeatureEffects.hpp"

using namespace aegrip;

@interface WindowTests : XCTestCase
@end

@implementation WindowTests {
	AETestHost *_host;
	NSView *_view;
	std::string _identifier;
}

- (void)setUp
{
	_host = [[AETestHost alloc] init];
	_view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
	NSView *view = _view;
	fixtures::onPrepare = [view](InstanceWindow &window, const std::string &) { window.setContentView(retainNativeView((__bridge void *)view)); };
	[self openAtSize:{200, 100}];
}

- (void)tearDown
{
	fixtures::onPrepare = {};
	fixtures::onWindow = {};
	_host = nil;
	_view = nil;
	AEWait();
}

/*! What a click does. The effect says its identifier. */
- (void)openAtSize:(WindowSize)size
{
	std::string *identifier = &_identifier;
	fixtures::onWindow = [size, identifier](ParamChange &change, const EffectWindow &windows) {
		*identifier = change.instance().id();
		return windows.of(*identifier)->present(size);
	};
}

- (InstanceWindow *)window
{
	return fixtures::windows().find(_identifier).get();
}

- (void)testTheHostsWindowHoldsTheContent
{
	[_host addEffect:@"Windowed"];
	auto closed = std::make_shared<int>(0);
	AEClick(_host, 1);
	XCTAssertTrue(self.window->presented());
	self.window->onClosed = [closed] { ++*closed; };
	NSView *view = _view;
	AETestHost *host = _host;
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(view.window != nil); }));
	XCTAssertEqual(view.window, host.window);
	// The host's view is wider than the window the effect asked for.
	XCTAssertTrue(NSEqualRects([view convertRect:view.bounds toView:nil], NSMakeRect(0, 0, 200, 100)));
	XCTAssertTrue(CGSizeEqualToSize(host.largestWindow, CGSizeZero));

	fixtures::onWindow = [](ParamChange &change, const EffectWindow &windows) { return windows.of(change.instance().id())->present({240, 120}, {480, 360}); };
	AEClick(_host, 1);
	XCTAssertTrue(AEWaitUntil(^{ return NSEqualSizes(view.frame.size, host.window.contentView.bounds.size); }));
	XCTAssertEqual(host.largestWindow.width, 480);
	XCTAssertEqual(host.windowsMade, 1);
	[host.window setContentSize:NSMakeSize(300, 200)];
	XCTAssertTrue(NSEqualSizes(view.frame.size, NSMakeSize(300, 200)));

	[host userClosesWindow];
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(*closed == 1); }));
	XCTAssertFalse(self.window->presented());
	XCTAssertEqual(host.windowsClosed, 0);
	AEClick(_host, 1);
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(view.window != nil); }));
	XCTAssertEqual(host.windowsMade, 2);
	XCTAssertTrue(self.window->close());
	XCTAssertNil(view.window);
	XCTAssertEqual(host.windowsClosed, 1);
	AEWait();
	XCTAssertEqual(*closed, 1);
}

- (void)testAWindowOpensAgainFromItsHandlerAndEndsWithTheEffect
{
	AETestHost *host = _host;
	__weak FxGripTileableEffect *kept = nil;
	@autoreleasepool {
		kept = [host addEffect:@"Windowed"];
		AEClick(host, 1);
		InstanceWindow *window = self.window;
		window->onClosed = [window] { XCTAssertTrue(window->present({50, 50}).ok()); };
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.window != nil); }));
		AEWait();
		[host userClosesWindow];
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.window != nil); }));
		XCTAssertEqual(host.windowsMade, 2);
		XCTAssertEqual(NSHeight(host.window.contentView.bounds), 50);
		AEWait();
		XCTAssertEqual(host.windowsClosed, 0);
		XCTAssertNotNil(kept);
		[host.parameters removeAllObjects];
	}
	// The open window does not keep the effect, and closes with it.
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.windowsClosed == 1); }));
	XCTAssertNil(kept);
	XCTAssertNil(_view.window);
	XCTAssertEqual(self.window, nullptr);
	XCTAssertTrue(fixtures::windowedEffects().empty());
}

- (void)testAnEffectThatEndsBeforeTheHostAnswers
{
	AETestHost *host = _host;
	__weak FxGripTileableEffect *kept = nil;
	@autoreleasepool {
		kept = [host addEffect:@"Windowed"];
		AEClick(host, 1);
		[host.parameters removeAllObjects];
	}
	XCTAssertNil(kept);
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.windowsClosed == 1); }));
	XCTAssertEqual(host.windowsMade, 1);
	XCTAssertNil(host.window);
}

- (void)testAnEffectThatEndsOnAnotherThread
{
	AETestHost *host = _host;
	__block FxGripTileableEffect *last = nil;
	__weak FxGripTileableEffect *kept = nil;
	@autoreleasepool {
		last = [host addEffect:@"Windowed"];
		kept = last;
		AEClick(host, 1);
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.window != nil); }));
		AEWait();
		[host.parameters removeAllObjects];
	}
	XCTAssertNotNil(kept);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		@autoreleasepool {
			last = nil;
		}
	});
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.windowsClosed == 1); }));
	XCTAssertNil(kept);
	XCTAssertNil(_view.window);
}

- (void)testAHostWithoutWindows
{
	AEInterface user;
	_host.withoutWindows = YES;
	[_host addEffect:@"Windowed"];
	AEClick(_host, 1);
	XCTAssertFalse(self.window->presented());
	XCTAssertEqual(user.messages, std::vector<std::string>{"Windowed: This host cannot show the plug-in's window"});

	// The next click opens a window that the host refused before.
	_host.withoutWindows = NO;
	_host.refusesWindows = YES;
	AEClick(_host, 1);
	AEWait();
	XCTAssertNil(_host.window);
	_host.refusesWindows = NO;
	AEClick(_host, 1);
	AETestHost *host = _host;
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(host.window != nil); }));
	XCTAssertEqual(user.messages.size(), 1u);
}

- (void)testAHostWithWindowsOfAFixedSize
{
	_host.onlyFixedWindows = YES;
	[_host addEffect:@"Windowed"];
	fixtures::onWindow = [](ParamChange &change, const EffectWindow &windows) { return windows.of(change.instance().id())->present({240, 120}, {480, 360}); };
	AEClick(_host, 1);
	NSView *view = _view;
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(view.window != nil); }));
	XCTAssertTrue(NSEqualSizes(view.frame.size, NSMakeSize(240, 120)));
	XCTAssertTrue(CGSizeEqualToSize(_host.largestWindow, CGSizeZero));
}

- (void)testAWindowOutsideAHookIsRefused
{
	[_host addEffect:@"Windowed"];
	AEClick(_host, 1);
	XCTAssertTrue(self.window->close());
	XCTAssertEqual(self.window->present({50, 50}).code(), ErrorCode::Unsupported);
}

/*! A copy starts under the identifier of its source, and the source keeps what it has. */
- (void)testACopyLeavesTheWindowOfItsSource
{
	__weak FxGripTileableEffect *second = nil;
	AETestHost *host = _host;
	[host addEffect:@"Windowed"];
	AEClick(host, 1);
	NSView *view = _view;
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(view.window != nil); }));
	const std::string source = _identifier;
	@autoreleasepool {
		AETestHost *copy = [host copyOfProject];
		second = [copy openEffect:@"Windowed"];
		XCTAssertEqual(fixtures::windowedEffects().size(), 2u);
		XCTAssertEqual(fixtures::windows().find(source).get(), self.window);
		XCTAssertTrue(self.window->presented());
		fixtures::onPrepare = {};
		AEClick(copy, 1);
		XCTAssertNotEqual(_identifier, source);
		XCTAssertNotEqual(fixtures::windows().find(source), fixtures::windows().find(_identifier));
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(copy.window != nil); }));
		[copy.parameters removeAllObjects];
	}
	AEWait();
	XCTAssertNil(second);
	XCTAssertEqual(fixtures::windowedEffects(), std::vector<std::string>{source});
	XCTAssertEqual(view.window, host.window);
}

/*! A render can ask for the data before the host says that the effect belongs to the document. */
- (void)testAnEffectStartsOnce
{
	@autoreleasepool {
		Class made = [AETestHost classOfEffect:@"Windowed"];
		FxGripTileableEffect *effect = [[made alloc] initWithAPIManager:_host];
		_host.effect = effect;
		NSError *error = nil;
		XCTAssertTrue([effect addParametersWithError:&error]);
		XCTAssertTrue([effect finishInitialSetup:&error]);
		XCTAssertNotNil([_host renderEffect:effect frame:0]);
		[effect pluginInstanceAddedToDocument];
		XCTAssertNotNil([_host renderEffect:effect frame:0]);
		[effect pluginInstanceAddedToDocument];
		XCTAssertEqual(fixtures::windowedEffects().size(), 1u);
		[_host.parameters removeAllObjects];
	}
	AEWait();
	XCTAssertTrue(fixtures::windowedEffects().empty());
}

/*! Final Cut Pro asks for render states while it adds the effect to the document. */
- (void)testStatesAskedForDuringTheStart
{
	Class made = [AETestHost classOfEffect:@"Windowed"];
	AETestHost *host = _host;
	const CMTime time = [host timeOfFrame:0];
	@autoreleasepool {
		FxGripTileableEffect *effect = [[made alloc] initWithAPIManager:host];
		host.effect = effect;
		NSError *error = nil;
		XCTAssertTrue([effect addParametersWithError:&error]);
		XCTAssertTrue([effect finishInitialSetup:&error]);
		dispatch_group_t group = dispatch_group_create();
		auto failures = std::make_shared<std::atomic<int>>(0);
		for (int i = 0; i < 8; ++i) {
			dispatch_group_async(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				for (int j = 0; j < 20; ++j) {
					NSData *state = nil;
					NSError *problem = nil;
					*failures += [effect pluginState:&state atTime:time quality:kFxQuality_HIGH error:&problem] ? 0 : 1;
				}
			});
		}
		[effect pluginInstanceAddedToDocument];
		AEClick(host, 1);
		XCTAssertTrue(AEWaitUntil(^{ return (BOOL)(dispatch_group_wait(group, DISPATCH_TIME_NOW) == 0); }));
		XCTAssertEqual(failures->load(), 0);
		XCTAssertEqual(fixtures::windowedEffects(), std::vector<std::string>{_identifier});
		[host.parameters removeAllObjects];
	}
	XCTAssertTrue(AEWaitUntil(^{ return (BOOL)fixtures::windowedEffects().empty(); }));
}

@end
