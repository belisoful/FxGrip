/*!
	@file       FxGripWindow.m
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripWindow
	@abstract   Implements the single host-window management extension.
	@discussion Introduced in FxGrip 0.1.0. The extension requests the host window through the highest
	            FxRemoteWindowAPI version available, falling back to an earlier version's behavior
	            when a later one is not vended. The host reply arrives asynchronously; state changes
	            and the completion run on the reply's thread.
*/

#import "FxGripWindow.h"
#import "FxGripTileableEffect.h"
#import "FxGripTileableEffect+Extensions.h"
#import "FxGripAPIAccessing.h"
#import "FxGripErrors.h"
#import "FxGrip_ARC.h"

NSString * const FxGripWindowExtensionKey = @"FxGripWindow";

/*! An invisible view in the host's parent view that reports when it leaves the window. It takes no clicks. */
@interface FxGripWindowWatcher : NSView
@property (copy, nullable, nonatomic) void (^leftWindowHandler)(FxGripWindowWatcher *watcher);
@end

@implementation FxGripWindowWatcher
{
	BOOL _wasInWindow;
}

- (void)dealloc
{
	NARC_RELEASE(_leftWindowHandler);
	SUPER_DEALLOC();
}

- (nullable NSView *)hitTest:(NSPoint)point
{
	return nil;
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	BOOL left = _wasInWindow && self.window == nil;
	_wasInWindow = self.window != nil;
	if (left && self.leftWindowHandler != nil) {
		self.leftWindowHandler(self);
	}
}

@end


/*!
	@abstract	The extension that manages the plug-in's one host window.
	@discussion	Introduced in FxGrip 0.1.0. The extension owns the parent view, the content view, and
				the presented state.
*/
@implementation FxGripWindow
{
	NSView *_windowParentView;
	NSView *_contentView;
	BOOL _windowPresented;
	CGSize _fixedContentSize;	// zero in a resizable window
	FxGripWindowWatcher *_watcher;
}

@synthesize closeHandler = _closeHandler;

- (NSString *)extKey
{
	return FxGripWindowExtensionKey;
}

- (void)dealloc
{
	NARC_RELEASE(_windowParentView);
	NARC_RELEASE(_contentView);
	NARC_RELEASE(_closeHandler);
	NARC_RELEASE(_watcher);
	SUPER_DEALLOC();
}

#pragma mark State

- (NSView *)windowParentView
{
	return _windowParentView;
}

- (BOOL)isWindowPresented
{
	return _windowPresented;
}

- (NSView *)contentView
{
	return _contentView;
}

- (void)setContentView:(nullable NSView *)contentView
{
	if (_contentView == contentView) {
		return;
	}
	[_contentView removeFromSuperview];
	NARC_RELEASE(_contentView);
	_contentView = NARC_RETAIN(contentView);
	if (_windowPresented && _windowParentView != nil) {
		[self installContentView];
	}
}

/*! Adds the content view to the host's parent view: at the requested size in a fixed-size window, filling the parent
	in a resizable one. The host can hand out a parent view larger than the request, which also reaches past the
	window's edge. Final Cut Pro gives its parent view the size of the first view in it, so the content goes below
	the watcher. */
- (void)installContentView
{
	if (_contentView == nil || _windowParentView == nil) {
		return;
	}
	[self layOutContentView:_contentView];
	if (_contentView.superview == _windowParentView) {
		return;
	}
	if (_watcher != nil && _watcher.superview == _windowParentView) {
		[_windowParentView addSubview:_contentView positioned:NSWindowBelow relativeTo:_watcher];
	} else {
		[_windowParentView addSubview:_contentView];
	}
}

/*! Gives a view the content's place in the parent view: the requested size, or all of a resizable parent. */
- (void)layOutContentView:(NSView *)view
{
	if (CGSizeEqualToSize(_fixedContentSize, CGSizeZero)) {
		view.frame = _windowParentView.bounds;
		view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	} else {
		view.frame = NSMakeRect(0.0, 0.0, _fixedContentSize.width, _fixedContentSize.height);
		view.autoresizingMask = NSViewNotSizable;
	}
}

#pragma mark The close of the window

/*! Watches the parent view leave its window, which is all a plug-in sees when the user closes it. The watcher has the
	content's size, for the host that takes the parent's size from it when there is no content. */
- (void)watchParentView
{
	if (_watcher.superview == _windowParentView && _windowParentView != nil) {
		[self layOutContentView:_watcher];
		return;
	}
	[self stopWatching];
	if (_windowParentView == nil) {
		return;
	}
	_watcher = [[FxGripWindowWatcher alloc] initWithFrame:NSZeroRect];
	__weak typeof(self) weakSelf = self;
	_watcher.leftWindowHandler = ^(FxGripWindowWatcher *watcher) {
		// A host can move its view from one window to another, so the check waits until the move is over.
		dispatch_async(dispatch_get_main_queue(), ^{
			[weakSelf watcherDidLeaveWindow:watcher];
		});
	};
	[self layOutContentView:_watcher];
	[_windowParentView addSubview:_watcher];
}

- (void)stopWatching
{
	_watcher.leftWindowHandler = nil;
	[_watcher removeFromSuperview];
	NARC_RELEASE(_watcher);
	_watcher = nil;
}

- (void)watcherDidLeaveWindow:(FxGripWindowWatcher *)watcher
{
	// The host brought the view back, or the plug-in has a new window.
	if (watcher.window != nil || (_watcher != nil && _watcher != watcher)) {
		return;
	}
	[self noteWindowClosed];
	if (_closeHandler != nil) {
		_closeHandler();
	}
}

#pragma mark Presentation

/*! The host's window reply: records the parent and the fixed content size, installs the content, and runs the completion. */
- (void)acceptParentView:(nullable NSView *)parentView
		fixedContentSize:(CGSize)fixedContentSize
				   error:(nullable NSError *)error
			  completion:(void (^ _Nullable)(NSView * _Nullable, NSError * _Nullable))completion
{
	NSView *retained = NARC_RETAIN(parentView);
	NARC_RELEASE(_windowParentView);
	_windowParentView = retained;
	_windowPresented = (parentView != nil);
	_fixedContentSize = fixedContentSize;
	if (_windowPresented) {
		[self installContentView];
	}
	if (completion != NULL) {
		completion(parentView, error);
	}
	[self watchParentView];
}

- (nullable NSError *)noWindowAPIError
{
	return [NSError errorWithDomain:FxGripPlugErrorDomain
							   code:kFxGripError_WindowAPIUnavailable
						   userInfo:@{ NSLocalizedDescriptionKey:
										   @"the host does not vend FxRemoteWindowAPI" }];
}

/*! @abstract Requests a fixed-size host window through FxRemoteWindowAPI and installs the content on arrival. */
- (void)presentWindowOfSize:(CGSize)contentSize
				 completion:(void (^ _Nullable)(NSView * _Nullable, NSError * _Nullable))completion
{
	id<FxRemoteWindowAPI> api = self.effect.apiManager.remoteWindowAPIv1;
	if (api == nil) {
		[self acceptParentView:nil fixedContentSize:CGSizeZero error:[self noWindowAPIError] completion:completion];
		return;
	}
	[api remoteWindowOfSize:contentSize
					  reply:^(NSView *parentView, NSError *error) {
		[self acceptParentView:parentView fixedContentSize:contentSize error:error completion:completion];
	}];
}

/*! @abstract Requests a resizable host window through FxRemoteWindowAPI_v2, or falls back to a fixed size. */
- (void)presentWindowWithMinimumSize:(CGSize)minContentSize
						 maximumSize:(CGSize)maxContentSize
						  completion:(void (^ _Nullable)(NSView * _Nullable, NSError * _Nullable))completion
{
	id<FxRemoteWindowAPI_v2> api = self.effect.apiManager.remoteWindowAPIv2;
	if (api == nil) {
		[self presentWindowOfSize:minContentSize completion:completion];
		return;
	}
	[api remoteWindowWithMinimumSize:minContentSize
						 maximumSize:maxContentSize
							   reply:^(NSView *parentView, NSError *error) {
		[self acceptParentView:parentView fixedContentSize:CGSizeZero error:error completion:completion];
	}];
}

/*! @abstract Clears state and asks the host to close the window through FxRemoteWindowAPI_v3; returns whether the request was made. */
- (BOOL)closeWindow
{
	id<FxRemoteWindowAPI_v3> api = self.effect.apiManager.remoteWindowAPIv3;
	[self noteWindowClosed];
	if (api == nil) {
		return NO;
	}
	[api closeRemoteWindow];
	return YES;
}

/*! @abstract Removes the content view and clears the presented state of a window that is closed. */
- (void)noteWindowClosed
{
	[self stopWatching];
	[_contentView removeFromSuperview];
	NARC_RELEASE(_windowParentView);
	_windowParentView = nil;
	_windowPresented = NO;
}

@end


/*!
	@abstract	The effect-side accessors for the window extension.
	@discussion	Introduced in FxGrip 0.1.0. windowExtension resolves the loaded extension.
*/
@implementation FxGripTileableEffect (Window)

- (nullable FxGripWindow *)windowExtension
{
	return (FxGripWindow *)[self extensionForClass:FxGripWindow.class];
}

- (BOOL)hasWindowExtension
{
	return [self extensionForClass:FxGripWindow.class] != nil;
}

- (nonnull FxGripWindow *)newWindowExtension
{
	return [FxGripWindow.alloc init];
}

@end
