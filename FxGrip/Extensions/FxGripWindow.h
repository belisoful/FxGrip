/*!
	@file       FxGripWindow.h
	@copyright  Copyright © 2024 Belisoful All rights reserved.
	@author     belisoful
	@date       2026-09-06
	@header     FxGripWindow
	@abstract   The extension that manages the plug-in's one host window.
	@discussion Introduced in FxGrip 0.1.0. FxRemoteWindowAPI limits a plug-in instance to a single
	            host-created window. This extension requests the window through the highest API
	            version the host vends, installs the content view when the window arrives, and
	            tracks whether a window is presented.
*/

#ifndef FxGripWindow_h
#define FxGripWindow_h

#import <AppKit/AppKit.h>
#import <FxGrip/FxGripExtension.h>
#import <FxGrip/FxGripTileableEffect.h>

NS_ASSUME_NONNULL_BEGIN

/*! The registry key under which the effect stores the window extension. */
extern NSString * const FxGripWindowExtensionKey;

/*!
	@class      FxGripWindow
	@abstract   The extension that manages the plug-in's one host window.
	@discussion Introduced in FxGrip 0.1.0. FxRemoteWindowAPI limits a plug-in instance to a single
				host-created window: repeat requests return the same parent view, and the user can
				close the window at any time. This extension owns that lifecycle. It requests the
				window through the highest FxRemoteWindowAPI version the host vends, installs the
				content view into the host's parent view when the window arrives, and tracks
				whether a window is presented.

	The host shows its own affordance for an open plug-in window (the plug-in button
	near the title bar), so presenting the window is the only integration a plug-in
	performs.

	No host tells a plug-in that the playhead moved. While the window is open, the
	extension looks at the host's time ten times a second. At a new time, each
	parameter with a view in the window hands its views the value there, through
	updateFromCustomData:.

	The reply from the host arrives asynchronously. State changes and the completion
	run on the caller's thread of the host's reply; present from the main thread.
*/
@interface FxGripWindow : FxGripExtension

/*! The host's parent view for the plug-in's window; nil when no window is presented. */
@property (readonly, nullable, nonatomic) NSView *windowParentView;

/*! YES from a successful presentation until the window closes, by closeWindow or by the user, or a present fails. */
@property (readonly, nonatomic, getter=isWindowPresented) BOOL windowPresented;

/*! The view installed into the window. Setting while presented swaps it in place. It has the requested size in a
	fixed-size window and fills the host's parent view in a resizable one. */
@property (readwrite, strong, nullable, nonatomic) NSView *contentView;

/*! Runs on the main thread after the user closes the window. The extension has cleared its state by then, so a new
	present request starts clean. closeWindow and noteWindowClosed do not run it. */
@property (readwrite, copy, nullable, nonatomic) void (^closeHandler)(void);

/*!
	@method     presentWindowOfSize:completion:
	@abstract   Requests the host window at a fixed content size; installs contentView on arrival.
	@discussion Completion receives the host's parent view, or nil and an error when the host
				cannot create the window or no FxRemoteWindowAPI is vended. While a window is
				already presented, the host returns the same parent view.

	contentView gets contentSize at the parent view's origin and keeps it. The parent view can be larger than
	contentSize: Final Cut Pro 13.0.1 answers a request for 200 x 200 points with one 222 points wide.
*/
- (void)presentWindowOfSize:(CGSize)contentSize
				 completion:(void (^ _Nullable)(NSView * _Nullable parentView, NSError * _Nullable error))completion;

/*!
	@method     presentWindowWithMinimumSize:maximumSize:completion:
	@abstract   Requests a resizable host window; installs contentView on arrival.
	@discussion Uses FxRemoteWindowAPI_v2. The host caps the maximum at 80% of its own window.
				contentView fills the host's parent view and follows its size.
				Falls back to a fixed-size window of minContentSize when the host vends only v1.
*/
- (void)presentWindowWithMinimumSize:(CGSize)minContentSize
						 maximumSize:(CGSize)maxContentSize
						  completion:(void (^ _Nullable)(NSView * _Nullable parentView, NSError * _Nullable error))completion;

/*!
	@method     closeWindow
	@abstract   Asks the host to close the window; returns YES when the request was made.
	@discussion Uses FxRemoteWindowAPI_v3. A host that vends only v1 or v2 cannot close the
				window programmatically; the method clears the extension's state and returns NO,
				and the user closes the window.
*/
- (BOOL)closeWindow;

/*!
	@method     noteWindowClosed
	@abstract   Clears the presented state of a window that is closed.
	@discussion The host does not notify the plug-in when the user closes the window. The extension
				sees its view leave the window, calls this method, and runs closeHandler. Calling it
				while the window is presented only clears state.
*/
- (void)noteWindowClosed;

@end


/*!
	@abstract	Reaches the window extension from the effect.
	@discussion	Introduced in FxGrip 0.1.0. The category answers the loaded ``FxGripWindow``
				extension and the convenience that reports whether one is loaded, so a plug-in
				presents a window without holding the extension itself.
*/
@interface FxGripTileableEffect (Window)

/*! The loaded FxGripWindow extension; nil when none is loaded. */
@property (readonly, nullable, nonatomic) FxGripWindow *windowExtension;

/*! YES when an FxGripWindow extension is loaded. */
@property (readonly, nonatomic) BOOL hasWindowExtension;

/*! A new window extension for the effect's loadExtensions override. */
- (FxGripWindow *)newWindowExtension;

@end

NS_ASSUME_NONNULL_END

#endif /* FxGripWindow_h */
