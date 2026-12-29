/*!
	@file       FxGripColorWellTests.m
	@copyright  Copyright © 2026 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-12-28
	@header     FxGripColorWellTests
	@abstract   Tests the color well's parameter access and its Undo group.
	@discussion Introduced in FxGrip 0.1.0. The tests send the well's action as the color panel does. They
	            do not open the panel, which needs a host.
*/

#import <XCTest/XCTest.h>
#import "FxGripParameterClassTestSupport.h"
#import <FxGrip/FxGripColorWell.h>

/*! Records the action and Undo calls in one list. */
@interface FxGripColorWellTestHostAPI : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *calls;
@end

@implementation FxGripColorWellTestHostAPI

- (instancetype)init
{
	self = [super init];
	if (self != nil) {
		_calls = [NSMutableArray array];
	}
	return self;
}

- (CMTime)currentTime
{
	return FxGripParamClassTestTime(45, 30);
}

- (void)startAction:(id)sender
{
	[self.calls addObject:@"start"];
}

- (void)endAction:(id)sender
{
	[self.calls addObject:@"end"];
}

- (BOOL)startUndoGroup:(NSString *)name
{
	[self.calls addObject:[@"group " stringByAppendingString:name]];
	return YES;
}

- (BOOL)endUndoGroup
{
	[self.calls addObject:@"end group"];
	return YES;
}

@end

@interface FxGripColorWellTestAPIManager : FxGripParamClassTestAPIManager
@property (nonatomic, strong) FxGripColorWellTestHostAPI *customParameterActionAPIv4;
@end

@implementation FxGripColorWellTestAPIManager
@end

@interface FxGripColorWellTests : XCTestCase
@property (nonatomic, strong) FxGripColorWellTestHostAPI *host;
@property (nonatomic, strong) FxGripColorWellTestAPIManager *manager;
@property (nonatomic, strong) FxGripParamClassTestEffect *effect;
@property (nonatomic, strong) FxGripColorWell *well;
@end

@implementation FxGripColorWellTests

- (void)setUp
{
	[super setUp];
	// A control sends its action through the application object.
	[NSApplication sharedApplication];
	self.host = [[FxGripColorWellTestHostAPI alloc] init];
	self.manager = [[FxGripColorWellTestAPIManager alloc] init];
	self.manager.customParameterActionAPIv4 = self.host;
	self.manager.undoAPIv1 = self.host;
	self.effect = [[FxGripParamClassTestEffect alloc] init];
	self.effect.apiManager = self.manager;
	self.well = [[FxGripColorWell alloc] initWithFrame:NSMakeRect(0, 0, 40, 40)];
	self.well.effect = (id)self.effect;
	FxGripColorWellTestHostAPI *host = self.host;
	self.well.changeHandler = ^(NSColor *color, CMTime time) {
		[host.calls addObject:[NSString stringWithFormat:@"color %.2f %.2f %.2f at %lld",
							   color.redComponent, color.greenComponent, color.blueComponent, time.value]];
	};
}

- (void)pickRed:(double)red
{
	self.well.color = [NSColor colorWithSRGBRed:red green:0.5 blue:0.25 alpha:1.0];
	[self.well sendAction:self.well.action to:self.well.target];
}

/*! @abstract Each color is written inside its own action, and the colors of one edit share an Undo group. */
- (void)testADragIsOneUndoGroup
{
	[self pickRed:0.5];
	[self pickRed:1.0];
	NSArray<NSString *> *drag = @[
		@"start", @"group Change Color", @"color 0.50 0.50 0.25 at 45", @"end",
		@"start", @"color 1.00 0.50 0.25 at 45", @"end",
	];
	XCTAssertEqualObjects(self.host.calls, drag);

	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10.0];
	while (![self.host.calls containsObject:@"end group"] && deadline.timeIntervalSinceNow > 0.0) {
		[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
	}
	NSArray<NSString *> *ending = @[ @"start", @"end group", @"end" ];
	XCTAssertEqualObjects(self.host.calls, [drag arrayByAddingObjectsFromArray:ending], @"a quiet panel ends the edit");

	self.well.undoName = @"Tint";
	[self pickRed:0.0];
	XCTAssertTrue([self.host.calls containsObject:@"group Tint"], @"the next edit is a group of its own");
	[self.well deactivate];
	XCTAssertEqualObjects(self.host.calls.lastObject, @"end");
	XCTAssertEqualObjects(self.host.calls[self.host.calls.count - 2], @"end group", @"a deactivated well ends its edit");
}

/*! @abstract A well that leaves its window ends the edit it is in. */
- (void)testAWellThatLeavesItsWindowEndsItsEdit
{
	NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 40, 40)
												   styleMask:NSWindowStyleMaskBorderless
													 backing:NSBackingStoreBuffered
													   defer:YES];
	window.releasedWhenClosed = NO;
	[window.contentView addSubview:self.well];
	[self pickRed:0.5];
	[self.well removeFromSuperview];
	XCTAssertTrue([self.host.calls containsObject:@"end group"]);
}

/*! @abstract A host without the Undo API gets the writes alone, and a well without an effect writes nothing. */
- (void)testTheWellWritesWithoutTheUndoAPIAndStopsWithoutAnEffect
{
	self.manager.undoAPIv1 = nil;
	[self pickRed:0.5];
	NSArray<NSString *> *write = @[ @"start", @"color 0.50 0.50 0.25 at 45", @"end" ];
	XCTAssertEqualObjects(self.host.calls, write);
	[self.well deactivate];
	XCTAssertEqualObjects(self.host.calls, write);

	self.well.effect = nil;
	[self pickRed:1.0];
	XCTAssertEqualObjects(self.host.calls, write);
}

@end
