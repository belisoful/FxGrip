// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#include "RemoteWindow.hpp"

#import "FxGripAEEffect.h"
#include "Module.hpp"

#include <aegrip/ae/host/SystemServices.hpp>

#include <algorithm>
#include <utility>

/*! Holds the content inside the host's view. It leaves the host's window when the user closes that one, and
	FxPlug reports the close in no other way. */
@interface FxGripAEWindowView : NSView
@property (copy, nullable) void (^left)(void);
@end

@implementation FxGripAEWindowView {
	BOOL _shown;
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	const BOOL left = _shown && self.window == nil;
	_shown = self.window != nil;
	if (left && self.left != nil) {
		self.left();
	}
}

@end

AEGRIP_NAMESPACE_BEGIN

namespace fxplug {

namespace {

thread_local const WindowOwner* currentOwner = nullptr;

/*! What the host's answers share with the window. Main thread only. */
struct WindowState {
	__weak FxGripAEEffect* effect{nil};
	/*! The host's side. It is held here, because a window also closes when its effect goes away. */
	id<FxRemoteWindowAPI> fixed{nil};
	id<FxRemoteWindowAPI_v2> resizable{nil};
	id<FxRemoteWindowAPI_v3> closing{nil};
	FxGripAEWindowView* view{nil};
	WindowSize size;
	std::optional<WindowSize> maximumSize;
	std::function<void()> closed;
	/*! The window went away, for the effect or for the user. */
	bool ended{false};
	bool opened{false};

	/*! FxPlug's parent view can be larger than a window of a fixed size, so the content keeps its own. */
	void place(NSView* parent) const
	{
		if (maximumSize) {
			view.frame = parent.bounds;
			view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		} else {
			view.frame = NSMakeRect(0, 0, size.width, size.height);
			view.autoresizingMask = NSViewNotSizable;
		}
	}

	void closeHostWindow() const
	{
		[view removeFromSuperview];
		if (closing != nil) {
			[closing closeRemoteWindow];
		} else {
			logOnce("This application closes no plug-in window, so an empty one stays until the user closes it.");
		}
	}

	void answer(NSView* parent, NSError* error)
	{
		if (ended) {
			// The effect closed the window before the host had made it.
			if (parent != nil && !std::exchange(opened, true)) {
				closeHostWindow();
			}
			return;
		}
		if (parent == nil) {
			systemLog().warning("The application made no window for the plug-in. " + fromNSString(error.localizedDescription));
			return;
		}
		opened = true;
		place(parent);
		if (view.superview != parent) {
			[parent addSubview:view];
		}
	}

	/*! The view has left the host's window for good. */
	void userClosed()
	{
		if (ended || view.window != nil) {
			return;
		}
		ended = true;
		if (const std::function<void()> handler = std::exchange(closed, nullptr)) {
			const WindowOwner owner(effect);
			handler();
		}
	}
};

class RemoteWindow final : public NativeWindow {
public:
	RemoteWindow(const WindowRequest& request, FxGripAEEffect* effect, std::function<void()> closed) : state_(std::make_shared<WindowState>())
	{
		const id<FxGripAPIAccessing> apis = effect.apiManager;
		state_->effect = effect;
		state_->fixed = apis.remoteWindowAPIv1_Raw;
		state_->resizable = apis.remoteWindowAPIv2_Raw;
		state_->closing = apis.remoteWindowAPIv3_Raw;
		state_->size = request.size;
		state_->maximumSize = request.maximumSize;
		state_->closed = std::move(closed);
		state_->view = [[FxGripAEWindowView alloc] initWithFrame:NSMakeRect(0, 0, request.size.width, request.size.height)];
		const std::weak_ptr<WindowState> weak = state_;
		state_->view.left = ^{
			// The view also leaves while the host moves it, so the answer waits until that ended.
			dispatch_async(dispatch_get_main_queue(), ^{
				if (const std::shared_ptr<WindowState> state = weak.lock()) {
					state->userClosed();
				}
			});
		};
		logOnce("FxPlug names a plug-in's window, so the title \"" + request.title + "\" is not shown.");
	}

	~RemoteWindow() override
	{
		const std::shared_ptr<WindowState> state = state_;
		const dispatch_block_t end = ^{
			state->closed = nullptr;
			if (!std::exchange(state->ended, true) && state->opened) {
				state->closeHostWindow();
			}
		};
		if (NSThread.isMainThread) {
			end();
		} else {
			dispatch_async(dispatch_get_main_queue(), end);
		}
	}

	void show() override
	{
		// The host answers with the same view as long as the window is open.
		const std::shared_ptr<WindowState> state = state_;
		const auto reply = ^(NSView* parent, NSError* error) {
			if (NSThread.isMainThread) {
				state->answer(parent, error);
			} else {
				dispatch_async(dispatch_get_main_queue(), ^{
					state->answer(parent, error);
				});
			}
		};
		const CGSize size = CGSizeMake(state->size.width, state->size.height);
		if (state->maximumSize && state->resizable != nil) {
			[state->resizable remoteWindowWithMinimumSize:size maximumSize:CGSizeMake(std::max(size.width, state->maximumSize->width), std::max(size.height, state->maximumSize->height)) reply:reply];
			return;
		}
		if (state->maximumSize) {
			logOnce("This application makes plug-in windows of a fixed size only.");
			state->maximumSize = std::nullopt;
		}
		[state->fixed remoteWindowOfSize:size reply:reply];
	}

	void resize(const WindowSize& size, const std::optional<WindowSize>& maximumSize) override
	{
		// `show` follows, and asks for the new sizes.
		state_->size = size;
		state_->maximumSize = maximumSize;
	}

	void* parentView() const noexcept override { return (__bridge void*)state_->view; }

	void setContent(NativeView view) override
	{
		NSView* next = (__bridge NSView*)view.get();
		for (NSView* old in [state_->view.subviews copy]) {
			if (old != next) {
				[old removeFromSuperview];
			}
		}
		if (next == nil) {
			return;
		}
		next.frame = state_->view.bounds;
		next.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		if (next.superview != state_->view) {
			[state_->view addSubview:next];
		}
	}

private:
	std::shared_ptr<WindowState> state_;
};

}  // namespace

WindowOwner::WindowOwner(FxGripAEEffect* effect) noexcept : effect_(effect), former_(std::exchange(currentOwner, this)) {}

WindowOwner::~WindowOwner()
{
	currentOwner = former_;
}

void registerRemoteWindows() noexcept
{
	setNativeWindowFactory(makeRemoteWindow);
}

std::unique_ptr<NativeWindow> makeRemoteWindow(const WindowRequest& request, std::function<void()> closed)
{
	FxGripAEEffect* effect = currentOwner == nullptr ? nil : currentOwner->effect_;
	if (effect == nil) {
		logOnce("FxPlug makes a window for an applied effect, so one that is asked for outside the effect's hooks is refused.");
		return nullptr;
	}
	if (effect.apiManager.remoteWindowAPIv1_Raw == nil) {
		logOnce(effect.declaration->descriptor().name + ": this application makes no windows for plug-ins, so the effect's window is refused.");
		return nullptr;
	}
	return std::make_unique<RemoteWindow>(request, effect, std::move(closed));
}

}  // namespace fxplug

AEGRIP_NAMESPACE_END
