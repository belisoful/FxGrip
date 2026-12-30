# Host Window

Manage the plug-in's one host window: request it, install a content view, and track whether it is presented.

## Overview

``FxGripWindow`` is an extension in the notification-driven system described in
<doc:ExtensionArchitecture>. `FxRemoteWindowAPI` limits a plug-in instance to a single
host-created window: repeat requests return the same parent view, and the user can close the
window at any time. The extension owns that lifecycle. It requests the window through the
highest `FxRemoteWindowAPI` version the host vends, installs the content view into the host's
parent view when the window arrives, and tracks whether a window is presented.

The host shows its own affordance for an open plug-in window, the plug-in button near the
title bar, so presenting the window is the only integration a plug-in performs.

The host reply arrives asynchronously. State changes and the completion run on the caller's
thread of the host's reply; present from the main thread.

## Presenting

Two present methods request the window and install `contentView` on arrival:

- `presentWindowOfSize:completion:` → a fixed-size window through `FxRemoteWindowAPI`. The
  completion receives the host's parent view, or nil and an error when the host cannot create
  the window or vends no `FxRemoteWindowAPI`.
- `presentWindowWithMinimumSize:maximumSize:completion:` → a resizable window through
  `FxRemoteWindowAPI_v2`. The host caps the maximum at 80% of its own window. It falls back to
  a fixed-size window of the minimum size when the host vends only v1.

While a window is already presented, the host returns the same parent view.

## Content view

`contentView` is the view installed into the window. Setting a new content view while presented
swaps it in place. The present method decides its size:

- Fixed-size window → the view has the requested size, at the origin of the host's parent view.
- Resizable window → the view fills the host's parent view and follows its size.

The parent view can be larger than a fixed-size request. Final Cut Pro 13.0.1 answers a request for
200 x 200 points with a parent view of 222 x 200 that reaches 11 points past the window's right edge.
A view that fills that parent is stretched and cut off.

Final Cut Pro also gives the parent view the size of the first view in it. A completion that adds its
own views to the parent adds the largest one first. A view with an empty frame in first place can
leave the window blank.

A custom parameter's view can be the content: create it with `createViewForParameterID:`. The host
redraws only the parameter's view in the inspector. The view in the window adopts
``FxGripCustomViewDataDelegate`` and redraws in `updateFromCustomData:`, which FxGrip calls for both
views when the value changes in the inspector or through Undo.

No host tells a plug-in that the playhead moved. While the window is open, the extension looks at the
host's time ten times a second. At a new time, each parameter with a view in the window hands its views the
value there, so a control in the window follows keyframes. The parameter's class turns this off with
``FxGripParameter-class/viewShowsStoredValue``.

## Closing

- `closeWindow` → asks the host to close the window through `FxRemoteWindowAPI_v3` and returns
  `YES` when the request was made. A host that vends only v1 or v2 cannot close the window
  programmatically; the method clears the extension's state and returns `NO`, and the user
  closes the window.
- `closeHandler` → runs on the main thread after the user closes the window. The host does not
  notify the plug-in of it. The extension sees its view leave the window and clears the presented
  state first, so the next present request starts clean. `closeWindow` does not run the handler.
- `noteWindowClosed` → clears the presented state without a request to the host.

```objc
self.windowExtension.closeHandler = ^{
    [weakSelf stopPreview];
};
```

`windowParentView` is the host's parent view, nil when no window is presented, and
`isWindowPresented` reports the presented state.

## Topics

### Extension

- ``FxGripWindow``
- <doc:ExtensionArchitecture>

### The extension key

- ``FxGripWindowExtensionKey``
