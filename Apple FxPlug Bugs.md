# Apple FxPlug Bugs

Bugs in Apple's FxPlug that work on FxGrip finds: in the framework, in the way Final Cut Pro and Motion host plug-ins, in the headers, and in the SDK's example projects. Each entry names the FxPlug version the bug is found in and the version that fixes it.

- Missing features are in [Apple FxPlug Requests](Apple%20FxPlug%20Requests.md).
- The changes in each SDK, and the fixes Apple announces, are in the [FxPlug SDK Change Log](agents/FxPlug_ChangeLog.md).

## Versions

A plug-in is built with the SDK and runs against the FxPlug that its host carries. The two versions can differ, so an entry on host behavior names both.

| FxPlug | Where it is found |
|---|---|
| 4.3.5 | FxPlug SDK 4.3.5: framework, headers, and examples |
| 4.3.6 | The FxPlug framework inside Final Cut Pro 13.0.1 and Motion 7.0 |

The oldest SDK available for comparison is 4.3.3. "4.3.3 to 4.3.5" means that the faulty header or example text is the same in all three SDKs. It says nothing about versions before 4.3.3.

## Index

**Fixed in** is empty while the bug is open.

| ID | Bug | Area | Found in | Fixed in |
|---|---|---|---|---|
| [FXB-001](#fxb-001) | `transform3DPoint:` ignores z when element [2][2] is 0 | Framework | 4.3.5, 4.3.6 | |
| [FXB-002](#fxb-002) | A project API request can deadlock Final Cut Pro | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-003](#fxb-003) | A parameter read while an instance joins its document can deadlock Final Cut Pro | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-004](#fxb-004) | A duplicated effect is never told that it is in the document | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-005](#fxb-005) | A 3D filter's layer transform is applied twice | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-006](#fxb-006) | The layer matrix of a clip without 3D placement has no depth | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-007](#fxb-007) | A custom value that cannot be read reports success | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-008](#fxb-008) | The default for `PixelTransformSupport` is not the documented one | Motion, header | 4.3.5 SDK, 4.3.6 host | |
| [FXB-009](#fxb-009) | The documented image origins do not match the images | Header | 4.3.3 to 4.3.5 | |
| [FXB-010](#fxb-010) | Two error codes have no documentation | Header | 4.3.3 to 4.3.5 | |
| [FXB-011](#fxb-011) | FxBrightnessAnalysis reads outside its results | Example | 4.3.3 to 4.3.5 | |
| [FXB-012](#fxb-012) | FxBrightnessAnalysis can measure red alone | Example | 4.3.3 to 4.3.5 | |
| [FXB-013](#fxb-013) | FxGradientCheckerboard requests an undefined depth | Example | 4.3.3 to 4.3.5 | |
| [FXB-014](#fxb-014) | FxPictureInPicture stretches its overlay at a tile's edge | Example | 4.3.3 to 4.3.5 | |
| [FXB-015](#fxb-015) | FxShape draws shapes away from their controls | Example | 4.3.3 to 4.3.5 | |
| [FXB-016](#fxb-016) | FxSimpleColorCorrector sends the playhead to infinity | Example | 4.3.3 to 4.3.5 | |
| [FXB-017](#fxb-017) | FxSimpleColorCorrector converts a click in the wrong direction | Example | 4.3.3 to 4.3.5 | |
| [FXB-018](#fxb-018) | FxTemporalBlur darkens opaque footage | Example | 4.3.3 to 4.3.5 | |
| [FXB-019](#fxb-019) | FxTemporalBlur draws black near the end of a clip | Example | 4.3.3 to 4.3.5 | |
| [FXB-020](#fxb-020) | FxTimeCodeGenerator cuts off or stretches its text | Example | 4.3.5 | |
| [FXB-021](#fxb-021) | FxTimeCodeGenerator multiplies its colors by alpha twice | Example | 4.3.5 | |
| [FXB-022](#fxb-022) | FxTimeCodeGenerator leaks a color for each text it draws | Example | 4.3.5 | |
| [FXB-023](#fxb-023) | FxTimeCodeGenerator marks drop frame at rates that have none | Example | 4.3.5 | |
| [FXB-024](#fxb-024) | The dynamic parameter API is missing while an instance joins its document | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-025](#fxb-025) | A popup menu loses the entries set at run time, and keeps the selection | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-026](#fxb-026) | A linear image names a gamma-encoded color space | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-027](#fxb-027) | A plug-in window's parent view reaches past the window | Final Cut Pro, Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-028](#fxb-028) | FxSimpleColorCorrector puts the knob beside the click in its window | Example | 4.3.5 | |
| [FXB-029](#fxb-029) | The end of a parameter group takes the parameter ID 9998 | Framework | 4.3.5, 4.3.6 | |
| [FXB-030](#fxb-030) | A refused parameter can crash the plug-in later | Framework | 4.3.6 | |
| [FXB-031](#fxb-031) | A slider whose default is outside its range is dropped without a word | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-032](#fxb-032) | The layer matrix loses the layer's position when a project window gains or loses focus | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-033](#fxb-033) | The parameter setting API is missing while an instance joins its document | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-034](#fxb-034) | Parameters cannot be read while the frames of an analysis arrive | Motion | 4.3.5 SDK, 4.3.6 host | |
| [FXB-035](#fxb-035) | An effect can be released while one of its callbacks runs | Framework | 4.3.6 | |
| [FXB-036](#fxb-036) | A plug-in window takes its size from the first view in it | Final Cut Pro | 4.3.5 SDK, 4.3.6 host | |
| [FXB-037](#fxb-037) | The current time is an old one for an effect that is not selected | Motion | 4.3.5 SDK, 4.3.6 host | |

[Unconfirmed](#unconfirmed) lists behavior that needs a test before it counts as a bug.

## Framework and hosts

### FXB-001

**`transform3DPoint:` ignores z when element [2][2] is 0**

- Found in: FxPlug 4.3.5 (SDK) and 4.3.6 (Final Cut Pro 13.0.1, Motion 7.0)
- Fixed in: open
- Expected: `-[FxMatrix44 transform3DPoint:]` multiplies the point by the whole matrix.
- Actual: when element [2][2] is exactly 0, the point's z does not contribute to x, y, or w. A quarter turn about the y axis is such a matrix.
- Reproduce: transform (4, 6, 2) by the rows (0 0 1 0), (0 1 0 0), (-1 0 0 0), (0 0 0 1). The result is (0, 6, -4). The correct result is (2, 6, -4).
- Workaround: read the elements with `matrix` and multiply in the plug-in.
- Evidence: a small program linked to each of the three frameworks, 2026-12-26.

### FXB-002

**A project API request can deadlock Final Cut Pro**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `documentID:error:` and `projectAspectRatio:error:` are safe in `pluginInstanceAddedToDocument`. The header says that the API objects work as expected there.
- Actual: Final Cut Pro answers both requests on the plug-in's connection queue and waits there for its library lock. Every later request from the plug-in queues behind the first. When the library is about to be written, as during an FCPXML import, the plug-in's `pluginState:` can wait for a parameter read that never arrives. Final Cut Pro stops responding and must be force quit.
- Reproduce: call `documentID:error:` in `pluginInstanceAddedToDocument`, read a parameter in `pluginState:`, and import an FCPXML document that holds the effect. The hang depends on timing: one import in two hung.
- Workaround: do not send either request while instances load. To identify the host, use its bundle identifier.
- Evidence: samples of both processes during the hang, 2026-12-25. FxGrip avoids the request since `6991834`.

### FXB-003

**A parameter read while an instance joins its document can deadlock Final Cut Pro**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: a parameter read in `pluginInstanceAddedToDocument` returns without depending on the application's main thread.
- Actual: the read is answered only when the main thread is free. Final Cut Pro meanwhile asks the same instance for `pluginState:` on another thread. A plug-in that holds a lock across the read, and needs the lock in `pluginState:`, closes a cycle with the main thread. Final Cut Pro stops responding and must be force quit.
- Reproduce: take a lock in `pluginInstanceAddedToDocument`, read a custom parameter under it, take the same lock in `pluginState:`, and import several FCPXML documents that hold the effect in quick succession. Seen once in six imports.
- Workaround: hold no lock across a host call.
- Evidence: samples of both processes during the hang, 2026-12-25. The same six imports ran without a hang after FxGrip `c83c8f2`.

### FXB-004

**A duplicated effect is never told that it is in the document**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the header says that `pluginInstanceAddedToDocument` is called when a new instance is created.
- Actual: after Edit > Duplicate, the copy receives `initWithAPIManager:` and `properties:error:`, and then `pluginState:`. It receives neither `addParametersWithError:` nor `pluginInstanceAddedToDocument`. Its parameters hold the copied values.
- Reproduce: log the four methods, apply the effect to a layer in Motion, and duplicate the layer.
- Workaround: treat the first other callback as the moment the instance joins the document.
- Evidence: live test, 2026-12-24. Final Cut Pro is not tested.

### FXB-005

**A 3D filter's layer transform is applied twice**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: a filter that sets `kFxPropertyKey_DrawsInScreenSpace` draws a finished frame, which the host shows as it is.
- Actual: Motion passes the filter the untransformed layer and asks for the full frame. It then applies the layer's 3D transform to that frame again. This happens with the settings of Apple's own Fx3DBox example and with `kFxPixelTransform_ScaleTranslate`.
- Reproduce: apply such a filter to a layer that is turned in 3D, and draw with the matrices of `Fx3DAPI_v5`.
- Workaround: report `kFxPixelTransform_Full`. The frame is then shown once. The source arrives already in perspective, and the destination image is larger than the frame, so the plug-in has to account for both.
- Evidence: live test with plain FxPlug filters, 2026-12-26. FxGrip's 3D effects do this since `fe5d843`.

### FXB-006

**The layer matrix of a clip without 3D placement has no depth**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `layerMatrixAtTime:error:` returns the layer's model matrix, which can be inverted and which places 3D objects relative to the layer.
- Actual: for a layer that is not placed in 3D, the depth row of the matrix is all zero, and its w row has a small value (about -0.000647) in the z column. The matrix cannot be inverted, and objects placed with it are flat.
- Reproduce: log the matrix from a filter with `kFxPropertyKey_DrawsInScreenSpace` and full pixel transforms, in a Motion template on an ordinary clip.
- Also in: Motion 7.0 (FxPlug 4.3.6), for a layer in a 2D group. The depth column is (0, 0, 0, -0.000863).
- Workaround: detect the zero row. For the layer's own picture, use only the x, y, and translation columns. No workaround gives the missing depth back. For 3D objects placed relative to the layer, put a depth axis of the length of the x axis in the column.
- Evidence: live tests, 2026-12-26 and 2026-12-28.

### FXB-007

**A custom value that cannot be read reports success**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `getCustomParameterValue:fromParameter:atTime:` returns NO when it cannot give the value.
- Actual: when `classesForCustomParameterID:` does not name the classes in the value, the write succeeds and the read returns YES with a nil value. Nothing is logged in the plug-in. The value is saved: a build that names the classes reads it from the same library.
- Reproduce: store a dictionary in a custom parameter, return nil from `classesForCustomParameterID:`, and read the parameter.
- Workaround: name every class in the value, for hidden parameters too, and treat YES with a nil value as a failure.
- Evidence: three builds of one probe on one library, 2026-12-26.

### FXB-008

**The default for `PixelTransformSupport` is not the documented one**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `FxTypes.h` says that `kFxPropertyKey_PixelTransformSupport` defaults to `kFxPixelTransform_ScaleTranslate`.
- Actual: Motion treats a missing key as scale only.
- Reproduce: leave the key out of the properties dictionary, and compare the pixel transforms with those of a build that states `kFxPixelTransform_ScaleTranslate`.
- Workaround: always state the key.
- Evidence: live test, 2026-12-24. Final Cut Pro is not tested.

### FXB-024

**The dynamic parameter API is missing while an instance joins its document**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the header says that the API objects work when the host calls `pluginInstanceAddedToDocument`.
- Actual: inside that call `apiForProtocol:` returns nil for `FxDynamicParameterAPI_v3`, also between `startAction:` and `endAction:`. The retrieval API works there.
- Reproduce: open a project with the effect, and ask for the API inside `pluginInstanceAddedToDocument` and again in a block on the main queue.
- Workaround: dispatch the work to the main queue, and do it between `startAction:` and `endAction:`.
- Evidence: live test on two instances, 2026-12-26. Motion is not tested.

### FXB-025

**A popup menu loses the entries set at run time, and keeps the selection**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: a reopened project shows the menu it was saved with, or a selection that the menu has.
- Actual: the menu has the entries from `addParametersWithError:` again, and the selected number is the saved one. A number past the last entry shows a blank menu. A name set with the dynamic parameter API, a parameter added with it, and the removal of a parameter are lost in the same way.
- Reproduce: give a menu of three entries four with `setPopupMenuParameter:entries:defaultValue:`, select the fourth, quit, and open the project.
- Workaround: save the entries in a custom parameter, and set them again when the project opens (see FXB-024 for when). FxGrip's parameter data does this for menus.
- Evidence: live test, 2026-12-26. Motion is not tested.

### FXB-026

**A linear image names a gamma-encoded color space**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `FxImageTile.h` says that `colorSpace` "matches the color space used in creating the image". An effect that asks for `kFxImageColorInfo_RGB_LINEAR` gets linear pixels, so the space is linear.
- Actual: the space carries the Rec. 709 transfer curve (`QuickTime 'nclc' Video (9,1,9)`) for a linear effect and for a video gamma effect alike. A color converted to that space is too light in a linear image: sRGB gray 0.5 becomes 0.456 where 0.214 is right.
- Reproduce: log `destinationImage.colorSpace` in two effects that differ in `kFxPropertyKey_DesiredProcessingColorInfo` alone.
- Workaround: for a linear effect, convert to `CGColorSpaceCreateExtendedLinearized(tile.colorSpace)`. FxGrip's drawing methods do this when they get the effect's `colorInfo`.
- Evidence: live test, 2026-12-26. Final Cut Pro is not tested.

### FXB-027

**A plug-in window's parent view reaches past the window**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 and Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the parent view that `remoteWindowOfSize:reply:` hands out has the requested size, or covers the window's content area.
- Actual: for a request of 200 x 200 points the window is 222 points wide, and the parent view's frame is `{11, 0, 222, 200}`. The view is as wide as the window but starts 11 points in, so its right edge lies outside. A view that fills the parent is stretched and cut off on the right.
- Reproduce: request a window of 200 x 200 points, and log the parent view's frame in the reply.
- Workaround: give the view the requested size at the parent's origin, which also centers it in the window. `FxGripWindow` does this for a fixed-size window.
- Evidence: live tests, 2026-12-27 and 2026-12-28, with one size. The parent view's frame was read in Final Cut Pro. Motion's window is also 222 points wide, and a view at the parent's origin starts 11 points in there too.

### FXB-036

**A plug-in window takes its size from the first view in it**

- Found in: FxPlug SDK 4.3.5, Final Cut Pro 13.0.1 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the parent view that `remoteWindowOfSize:reply:` hands out keeps its size and stays in the window, or the header says that its first subview sets its size.
- Actual: after the reply the parent view gets the size of its first subview. With an empty view in front, the parent is 0 x 0. Its origin can then move from (11, 0) to (222, 21) in a window 222 points wide, and the window looks blank.
- Reproduce: request a window of 200 x 200 points. In the reply, add a view with an empty frame and then the content. Read the parent view's frame a second later.
- Workaround: add the content first, and give no view an empty frame. `FxGripWindow` does this.
- Evidence: live test, 2026-12-29. The parent was 0 x 0 with the empty view in front and 200 x 200 without it, in three of three openings each. Motion is not tested.

### FXB-029

**The end of a parameter group takes the parameter ID 9998**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `endParameterSubGroup` uses no parameter ID, or one outside the range 1 to 9998 that the header gives to plug-ins.
- Actual: it is recorded as an entry with the ID 9998. A parameter with this ID that is added after the end of any group is refused as a duplicate.
- Reproduce: add a group with a slider, end the group, and add a parameter with the ID 9998.
- Workaround: add the parameter with this ID before the first group ends, or do not use the ID.
- Evidence: live test and the message in the log, 2026-12-28. Final Cut Pro is not tested.

### FXB-030

**A refused parameter can crash the plug-in later**

- Found in: Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: a parameter that is refused as a duplicate gives an error.
- Actual: the framework writes a message that names the type of the parameter, from a table that has been released by then. The first refusal in a process works. A later one crashes in `-[FxRemoteParameterHandler parameterTypeFromTransaction:]`.
- Reproduce: apply several effects that run into [FXB-029](#fxb-029) in one plug-in process.
- Workaround: cause no refusal.
- Evidence: three crash reports, and none with the same projects after the parameter was added first, 2026-12-28.

### FXB-031

**A slider whose default is outside its range is dropped without a word**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the parameter is added, or the call returns NO. The parameter's own minimum and maximum allow the value.
- Actual: with a default above `sliderMax`, the parameter is not in the inspector and reads as 0. No message says so.
- Reproduce: add a float slider with the default 4, the range 0 to 100, and the slider range 0 to 2.
- Workaround: widen the slider's range to the default.
- Evidence: live test, 2026-12-28. Final Cut Pro is not tested.

### FXB-032

**The layer matrix loses the layer's position when a project window gains or loses focus**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `layerMatrixAtTime:error:` gives the same matrix for the same frame.
- Actual: Motion draws the project again when its window gains or loses focus. In this draw the matrix has no translation: a layer at (240, 135) reads as (0, 0). The next change of the frame gives the right matrix again.
- Reproduce: put a filter that logs the matrix on a layer beside the center, open a second project, and switch between the two windows.
- Workaround: none.
- Evidence: live test, 2026-12-28.

### FXB-033

**The parameter setting API is missing while an instance joins its document**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the header says that the API objects work when the host calls `pluginInstanceAddedToDocument`.
- Actual: inside that call, and while the parameters are added, `apiForProtocol:` returns nil for `FxParameterSettingAPI_v5`. A value written there is lost without an error. The retrieval API works.
- Reproduce: apply an effect or open a project with one, and ask for the API inside `pluginInstanceAddedToDocument` and again in a block on the main queue.
- Workaround: dispatch the write to the main queue, and do it between `startAction:` and `endAction:`.
- Evidence: live test, 2026-12-28. [FXB-024](#fxb-024) is the same fault for another API in Final Cut Pro.

### FXB-034

**Parameters cannot be read while the frames of an analysis arrive**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: an effect reads its parameters in `setupAnalysisForTimeRange:…` and `analyzeFrame:atTime:error:`, or the header says that it cannot.
- Actual: every read returns NO or nil in both calls. Reads work before the analysis starts and in `cleanupAnalysis:`.
- Reproduce: start a forward analysis from a button, and log a parameter in the click, in each frame, and in the cleanup.
- Workaround: read the parameters before the analysis starts and keep them.
- Evidence: live test, 2026-12-28. Final Cut Pro is not tested.

### FXB-035

**An effect can be released while one of its callbacks runs**

- Found in: Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: the framework holds the effect until the callback returns.
- Actual: when the connection to the host ends while `pluginInstanceAddedToDocument` waits for a parameter read, the framework releases the effect. The read returns, and the callback goes on with a deallocated object.
- Reproduce: open several projects with effects that read a custom parameter in this callback, and end Motion while they load.
- Workaround: hold a reference for the length of the callback.
- Evidence: a crash report of 2026-12-28, in which a second effect is deallocated inside its own callback.

### FXB-037

**The current time is an old one for an effect that is not selected**

- Found in: FxPlug SDK 4.3.5, Motion 7.0 (FxPlug 4.3.6)
- Fixed in: open
- Expected: `currentTime` of `FxCustomParameterActionAPI_v4` gives the time of the playhead, or the header says that it does so only between `startAction:` and `endAction:`. The example in the header reads it before `startAction:`.
- Actual: outside an action, the time follows the playhead only while the effect is selected. With another effect selected, it stays at the last time from before. Between `startAction:` and `endAction:` it is right in both cases.
- Reproduce: open a plug-in's window that logs `currentTime` on a timer, without an action. Select another object, and move the playhead.
- Workaround: read the time between `startAction:` and `endAction:`. `FxGripWindow` does this.
- Evidence: live test and log, 2026-12-30. The log stayed at 1.5 seconds with the playhead at 0.37 and 1.27 seconds. With an action, it gave both times. Final Cut Pro is not tested without an action and with another clip selected.

## Headers

### FXB-009

**The documented image origins do not match the images**

- Found in: FxPlug SDK 4.3.3 to 4.3.5, Final Cut Pro 13.0.1 and Motion 7.0
- Fixed in: open
- Expected: `FxTypes.h` says that images in Motion have a bottom-left origin and images in Final Cut have a top-left origin.
- Actual: the origin depends on the kind of image, in both applications.

  | Image | Motion | Final Cut Pro, in a template |
  |---|---|---|
  | Clip and output of a filter | Bottom left | Bottom left |
  | Picture of an image well | Top left | Top left |
  | Clip and output of a filter in screen space with full pixel transforms | Bottom left | Top left |
  | Frame of an analysis | Bottom left, but the first row is the top one | Not tested |

  The `pixelTransform` of an analysis frame in Motion counts the rows downward, so the picture is upside down for a plug-in that reads `imageOrigin` alone.
- Workaround: read `imageOrigin` and `pixelTransform` of every tile. Do not infer the origin from the host. `firstRowIsTop` of FxGrip's tile category does this.
- Evidence: live tests, 2026-12-26, and 2026-12-28 for the analysis.

### FXB-010

**Two error codes have no documentation**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: `FxTypes.h` declares `kFxError_AnalysisExtensionNotFound` (17) and `kFxError_NoViewFound` without describing them. Every other FxPlug error has a description. A plug-in receives error 17 from Motion (see [Unconfirmed](#unconfirmed)).

## Example projects

The examples are the starting point for many plug-ins, so a bug in one spreads. The [FxGrip-Examples](https://github.com/belisoful/FxGrip-Examples) ports of the same projects document how each port behaves.

### FXB-011

**FxBrightnessAnalysis reads outside its results**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: `brightnessAtTime:…` checks a forward analysis index against the number of frames and not against 0. A render before the first analyzed frame has a negative index and reads memory in front of the array.
- Workaround: check for a negative index, as the example does for a backward analysis.

### FXB-012

**FxBrightnessAnalysis can measure red alone**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: the luminance weights start as 1, 0, 0 for red, green, and blue. They get their real values when the analysis button is pressed. An analysis that starts in any other way measures the red channel.
- Workaround: read the weights when the analysis is set up.

### FXB-013

**FxGradientCheckerboard requests an undefined depth**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: the gradient request passes a depth of 4, the size of a float in bytes. `FxDepth` has no value 4. A 32-bit float is `kFxDepth_FLOAT32`, which is 3.

### FXB-014

**FxPictureInPicture stretches its overlay at a tile's edge**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: a tile that cuts through the overlay does not match the same area of the example's own full frame. The overlay is stretched at the cut.

### FXB-015

**FxShape draws shapes away from their controls**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: when a shape makes the output larger on one side, the shapes shift away from their on-screen controls. The control's pipeline is also fixed to one pixel format.

### FXB-016

**FxSimpleColorCorrector sends the playhead to infinity**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: with no other instance on the timeline, Next and Previous get plus or minus infinity as the start time. The example tests the time with `CMTIME_IS_VALID`, which accepts infinity, and passes it to `movePlayheadToTime:error:`.
- Workaround: test with `CMTIME_IS_NUMERIC`.

### FXB-017

**FxSimpleColorCorrector converts a click in the wrong direction**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: the color wheel converts a click with `convertPoint:toView:nil`, which goes from the view to the window. The location of an event is already in the window's coordinates, so the call has to be `convertPoint:fromView:nil`. The result is right only because the view sits at the window's origin.

### FXB-018

**FxTemporalBlur darkens opaque footage**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: opaque footage comes out at two thirds of its brightness. The shader gives each of the three frames a third, and the blend then scales each frame by what the alpha has left (1, 2/3, 1/3).
- Workaround: add the three frames with equal weights.

### FXB-019

**FxTemporalBlur draws black near the end of a clip**

- Found in: FxPlug SDK 4.3.3 to 4.3.5
- Fixed in: open
- Actual: when the next frame lies past the end of the clip, the whole picture is black in Final Cut Pro 13.0.1 and Motion 7.0.
- Workaround: skip a source image without a picture, and blend the others.

### FXB-020

**FxTimeCodeGenerator cuts off or stretches its text**

- Found in: FxPlug SDK 4.3.5, the first SDK with this example
- Fixed in: open
- Actual: the generator ignores the render scale when it sizes its output, which cuts off the text above 100%. Final Cut Pro shows this when a 720p template is enlarged in a 4K project. In a tiled render, the filter and the image well stretch the text, and the well's picture, into every tile.

### FXB-021

**FxTimeCodeGenerator multiplies its colors by alpha twice**

- Found in: FxPlug SDK 4.3.5
- Fixed in: open
- Actual: a translucent text or background color comes out too dark.

### FXB-022

**FxTimeCodeGenerator leaks a color for each text it draws**

- Found in: FxPlug SDK 4.3.5
- Fixed in: open
- Actual: `attributedString:fontName:timeCodeData:` creates a `CGColorRef` for the text and never releases it.
- Workaround: call `CGColorRelease` after the attributes dictionary is created.

### FXB-023

**FxTimeCodeGenerator marks drop frame at rates that have none**

- Found in: FxPlug SDK 4.3.5
- Fixed in: open
- Actual: when drop frame is set, the timecode has a semicolon at every frame rate. Drop frame exists only at 29.97 and its multiples.

### FXB-028

**FxSimpleColorCorrector puts the knob beside the click in its window**

- Found in: FxPlug SDK 4.3.5
- Fixed in: open
- Actual: `mouseDragged:` calls `convertPoint:toView:` with a location that is already in window coordinates. In the inspector the view starts at the window's origin, so the result is right. In the plug-in window the view starts 11 points in ([FXB-027](#fxb-027)), and the knob lands 22 points to the right of the click.
- Workaround: call `convertPoint:fromView:` with nil.
- Evidence: live tests in Motion 7.0 and Final Cut Pro 13.0.1, 2026-12-28. In both, the same click puts the knob on the spot in the corrected port and 22 points to the right in Apple's build.

## Unconfirmed

These need a test before they count as bugs. An entry that is confirmed moves up and gets an ID. An entry that turns out to be correct behavior is removed.

- **Motion refuses to analyze a clip.** In Motion 7.0 a forward analysis fails with error 17, `kFxError_AnalysisExtensionNotFound`, for Apple's FxBrightnessAnalysis too. The same analysis works in Final Cut Pro 13.0.1. Seen 2026-12-24 on one Mac, where both applications carry an analysis extension with the same bundle identifier. An analysis of 150 frames worked in Motion 7.0 on the same Mac on 2026-12-28. To test: a Mac with Motion alone.
- **The frames of an analysis are brighter than the frames of a render.** With `kFxImageColorInfo_RGB_GAMMA_VIDEO`, every channel of an analysis frame in Motion 7.0 is 1.81 times the value the canvas render gets for the same pixel, and exceeds 1. Seen 2026-12-28 on an HDR display, for the CPU and the GPU location. To test: repeat it on a display without HDR and in Final Cut Pro.
- **A String parameter reads wrong after a rename.** In Final Cut Pro, renaming a parameter before other values change in the same pass makes a String parameter return the wrong value. From FxGrip's development notes, version not recorded. To test: rename a parameter and set a String in one pass, and read the String back.
- **`documentID:error:` gives 0 in Final Cut Pro.** Every instance in a Motion template got 0 in Final Cut Pro 13.0.1 (2026-12-24), where earlier notes describe a separate number for each instance. To test: log the return value together with the ID.
- **A generator's destination image is the whole frame.** Motion 7.0 gives a generator the full frame in `imagePixelBounds`, and not the rectangle its `destinationImageRect:…` returned (2026-12-24). The header does not say which is right.
- **FxSimpleColorCorrector's wheel is cut off in the inspector.** The view is always 200 points wide. At the default width of the inspector its column is 192 points in Motion 7.0 and 182 in Final Cut Pro 13.0.1, and the FxGrip port, which had the same fixed width, lost the right edge of the wheel in Motion (2026-12-30). Apple's code was read and not run. To test: show Apple's build in both inspectors at the default width.
- **FxSimpleColorCorrector's window does not follow the inspector.** Its wheel redraws only after a click in the wheel itself. In the FxGrip port, which had the same logic, the knob in the window stayed in place after an Undo, a change in the inspector, or a move of the playhead over keyframes, in Motion 7.0 and Final Cut Pro 13.0.1 (2026-12-30). Apple's code was read and not run. To test: open the window in Apple's build, change the color in the inspector, and move the playhead over keyframes of the color.

## Maintenance

Every session that finds an FxPlug bug adds it here, in the change that works around it or in one of its own.

1. Search the index first. A bug that is already listed gets the new version or host added to its entry.
2. Take the next free ID. IDs are never reused or renumbered, and code or commit messages may refer to them.
3. Give the FxPlug version of the SDK and, for host behavior, the application's version and the FxPlug version inside it:

   ```bash
   plutil -extract CFBundleShortVersionString raw /Library/Developer/Frameworks/FxPlug.framework/Versions/A/Resources/Info.plist
   plutil -extract CFBundleShortVersionString raw "/Applications/Final Cut Pro.app/Contents/Frameworks/FxPlug.framework/Versions/A/Resources/Info.plist"
   plutil -extract CFBundleShortVersionString raw /Applications/Motion.app/Contents/Frameworks/FxPlug.framework/Versions/A/Resources/Info.plist
   ```

4. Describe the bug in your own words, with steps that reproduce it. Apple's source code does not go into this file.
5. Behavior that nobody has reproduced, or that may be intended, goes under Unconfirmed. A missing feature goes in Apple FxPlug Requests.

For a new version of the SDK, Final Cut Pro, or Motion:

1. Add the version to the Versions table.
2. Test each open entry again.
3. The bug is gone → write the version in **Fixed in**, in the index and in the entry. Keep the entry, and keep the workaround in FxGrip while it supports a host with the bug.
4. The bug is still there → add the version to **Found in**.
5. A fix that Apple announces counts once a test confirms it. Until then the entry reads "announced in" with the version.
