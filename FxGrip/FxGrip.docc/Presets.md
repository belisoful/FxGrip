# Presets

Capture an effect's parameters as a preset, apply presets from the plugin and the user, read and write the FxFactory `.fxpreset` file form, and offer them in a menu.

## Overview

A preset is a captured set of parameter values, tags, and meta, plus the identity of the plugin that produced them. FxGrip provides the preset model, a host-style API that captures, applies, browses, and files presets, and an inspector control that lists the presets for a tag and applies the one the user picks. FxGrip owns the presets API; no host vends it. <doc:APIAccessing> vends the wrapper.

Preset application funnels through the tags API core, so the tag boundary and the section order hold for every path into a preset (see <doc:MetaAndTags>).

## The preset model

``FxGripPreset`` holds one preset. Its fields carry the captured parameter data and the plugin identity:

- `parameterValues`, `parameterTags`, `parameterMeta` → the captured sections, each keyed by parameter ID.
- `createdByParameterId` → the ID of the parameter that created the preset, or 0.
- `framework`, `uuid`, `name`, `tag`, `createdTime` → the preset's own identity.
- `pluginUuid`, `pluginVersion`, `pluginAuthor`, `pluginLocalizedName`, `productId` → the producing plugin's identity, which drives compatibility.
- `category`, `thumbnailPath`, `previewPath` → what the preset browser shows; see <doc:Presets#Thumbnails-and-previews>.

`presetDictionary` and `initWithPresetDictionary:` are the canonical round-trip to and from the file-form dictionary. `presetSections` returns the values, tags, and meta sections in the shape the apply path consumes.

## The FxFactory file form

The on-disk form is an XML property list in FxFactory's `.fxpreset` format, extended with flat FxGrip keys. A written file carries the seven FxFactory keys under their exact names, so FxFactory reads an FxGrip file and FxGrip reads an FxFactory file:

| FxFactory file key | Preset field |
| --- | --- |
| `FxFactoryPresetParameterValues` | `parameterValues` |
| `FxFactoryPresetCreatedByParameterID` | `createdByParameterId` |
| `FxFactoryPresetPlugInUUID` | `pluginUuid` |
| `FxFactoryPresetPlugInVersion` | `pluginVersion` |
| `FxFactoryPresetPlugInAuthor` | `pluginAuthor` |
| `FxFactoryPresetPlugInLocalizedName` | `pluginLocalizedName` |
| `FxFactoryPresetProductID` | `productId` |

The FxGrip additions have no FxFactory equivalent. The seven `FxGripPreset*` keys carry the framework, the preset UUID, the display name, the tag, the created time, and the parameter tags and meta, and they ride alongside the FxFactory keys as flat siblings. A reader ignores keys it does not know, so both directions degrade to the shared subset. Parameter-keyed dictionaries use string parameter-ID keys on disk, matching FxFactory.

The framework key also states the units of the values. FxGrip and FxFactory store the host's units: a point is a fraction of the image, and an angle is in radians. AEGrip and OfxGrip store angles in degrees and points in full-resolution pixels, which are the layer's own pixels for AEGrip and square pixels for OfxGrip. Applying a preset converts these values, and the preset object keeps the values of its file. The size comes from `imageSize`, which is known once the host has asked for the output bounds. Before that, applying a preset leaves out the points that count pixels, applies the rest, and returns an error.

`savePresetToURL:` writes the property list, and `loadPresetFromURL:` reads a file written by FxGrip or by FxFactory.

A preset also converts to and from an FCPXML `filter-video`, the element an FxPlug effect occupies in a Final Cut Pro project; <doc:FCPXML> covers that form and the capture and apply API behind it.

## The presets API

``FxGripPresetsAPI_v1-class`` captures, applies, browses, and files presets. It is constructed without a host API, because FxGrip implements it itself.

Capture and apply:

```objc
id<FxGripPresetsAPI_v1> presets = self.apiManager.presetsAPIv1;

FxGripPreset *preset = nil;
[presets generatePreset:&preset fromLabel:@"Warm"];   // captures values, tags, meta at time zero
[presets setPreset:preset options:kFxParameterPreset_Default atTime:renderTime];
```

`generatePreset:fromLabel:` captures every runtime parameter's value at time zero, plus its tags and meta, and fills the plugin identity from the effect. A parameter flagged PRESETNOTAGS or PRESETNOMETA opts out of the tags or meta capture. `setPreset:options:atTime:` verifies compatibility, then applies the values, tags, and meta sections with `FxGripPresetSourceFile` and the preset's tag, so the tag boundary governs which parameters change. The options relax the apply:

- `kFxParameterPreset_IgnoreCompatibility` → skip the plugin-UUID compatibility check.
- `kFxParameterPreset_IgnoreTagBoundary` → apply to a parameter the tag does not cover.
- `kFxParameterPreset_IgnoreMetaData` → skip the meta section.

### Custom values

A preset's value for a custom parameter is merged into the present one: a dictionary changes the keys it
names and leaves the others. The result keeps the class of the present value. This is what presets that
name a part of a value rely on. A preset that holds whole values replaces them instead:

- `kFxParameterProperty_TargetPresetReplaces` (`replaces`) set to `YES` in a definition of the record or
  of a `presets` table
- ``FxGripPreset/replacesCustomValues`` set to `YES` on a preset object, which the file form keeps

`generatePreset:fromLabel:` captures whole values, so the presets it makes replace. A value of a plug-in's
own ``FxGripCustomParameter-class`` subclass is written and read as a property list; see
<doc:CustomParameterData>.

`compatiblePreset:` answers whether a preset's plugin UUID matches the effect's, or appears in the plugin's `supportedPlugins` alternatives.

### Browsing and files

The API merges two preset sources for a tag. `pluginPresetsForTag:` returns the premade presets: the plist `presets` table entries, then the bundled `.fxpreset` files under the plugin's `Presets` resource folder. `userPresetsForTag:` returns the `.fxpreset` files in the managed user folder. `presetsForTag:` is the merged listing, plugin then user.

The managed user folder is `~/Library/Application Support/<company>/<plugin name>/<tag>/`, where the company and plugin names are version agnostic, so presets survive plugin updates. `savePreset:remap:` runs the save panel starting in that folder, and `loadPreset:remap:` runs the open panel. `presetDictionary` already writes the FxFactory file keys, so `kFxFactoryPresetKeyMap` and a nil `remap` are equivalent. `observeTag:observer:` watches the managed per-tag folder and runs the handler on each change; the caller keeps the returned `BEPathWatcher` alive.

## The presets control

``FxGripPresetsParameter`` is the inspector control. It extends ``FxGripMenuParameter``, so the host draws a popup menu and no custom view is created (see <doc:CustomControls>). Declare it with the `presets` type:

```objc
@{
    kFxParameterProperty_Id:   @(kMyPresetsID),
    kFxParameterProperty_Name: @"Preset",
    kFxParameterProperty_Type: kFxParameterType_Presets,
}
```

The menu is built as `Default, -, <user presets>, -, <plugin presets>, -, Reveal User Presets in Finder..., Save Preset`; an empty preset section drops together with its separator. The tag is the configuration's first entry under `tags`. A configuration that asks for the preset browser adds `Browse Presets...` ahead of the Reveal entry; see <doc:Presets#The-preset-browser>.

Selecting a preset name applies it through the presets API and records the name under `kFxMetaProperty_SelectedPreset` in the instance record. The host persists a menu as an integer, and the name keeps the selection stable when entries are appended, removed, or reordered across plugin versions. A user preset shadows a plugin preset of the same name, matching the menu order. Selecting Default records the default state and applies nothing. Reveal opens the managed folder in Finder, and Save Preset captures the current state and runs the save panel; both restore the previous selection afterward.

The managed per-tag folder is watched. A file added, removed, or renamed there rebuilds the menu on the host and remaps the recorded selection name to its new index.

## Keyframe presets

A preset can also animate a parameter. The `Keyframes` category on `FxGripTileableEffect` replaces a
parameter's keyframes with a list of values spread over the effect's duration, in one undo step. Call
it from the menu's manage selector:

```objc
- (BOOL)manageFade:(FxParameterId)parameterID atTime:(CMTime)time error:(NSError **)error
{
    return [self setKeyframeValues:@[@1.0, @0.0]
                       atFractions:nil
                       ofParameter:kMyOpacityID
                      segmentStyle:kFxKeyframeSegmentStyle_EaseOutCurrentEaseInNext
                          undoName:@"Fade Out"
                             error:error];
}
```

`atFractions:` places each value from 0, the effect's start, through 1, its end. Nil spreads the
values evenly. The parameter is a float, percent, angle, or integer parameter.
`removeKeyframesOfParameter:error:` clears a parameter of any type. The keyframes hold times, so they
do not follow the effect when its duration changes.

To write one keyframe, call `setValue:atTime:addingKey:` of the float, angle, integer, toggle, point, or color
parameter. It adds a linear keyframe at the time to each channel that has none and writes the value there.

## Thumbnails and previews

A preset may carry a thumbnail image and a looping preview movie. Both live in the preset's media folder, which is the folder of the `.fxpreset` file. `thumbnailURL` and `previewURL` find them:

- a `thumbnailPath` or `previewPath` that names an existing file → that file
- otherwise a file beside the preset with the preset file's base name and a media extension → that file
- otherwise → nil

The sidecar rule needs no key in the preset file. A bundle that ships `Warm Glow.fxpreset` adds `Warm Glow.png` and `Warm Glow.mov` beside it:

```
Presets/
    look/
        Warm Glow.fxpreset
        Warm Glow.png
        Warm Glow.mov
```

`thumbnailFileExtensions` lists `png`, `jpg`, `jpeg`, `heic`, `tiff`, and `tif`. `previewFileExtensions` lists `mov`, `mp4`, and `m4v`. A path is relative to the media folder, and a path that leaves the folder is ignored, because a preset file is untrusted input.

`category` names the section the browser lists a plugin preset under. The three fields write to the file form as `FxGripPresetCategory`, `FxGripPresetThumbnail`, and `FxGripPresetPreview`, which FxFactory ignores. A plist `presets` table definition names them as `category`, `thumbnail`, and `preview`, and its media folder is the bundled per-tag folder:

```xml
<key>presets</key>
<dict>
    <key>look</key>
    <dict>
        <key>Ember</key>
        <dict>
            <key>values</key>
            <dict><key>10</key><real>0.8</real></dict>
            <key>category</key>
            <string>Warm</string>
            <key>thumbnail</key>
            <string>Ember.png</string>
        </dict>
    </dict>
</dict>
```

Xcode may copy a project's resources without their folders. A picture that is not in the per-tag folder is
therefore also looked for by its file name in the bundle's Resources folder.

## The preset browser

``FxGripPresetBrowserView`` shows the presets of one tag as a grid of tiles under a search field. A tile shows the preset's thumbnail. A preset with a preview movie and no thumbnail shows the movie's first frame, and a preset with neither shows a placeholder. The preview plays muted and loops while the pointer rests on the tile.

``FxGripPresetBrowserSection`` groups the tiles. The user presets come first under My Presets. Each plugin preset category follows in the order the categories first appear, and a plugin preset with no category joins Built-in Presets. The search field keeps the presets whose name or category contains the text.

The presets control presents the browser when its configuration sets `kFxParameterProperty_PresetBrowser` and the effect has loaded the ``FxGripWindow`` extension:

```objc
@{
    kFxParameterProperty_Id:            @(kMyPresetsID),
    kFxParameterProperty_Name:          @"Preset",
    kFxParameterProperty_Type:          kFxParameterType_Presets,
    kFxParameterProperty_Tags:          @[@"look"],
    kFxParameterProperty_PresetBrowser: @YES,
}
```

Selecting `Browse Presets...` opens the browser in the plug-in's host window and returns the menu to its selection. Selecting a tile applies the preset at the host's current time, records its name, and moves the menu to it. The browser stays open, so the user tries one preset after another. A change in the managed user folder reloads the tiles.

The host grants one window per plug-in instance. The browser becomes the content of that window and replaces any other content a plug-in put there. A plug-in that needs the window for its own interface hosts an ``FxGripPresetBrowserView`` inside that interface and sets its `presetHandler`.

## Topics

### Model and API

- ``FxGripPreset``
- ``FxGripPresetsAPI_v1-class``

### Control

- ``FxGripPresetsParameter``
- ``kFxParameterProperty_PresetBrowser``

### The preset browser

- ``FxGripPresetBrowserView``
- ``FxGripPresetBrowserSection``
- ``kFxPresetBrowserSection_User``
- ``kFxPresetBrowserSection_BuiltIn``

### Related articles

- <doc:APIAccessing>
- <doc:MetaAndTags>

### The preset file keys

- ``kFxPresetProperty_Category``
- ``kFxPresetProperty_ColorSpace``
- ``kFxPresetProperty_CreatedByParameterId``
- ``kFxPresetProperty_CreatedTime``
- ``kFxPresetProperty_DisplayName``
- ``kFxPresetProperty_Extension``
- ``kFxPresetProperty_Framework``
- ``kFxPresetProperty_LocalizedName``
- ``kFxPresetProperty_ParameterMeta``
- ``kFxPresetProperty_ParameterTags``
- ``kFxPresetProperty_ParameterValues``
- ``kFxPresetProperty_PluginAuthor``
- ``kFxPresetProperty_PluginUuid``
- ``kFxPresetProperty_PluginVersion``
- ``kFxPresetProperty_PresetUuid``
- ``kFxPresetProperty_Preview``
- ``kFxPresetProperty_ProductId``
- ``kFxPresetProperty_RemapValues``
- ``kFxPresetProperty_Tag``
- ``kFxPresetProperty_Thumbnail``

### FxFactory's own keys

- ``kFxFactoryPresetKeyMap``
- ``kFxFactoryPresetKey_CreatedByParameterId``
- ``kFxFactoryPresetKey_LocalizedName``
- ``kFxFactoryPresetKey_ParameterValues``
- ``kFxFactoryPresetKey_PluginAuthor``
- ``kFxFactoryPresetKey_PluginUuid``
- ``kFxFactoryPresetKey_PluginVersion``
- ``kFxFactoryPresetKey_ProductId``

### The preset file extension

- ``kFxPreset_Extension``

### The presets menu

- ``kFxPresetsMenuEntry_Browse``
- ``kFxPresetsMenuEntry_Default``
- ``kFxPresetsMenuEntry_Reveal``
- ``kFxPresetsMenuEntry_Save``
- ``kFxPresetsMenuEntry_Separator``

### Preset types

- ``FxGripPresetOptions``
- ``FxGripPresetSource``
- ``FxGripParameterPresetFlagOptions``
- ``FxGripParameterPresetFlags``

### FxGrip's flat sibling keys

- ``kFxGripPresetKey_Uuid``
- ``kFxGripPresetKey_DisplayName``
- ``kFxGripPresetKey_Framework``
- ``kFxGripPresetKey_Tag``
- ``kFxGripPresetKey_CreatedTime``
- ``kFxGripPresetKey_ParameterTags``
- ``kFxGripPresetKey_ParameterMeta``
- ``kFxGripPresetKey_Category``
- ``kFxGripPresetKey_Thumbnail``
- ``kFxGripPresetKey_Preview``
- ``kFxGripPresetKey_ReplacesValues``
- ``kFxFactorPresetColorSpace_sRGB_Color``
