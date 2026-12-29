# Adapters for OfxGrip and AEGrip

Date: 2026-12-28. The developer asked for adapters for native OfxGrip and native AEGrip plug-ins, and for
each example of `OfxGrip-Examples` and `AEGrip-Examples` twice: on its adapter, and written directly on
FxGrip. `OfxGrip/Docs/Layering.md` sets what an adapter is.

## What an adapter is

An adapter lets an effect written for a sibling library run in Final Cut Pro and Motion.

- It lives in this repository, on FxGrip's public API. FxGrip does not depend on it.
- It never links or includes a checkout of the sibling. It holds copies of the sibling's files that name no
  host, at a pinned commit.
- It has its own code for everything that names a host.
- It promises the sibling's concepts and saved formats. It keeps the sibling's namespace and header paths, so
  most effects compile unchanged, but that is not a promise.
- The two adapters never include each other.
- A need that FxGrip's public API cannot meet is a gap in FxGrip. It is recorded, and FxGrip gets the feature.

## Targets

| Target | Folder | Contents |
| --- | --- | --- |
| `FxGripOfxAdapter` | `FxGripOfxAdapter/` | Static library, C++20 and Objective-C++ |
| `FxGripOfxAdapterTests` | `FxGripOfxAdapterTests/` | XCTest, against `FxPlugStub` |
| `FxGripAEAdapter` | `FxGripAEAdapter/` | Static library, C++20 and Objective-C++ |
| `FxGripAEAdapterTests` | `FxGripAEAdapterTests/` | XCTest, against `FxPlugStub` |

The folders are synchronized groups, so a new file needs no change of the project. In each adapter:

| Folder | Contents |
| --- | --- |
| `include/`, `src/` | The sibling's host-free files, byte for byte, at their own paths |
| `external/` | The headers those files need (`metal-cpp`, `slang-prelude`) |
| `bridge/` | FxGrip's own code. A header of the sibling that names a host is replaced here at the same path, and `bridge/include` comes first in the search paths |
| `import.json` | The sibling's commit, and the list of files |

`Scripts/import-adapter-files.py` copies the listed files, and `check` fails where a copy differs.

## Lowering to FxPlug

| Concept | On FxPlug |
| --- | --- |
| An effect class | An Objective-C class derived from `FxGripTileableEffect` or `FxGripTileableGenerator`, made by the registration macro of the adapter |
| Parameters | FxGrip parameters. An identifier is the declared one, or a stable hash of the name. It never changes between runs |
| The snapshot a render reads | Taken in `pluginState:`, encoded, and carried as FxGrip's plug-in state. A render reads nothing else |
| Frames at other times, second layers | `FxImageTileRequest`, named before the render from the effect's own hooks |
| CPU pixels | `FxGripTilePixels`: 32-bit float RGBA, premultiplied, bottom row first |
| Kernels | The effect's Slang kernel through its Metal build. The pixels are the buffer of `FxGripTilePixels` |
| Regions | `destinationImageRect:` and `sourceTileRect:`, with the host's pixel transform applied |
| On-screen controls | FxGrip's on-screen control classes, drawn and hit-tested by the sibling's overlay code |
| Data of an applied effect | FxGrip's parameter data |

A feature that FxPlug has no form for is reported in the log and in the adapter's list of omissions. It is
never dropped silently.

## OfxGrip

An OfxGrip effect runs as a filter or a generator. These parts of its native model have another form on
FxPlug, or none. The adapter writes a line into the log for each one that an effect uses.

| OfxGrip | On FxPlug |
| --- | --- |
| Several contexts | One. The first that the effect has of filter, general, transition, retimer, paint, generator |
| Transition | A filter with an image well `SourceTo` and a slider `Transition` |
| Retimer | A slider `Source Time`, in frames. The host does not drive the speed |
| Images asked for inside a render | A trial render on the CPU with small images records what is read. An effect without a CPU render gets the current frame alone |
| Defaults that depend on the image size | Placed for 1920 x 1080. The size is known from the first render on |
| Analysis | The change ends, FxPlug sends the frames, and the change runs a second time on a worker thread that waits for each frame. One pass for each change |
| Tool windows | The host makes the window (`FxRemoteWindowAPI`) and names it |
| Hidden older major versions | Listed beside the current one |
| Hints, parameter pages, clip preferences that change, persistent messages, `abort` | None |

## AEGrip

An AEGrip effect runs as a filter. These parts of its native model have another form on FxPlug, or none. The
adapter writes a line into the log for each one that an effect uses.

| AEGrip | On FxPlug |
| --- | --- |
| `EffectWindow`, `InstanceWindow` | The host makes the window (`FxRemoteWindowAPI`), and the content goes into its view. The host names the window, so the title is not shown. Without the interface `present` returns `Unsupported`. A window opens only from a hook of its effect, or from the handler of its close. The host's first interface has windows of a fixed size only |
| `Analysis` | Refused with `Unsupported` for every frame but the one the last render read. FxPlug sends the frames of an analysis after the click, and AEGrip's pass reads them inside it. The stored records stay as they were. An analysis of the shown frame alone works |
| `ParamChange::readInput` | The frame the last render read. Any other one is `Unsupported` |
| Progress windows | None. The work runs without one, and the user cannot cancel it |
| `Inference`, `GeneratedClips` | Complete. The host does not say when it drops a frame, so a model's run is never cancelled by the host |
| `PhysicsBake` | Complete. The next change of a parameter that notifies saves the steps, as in After Effects |
| `Space`, `SceneReading` | Complete. The host's camera and lights take the place of the composition's where the host has `Fx3DAPI_v5` and `FxLightingAPI_v3`. Elsewhere the effect has no switch for them |
| `effectStarts`, `externalDependencies`, the options dialog | Refused or not asked |

## Commits

One worktree holds the work of all parts. Each part changes its own folders only.
