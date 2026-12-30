# Custom Parameter Data

Declare, key, secure-code, and interpolate the value object behind a custom
control.

## Overview

A custom control stores its state in a value object the host archives with the
document. The value answers the standard typed parameter API, reports the classes
it contains so the host can unarchive it, and, for an animatable control, blends
across keyframes. FxGrip ships a small family of value classes and the protocols
that connect a value to its view and effect. See <doc:CustomControls> for the
controls that use these values.

## The keyed value

``FxGripDictionary`` is a mutable dictionary custom value. It stores a custom
parameter's data as keyed entries and feeds that data to the host's typed
accessors, so a plugin sets and reads bool, float, int, color, path, string, and
point values without translating through `NSNumber`. Well-known key macros map
each FxPlug type to its entry:

| Macro | Type |
| --- | --- |
| `kCustomAPI_BoolKey` | boolean |
| `kCustomAPI_FloatKey` | double |
| `kCustomAPI_IntKey` | int |
| `kCustomAPI_RGBAKey` / `kCustomAPI_RGBKey` | color |
| `kCustomAPI_StringKey` | string |
| `kCustomAPI_PointKey` | x and y point |
| `kCustomAPI_PathIDKey` | path ID |
| `kCustomAPI_HistogramKey` | histogram |

A `getIntValue:fromParameter:` on the custom parameter reads the entry under
`kCustomAPI_IntKey`, and a `setIntValue:toParameter:` writes it. Each typed
accessor also has a `forKey:` variant that reads or writes an explicit key, so
one value carries several named entries.

```objc
FxGripDictionary *value = [FxGripDictionary new];
[value setIntValue:BEDotStateOk forKey:kCustomAPI_IntKey];
[value setStringParameterValue:@"Ready" forKey:kCustomAPI_StringKey];
```

The `locked` flag restricts the default typed setters to keys that already
exist, so the standard interface cannot add new keys.
``FxGripDictionary/exemptKeys`` names the keys the interpolating subclass copies
rather than blends. The class conforms to `NSSecureCoding`, and
``FxGripDictionary/classesForParameter`` supplies the allow-list of value classes
the host uses to decode; a subclass overrides it to extend the list.

## Keyframe interpolation

``FxGripInterpolatingDictionary`` subclasses ``FxGripDictionary`` and conforms to
`FxCustomParameterInterpolation_v2`, so the host blends the value across
keyframes. It interpolates strings, collections, and numbers, and copies
everything else. A key in the exempt-keys array and a key prefixed with the
`kInterpolatingDictionaryNonePrefix` underscore are copied rather than blended.

A subclass blends further types through
``FxGripInterpolatingDictionary/customInterpolateValue:rightValue:path:withWeight:``.
The base calls the hook for a value pair whose class is neither string,
collection, nor number, and keeps a copy of the left value when the hook returns
nil. `path` is the slash-joined key path of the entry. ``FxGripCurveSetData``
uses this hook to blend curves curve-aware.

## Path data

``FxGripPathData`` is an immutable ordered list of FxPlug `FxVertex` vertices with
a closed flag. It backs an editable on-screen path whose vertex count changes at
runtime, which a fixed set of point parameters cannot express. Each vertex
carries a `location`, an `inTangent` and `outTangent` held as vectors from the
location, an `xSplineWeight`, and an `interpStyle`. Tangents held as vectors move
rigidly with the vertex, so relocating a vertex carries its tangents. Locations
are object-space coordinates. Edits return a new instance; there is no mutable
variant.

```objc
CGPoint locations[] = { {0.2, 0.2}, {0.8, 0.2}, {0.8, 0.8} };
FxGripPathData *path = [FxGripPathData pathWithLocations:locations count:3 closed:YES];
FxGripPathData *moved = [path byReplacingLocationAtIndex:0 withLocation:CGPointMake(0.1, 0.1)];
```

`FxGripPathGeometry.h` converts a path into cubic Bézier segments for evaluation
and drawing. `FxGripPathCubicSegments` resolves each vertex's `interpStyle` into
control points, `FxGripPathSegmentCount` reports the segment count, and
`FxGripCubicSegmentPoint` evaluates one `FxGripCubicSegment` at `t`. The
`FxGripPathData (Geometry)` category converts a stored path directly with
`copyCubicSegmentsToBuffer:capacity:`. `flattenedPointsWithSteps:` turns it into a line through points, and
`FxGripPathFillCoverage` fills that outline with a soft edge, for a mask texture.

A record of the type `pathdata` makes a parameter with a path as its value, which the plug-in and its
on-screen control own (``FxGripPathDataParameter``). The type `path` is the host's picker of a mask the
user drew. Motion shows a custom parameter that has no view as a slider, so give such a record the flag
`hidden`. The render reads both with `-[NSCoder decodePathAtIndex:]`; see <doc:PluginState>.

## Per-frame data

``FxGripFrameData`` subclasses ``FxGripDictionary`` and keys records by frame
index for feedback-style simulations where a frame derives from the previous one.
Records store under `NSNumber` frame-index keys, and the store is sparse.
``FxGripFrameData/latestRecordAtOrBefore:`` serves the feedback-simulation seek,
so a frame re-simulates forward from the nearest stored index.

Storage is size-gated. A record whose secure-coded archive exceeds
``FxGripFrameData/spillThreshold`` spills to a new file,
`<cacheURL>/<instanceUUID>/<index>-<UUID>.fxframe`, and a small marker takes its place in
the parameter, so the host document carries only the manifest.
``FxGripFrameData/attachProjectMediaCacheForEffect:`` points the spill home at the
effect's project media folder, which the host deletes with its project and
carries with collected media. Without a media folder the store spills nothing and
every record stays inline. A document opened where the cache files are absent
returns nil for spilled records, and the caller re-simulates. The class does not
interpolate.

A duplicate of an effect refers to the same spill files as the original, and so do a
saved project and an undo state. A store never rewrites a spill file. It deletes a
file only while no archive or copy of the store has been made since it wrote the file.
Files that are left behind go with the media folder.

## The default value

``FxGripCustomParameter-class`` creates its parameter with the `default` of the record, or with an empty
mutable dictionary when the record has none. The value has to be of a class the host may decode, so a
record of the type `custom` names a dictionary, an array, a string, or a number. A subclass whose
value is an object of its own class returns the first value from
``FxGripCustomParameter/defaultCustomValueForParameter:``, and names the class in
`+customValueClasses` so the host can decode it. The method receives the parameter's configuration,
so it can build the value from the declared `default`.

```objc
@implementation MyHueSaturationParameter

+ (NSObject<NSSecureCoding, NSCopying> *)defaultCustomValueForParameter:(NSDictionary *)parameter
{
    return [[MyHueSaturation alloc] initWithHue:0.0 saturation:0.0];
}

+ (NSSet<Class> *)customValueClasses
{
    return [NSSet setWithObject:MyHueSaturation.class];
}

@end
```

## Writing and editing a value

`-writeValue:atTime:` writes a value and returns whether the host took it. `-setValue:atTime:` leaves the
reason in the parameter's `error`.

A view edits a value outside of a host callback. `-beginEditNamed:` opens an Undo step, `-editValue:`
writes at the host's current time as often as the user moves, and `-endEdit` closes the step. Each write
is an out-of-band access of its own, so the host shows it at once, and one Undo takes back the whole drag:

```objc
- (void)mouseDown:(NSEvent *)event    { [self.parameter beginEditNamed:@"Move Box"]; }
- (void)mouseDragged:(NSEvent *)event { [self.parameter editValue:[self boxForEvent:event]]; }
- (void)mouseUp:(NSEvent *)event      { [self.parameter endEdit]; }
```

`editValue:` on its own writes one step. A view holds its parameter weakly, because the effect owns the
parameter and the host may keep the view longer than the effect.

## Values in presets and records

A property list, as a record or a `.fxpreset` file holds it, has no objects of a plug-in's own class. A
subclass converts both ways with `+customValueWithPropertyList:` and `+propertyListWithCustomValue:`. The
defaults return what they are given.

## Connecting the value, view, and effect

Four protocols connect a custom value to the objects that present it:

- ``FxGripCustomDataClasses`` reports the secure-coding classes the host uses to unarchive the value, through `classesForParameter`.
- ``FxGripCustomViewData`` keeps back references from a value to its `parameterView` and its owning `parameterEffect`, so the value reads host state while responding to view edits.
- ``FxGripCustomViewDataDelegate`` is the protocol a custom parameter view adopts. FxGrip hands it a new value through `updateFromCustomData:`, and the view redraws to match.
- ``FxGripCustomCommonDelegate`` is the shared base class for delegates that route a view's AppKit control callbacks back to the host parameter. A view receives those callbacks outside the host's managed plugin call stack, so the delegate writes through the out-of-band parameter access API.

No host tells a view about a value. FxGrip calls `updateFromCustomData:` on the main thread at four
moments:

- The parameter changes, also through Undo → the value at the time of the change.
- The effect sets the value through the setting API → the new value.
- The playhead moves while the parameter has a view in the plug-in's window → the value at the new time.
- The host has created the view → the stored value. ``FxGripParameter-class/viewShowsStoredValue``
  turns this off for a control whose value is its configuration. The section, divider, banner,
  capsule, web view, video view, and live image controls turn it off, so a new version of a plug-in
  shows its own titles and pages in an old project.

A parameter can have several views at once, such as one in the inspector and one in the plug-in's
window (<doc:Window>). Each of them receives the value. A view that reads the parameter while it draws
sets `needsDisplay` in `updateFromCustomData:`.

The inspector gives a view less width than it asks for when its column is narrower. At the default width of
the inspector the column is 192 points in Motion 7.0 and 182 in Final Cut Pro 13.0.1. A view with
`NSViewWidthSizable` in its `autoresizingMask` gets the width of the column and draws to fit its bounds. A
view without it is cut off.

## Topics

### Values

- ``FxGripDictionary``
- ``FxGripInterpolatingDictionary``
- ``FxGripPathData``
- ``FxGripPathDataParameter``
- ``FxGripPathFillCoverage``
- ``kFxGripPathDataKey_Points``
- ``kFxGripPathDataKey_IsClosed``
- ``FxGripFrameData``

### Protocols

- ``FxGripCustomDataClasses``
- ``FxGripCustomViewData``
- ``FxGripCustomViewDataDelegate``
- ``FxGripCustomCommonDelegate``

### Related

### The custom-value keys

- ``kCustomAPI_BoolKey``
- ``kCustomAPI_ExemptKeysKey``
- ``kCustomAPI_FloatKey``
- ``kCustomAPI_HistogramKey``
- ``kCustomAPI_IntKey``
- ``kCustomAPI_IsLocked``
- ``kCustomAPI_LastChangedKey``
- ``kCustomAPI_PathIDKey``
- ``kCustomAPI_PointKey``
- ``kCustomAPI_RGBAKey``
- ``kCustomAPI_RGBKey``
- ``kCustomAPI_StringKey``

### Interpolation

- ``kInterpolatingDictionaryNonePrefix``
