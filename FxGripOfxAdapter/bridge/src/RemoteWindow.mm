// SPDX-License-Identifier: MIT
// Copyright © 2026 Belisoful
#import "RemoteWindow.h"
#import "FxGripOfxEffect.h"
#import "FxPlugHost.h"

#import <FxGrip/FxGrip.h>

#import <objc/runtime.h>

#include <algorithm>
#include <mutex>
#include <utility>

/*! Holds the content inside the host's view. It leaves the host's window when the user closes that one, and
    FxPlug reports the close in no other way. */
@interface FxGripOfxWindowView : NSView
@property (copy, nullable) void (^left)(void);
@end

@implementation FxGripOfxWindowView
{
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

OFXGRIP_NAMESPACE_BEGIN
namespace bridge {
namespace {

/*! The effect whose window's handler runs, which can present again outside a callback. */
__weak id<FxGripEffectHost> s_closing = nil;

/*! Writes a message about the host once in this process. */
void logOnce(std::once_flag& flag, LogService& log, LogLevel level, const std::string& message)
{
	std::call_once(flag, [&] { log.log(level, message); });
}

/*! What the host's answers share with the window. Main thread only. */
struct WindowState {
	__weak id<FxGripEffectHost> effect{nil};
	/*! The host's side. It is held here, because a window also closes when its effect goes away. */
	id<FxRemoteWindowAPI> fixed{nil};
	id<FxRemoteWindowAPI_v2> resizable{nil};
	id<FxRemoteWindowAPI_v3> closing{nil};
	LogService* log{nullptr};
	FxGripOfxWindowView *view{nil};
	WindowSize size;
	std::optional<WindowSize> maximumSize;
	std::function<void()> closed;
	/*! The window went away, for the effect or for the user. */
	bool ended{false};
	bool opened{false};

	/*! FxPlug's parent view can be larger than a window of a fixed size, so the content keeps its own. */
	void place(NSView *parent)
	{
		if (maximumSize) {
			view.frame = parent.bounds;
			view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		} else {
			view.frame = NSMakeRect(0, 0, size.width, size.height);
			view.autoresizingMask = NSViewNotSizable;
		}
	}

	void closeHostWindow()
	{
		[view removeFromSuperview];
		if (closing != nil) {
			[closing closeRemoteWindow];
		} else if (opened) {
			static std::once_flag once;
			logOnce(once, *log, LogLevel::Warning, "This host closes no plug-in window, so an empty one stays until the user closes it");
		}
	}

	void answer(NSView *parent, NSError *error)
	{
		if (ended) {
			// The effect closed the window before the host had made it.
			if (parent != nil) {
				opened = true;
				closeHostWindow();
			}
			return;
		}
		if (parent == nil) {
			log->warning("The host made no window: " + std::string(error.localizedDescription.UTF8String ?: "no reason given"));
			return;
		}
		opened = true;
		place(parent);
		if (view.superview != parent) {
			[parent addSubview:view];
		}
	}
};

class RemoteWindow final : public NativeWindow {
public:
	RemoteWindow(const WindowRequest& request, id<FxGripEffectHost> effect, LogService& log, std::function<void()> closed) : state_(std::make_shared<WindowState>())
	{
		state_->effect = effect;
		const id<FxGripAPIAccessing> api = effect.apiManager;
		state_->fixed = api.remoteWindowAPIv1_Raw;
		state_->resizable = api.remoteWindowAPIv2_Raw;
		state_->closing = api.remoteWindowAPIv3_Raw;
		state_->log = &log;
		state_->size = request.size;
		state_->maximumSize = request.maximumSize;
		state_->closed = std::move(closed);
		state_->view = [[FxGripOfxWindowView alloc] initWithFrame:NSMakeRect(0, 0, request.size.width, request.size.height)];
		std::weak_ptr<WindowState> weak = state_;
		state_->view.left = ^{
			// The view also leaves while the host moves it, so the answer waits until that ended.
			dispatch_async(dispatch_get_main_queue(), ^{
				const std::shared_ptr<WindowState> state = weak.lock();
				if (!state || state->ended || state->view.window != nil) {
					return;
				}
				state->ended = true;
				const std::function<void()> handler = std::exchange(state->closed, nullptr);
				if (handler) {
					const id<FxGripEffectHost> before = s_closing;
					s_closing = state->effect;
					handler();
					s_closing = before;
				}
			});
		};
		static std::once_flag once;
		logOnce(once, log, LogLevel::Info, "FxPlug names the plug-in's window, so the title \"" + request.title + "\" is not shown");
	}

	~RemoteWindow() override
	{
		std::shared_ptr<WindowState> state = state_;
		const dispatch_block_t end = ^{
			if (!std::exchange(state->ended, true) && state->opened) {
				state->closeHostWindow();
			}
			state->closed = nullptr;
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
		std::shared_ptr<WindowState> state = state_;
		const auto reply = ^(NSView *parent, NSError *error) {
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
			static std::once_flag once;
			logOnce(once, *state->log, LogLevel::Warning, "This host makes plug-in windows of a fixed size alone");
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
		NSView *next = (__bridge NSView *)view.get();
		for (NSView *old in [state_->view.subviews copy]) {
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

std::unique_ptr<NativeWindow> makeRemoteWindow(const WindowRequest& request, std::function<void()> closed)
{
	const CallScope* scope = CallScope::current();
	const id<FxGripEffectHost> effect = scope != nullptr && scope->host != nullptr ? scope->host->effect() : s_closing;
	NativeSlot *slot = effect != nil ? FxGripOfxSlotOfClass(object_getClass(effect)) : nullptr;
	if (slot == nullptr || effect.apiManager.remoteWindowAPIv1_Raw == nil) {
		return nullptr;
	}
	return std::make_unique<RemoteWindow>(request, effect, slot->log(), std::move(closed));
}

}  // namespace bridge
OFXGRIP_NAMESPACE_END
