# ML Clip

Save a generated clip's location with its effect, so a ready clip survives a reopen.

## Overview

``FxGripMLClip`` is an extension in the notification-driven system described in
<doc:ExtensionArchitecture>. ``FxGripMLVideoEffect`` loads it. The effect owns the clip, and the
extension mirrors the clip's URL into a hidden custom parameter (`kFxParameterId_MLClip`). The
parameter's value is a dictionary with the URL string under `kFxGripMLClipKey_URL`. The dictionary
is empty without a clip.

The document holds the clip's location. The movie stays where the backend wrote it.

## What it observes

- Add parameters → registers the hidden MLClip custom parameter. It carries no state, is never
  presented or animated, and stays out of presets.
- Added to document → reads the value and makes the clip ready. A duplicated instance runs the same
  pass. An effect that already began, cancelled, or reset a generation keeps its own state.
- Flush → writes a clip that an earlier write could not store.

## When the clip is written

The effect calls `saveClip` after each state move, before generationStateDidChange. The write runs
on the thread that moved the state, inside a ``FxGripOOBParameterAccess`` context.

- Ready → the clip's URL is written.
- Generating → nothing is written, so the document keeps the previous clip.
- Failed, cancelled, or reset → the stored URL is removed.

No lock is held across a host call. A clip that changes during a write is written next.

## Topics

### Extension

- ``FxGripMLClip``
- ``kFxGripMLClipKey_URL``
- ``FxGripCustomExtension``
- <doc:Inference>
- <doc:ExtensionArchitecture>
