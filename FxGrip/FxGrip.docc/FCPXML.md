# FCPXML

Read and write Final Cut Pro's interchange format, capture an effect as an FCPXML filter, and apply one.

## Overview

FCPXML is the XML format Final Cut Pro exports and imports: a `.fcpxml` file, or a `.fcpxmld`
package whose `Info.fcpxml` holds the document. The format is versioned from 1.0 through 1.15, each
version with its own DTD inside the Final Cut Pro application. FxGrip writes an FxPlug effect as a
`filter-video` element whose `effect` resource carries the uid `FxPlug:` followed by the plug-in's
UUID, with one `param` per parameter. Final Cut Pro 13.0.1 lists an FxPlug effect only through a
Motion template. On import it drops a filter whose uid names a plug-in that has no template, with
the warning "The effect ID is invalid". Its own documents name the template, key each param by a
path inside the template, and encode colors and custom values in their own way. FxGrip reads that
form and writes it on request, as <doc:FCPXML#The-template-form> describes.

FxGrip models the whole format and connects it to the parameter subsystem:

- ``FxGripFCPXMLDocument`` reads and writes files and packages, tracks the version, and
  validates against the schema or the installed DTD.
- ``FxGripFCPXMLElement`` is the typed view of any element; the typed subclasses cover resources,
  params and keyframes, filters, story elements, markers, metadata, the library tree, and text.
- ``FxGripFCPXMLSchema`` knows every element and attribute of every version, from a table
  `Scripts/make-fcpxml-schema.py` generates out of Apple's DTDs.
- ``FxGripFCPXMLAPI_v1-class`` captures the effect as a filter and applies a filter to it, through the
  API manager's `fcpxmlAPIv1`.
- ``FxGripFCPXMLPasteboard`` and ``FxGripFinalCutPro`` move documents to and from Final Cut Pro.

The workflow-extension side of the exchange is <doc:WorkflowExtensions>.

## The document

```objc
NSError *error = nil;
FxGripFCPXMLDocument *document = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:url error:&error];
for (FxGripFCPXMLProject *project in document.projects) {
    FxGripFCPXMLStoryElement *sequence = project.sequence;
    for (FxGripFCPXMLStoryElement *clip in sequence.spine.storyChildren) {
        for (FxGripFCPXMLFilter *filter in clip.videoFilters) {
            NSString *uuid = filter.effect.fxPlugUUID;   // nil for a Motion template
        }
    }
}
```

A new document starts at the latest version with an empty `resources` element. Resources take
identifiers in Final Cut Pro's `r1`, `r2`, … form from ``FxGripFCPXMLResources/addResource:``, and
``FxGripFCPXMLResources/effectForFxPlugUUID:name:`` adds the plug-in's effect once. Story
elements keep the DTD's child order when added through their typed methods, so a built document
validates.

Every element wraps an `NSXMLElement`, and wrappers hold no state of their own: two wrappers over
the same node are equal, unknown elements and attributes pass through a round trip untouched, and
`copy` is a deep, detached copy.

## Time

FCPXML writes a time as a rational number of seconds with an `s` suffix. ``FxGripFCPXMLTime``
converts in both directions and reduces to lowest terms, so a `CMTime` of 2002/60000 writes as
`1001/30000s`. The typed accessors read and write times directly:

```objc
clip.offset = CMTimeMake(30030, 30000);
CMTime frame = document.resources.formats.firstObject.frameDuration;
```

## Versions and validation

``FxGripFCPXMLDocument/validationProblems`` checks the tree against the schema at the document's
declared version: unknown elements and attributes, attributes a version lacks, missing required
attributes, enumeration values, times, disallowed children, duplicate identifiers, and dangling
references. ``FxGripFCPXMLDocument/minimumVersion`` answers the oldest version that defines
everything the document carries, so a writer can pick a version an older Final Cut Pro reads.
``FxGripFCPXMLDocument/validateAgainstDTDAtURL:error:`` validates with the DTD, taking the
installed Final Cut Pro's when passed nil.

The schema table is generated. After a Final Cut Pro update adds a DTD version, run
`Scripts/make-fcpxml-schema.py` and update the pin in `FxGripFCPXMLSchemaTests`.

## Capture and apply

The API captures the effect's parameters as a filter, or as a document that also carries the
effect resource and a clip:

```objc
id<FxGripFCPXMLAPI_v1> fcpxml = self.apiManager.fcpxmlAPIv1;
FxGripFCPXMLDocument *document = nil;
[fcpxml captureDocument:&document atTime:time options:FxGripFCPXMLCaptureKeyframes];
[document writeToURL:url error:&error];
```

Each parameter becomes a `param` named after the parameter and keyed by its ID; a color writes
as `r g b a`, a point as `x y`, a toggle as `0` or `1`, and a menu as its index.
`FxGripFCPXMLCaptureKeyframes` reads the host's keyframes through `FxKeyframeAPI_v3` into a
`keyframeAnimation`; `FxGripFCPXMLCaptureCustomValues` archives a custom value into a nested
`archive` param.

Applying matches each param by key, then by name when asked, and writes through the presets API
so the plug-in compatibility check and the tag boundary hold. A keyframed param writes at each
keyframe time, with a host keyframe added first where the keyframe API is vended. The options
relax the apply: ignore compatibility, match names, ignore keyframes, ignore the tag boundary,
and bracket the writes in an undo group.

```objc
FxGripFCPXMLDocument *incoming = [FxGripFCPXMLPasteboard documentFromPasteboard:pasteboard error:&error];
[fcpxml applyDocument:incoming atTime:time options:FxGripFCPXMLApplyMatchNames | FxGripFCPXMLApplyUndoGroup];
```

A preset converts to a filter and back without a host through `FxGripPreset (FCPXML)`; the
API's `presetFromFilter:label:` and `filterFromPreset:inDocument:` add the plug-in identity and
the parameter names.

## The template form

Final Cut Pro 13.0.1 lists an FxPlug effect through the Motion template that wraps it, and its
documents name that template:

```xml
<effect id="r3" name="Glow" uid="~/Effects.localized/My Effects/Glow/Glow.moef"/>

<filter-video ref="r3" name="Glow">
    <param name="Amount" key="9999/10003/10007/3/1504710273/1" value="1"/>
</filter-video>
```

- The effect uid is the template's path: a root, `~` for the user's Motion Templates folder or
  `...` for the templates Final Cut Pro ships, then the kind folder, the category, the template's
  folder, and the template file. ``FxGripFCPXMLEffect`` answers `isMotionTemplate`,
  `templateKindFolder`, `templateCategory`, and `templateName`.
- A param key is `9999`, the ids of the template's objects down to the plug-in's node, and the
  FxPlug parameter ID. ``FxGripFCPXMLParam`` answers the ID as `keyParameterID` and the path
  before it as `templateKeyPrefix`.

The ids differ from template to template, and a sandboxed plug-in cannot read the template file.
The plug-in therefore declares the templates that wrap it in the `templates` plugin property
(`kProPlugPlugInX_TemplatesProperty`). An entry is the uid string alone, or a dictionary:

```objc
kProPlugPlugInX_TemplatesProperty: @[
    @{
        @"uid":       @"~/Effects.localized/My Effects/Glow/Glow.moef",
        @"keyPrefix": @"9999/10003/10007/3/1504710273",   // optional
        @"name":      @"Glow",                            // optional; default: the template's name
    },
],
```

Both values come from a document Final Cut Pro exports with the effect on a clip (File > Export
XML). ``FxGripFCPXMLTemplateReference`` holds one such template: it comes from the declaration
(`templateReferences`), from an exported filter (`referenceWithFilter:`), or from both
(`templateReferenceForFilter:`, where the filter supplies what the declaration lacks).

**Reading.** A filter whose effect names a declared template is compatible, and a key path names
its parameter by ID, so an exported filter applies with no name matching:

```objc
FxGripFCPXMLDocument *exported = [[FxGripFCPXMLDocument alloc] initWithContentsOfURL:url error:&error];
[fcpxml applyDocument:exported atTime:time options:FxGripFCPXMLApplyDefault];
```

When the declaration carries a key prefix, a path under another prefix belongs to another node of
the template and writes nothing. ``FxGripPreset`` reads the ID from a key path too.

**Writing.** The `forTemplate:` captures write the template's uid, key paths, and value
encodings. A nil template selects the first declared template that carries a key prefix:

```objc
FxGripFCPXMLDocument *document = nil;
[fcpxml captureDocument:&document forTemplate:nil atTime:time options:FxGripFCPXMLCaptureKeyframes];
```

The `FxPlug:` form stays the default, because it is FxGrip's own exchange form between a workflow
extension and the plug-in.

### Value encodings

Two kinds of value differ between the forms. The encoding follows the form the document is in,
which `valueForm` of ``FxGripFCPXMLParam`` answers: a param keyed by a template key path, or
sitting under a Motion template's effect, is in Final Cut Pro's form
(`FxGripFCPXMLValueFormFinalCutPro` of ``FxGripFCPXMLValueForm``).

| Value | FxGrip's form | Final Cut Pro's form |
| --- | --- | --- |
| Color | The components as the plug-in holds them: `r g b`, or `r g b a` for an RGBA parameter | Three sRGB-encoded components: a plug-in value of 0.25 is `0.537099` |
| Custom value | A nested `archive` param with a base64 keyed archive | The base64 of a Motion `ozml` fragment in `value` |

**Color.** An apply converts the three components from sRGB encoding to the linear value the
plug-in holds. The form carries no alpha: an RGBA parameter keeps the alpha it has, and a capture
for a template does not write it. A plug-in that asks the host for gamma-encoded processing
(`isGammaColorParameters`) holds gamma-encoded colors, so its components pass as written in both
directions. ``FxGripFCPXMLValue`` converts single values with `stringForValue:type:form:` and
`valueForString:type:form:`.

**Custom values.** ``FxGripFCPXMLMotionValue`` reads and writes the fragment. It names the
parameter, carries Motion's flags for the parameter's channel, and holds the parameter's default
and its value. Each of the two is the keyed archive an FxPlug host stores, with the plug-in's
object under `Custom Data`, written in Motion's own text encoding of data. An apply decodes the
value with the parameter's custom value classes. A capture for a template writes the fragment;
it takes the flags and the default from the value Final Cut Pro exported for the parameter when
the ``FxGripFCPXMLTemplateReference`` comes from an exported filter, and otherwise writes
`FxGripFCPXMLMotionDefaultChannelFlags` and the value as its own default.

```objc
FxGripFCPXMLMotionValue *exported = [FxGripFCPXMLMotionValue motionValueWithString:param.value];
id status = [exported objectWithClasses:[NSSet setWithObject:MyStatus.class]];
```

Final Cut Pro exports every parameter, including FxGrip's hidden instance data. A parameter
flagged `kFxParameterFlag_PRESETNOVALUE` gives no value to a capture and takes none from a
filter, so that data stays unapplied.

The encodings are established against the document Final Cut Pro 13.0.1 exported for one plug-in:
an RGB parameter, and two custom parameters whose fragments FxGrip reproduces byte for byte from
their parts. The evidence does not cover an RGBA parameter, a color keyframe, a plug-in with
gamma-encoded processing, a wide-gamut library, or the meaning of Motion's channel flags. Final
Cut Pro's import of a document FxGrip writes in this form is not verified.

## Reaching Final Cut Pro

``FxGripFinalCutPro`` finds the installed application and its DTDs, and opens a document in it,
which imports the document into the open library. ``FxGripFCPXMLPasteboard`` writes a document
under the `com.apple.finalcutpro.xml` type, which Final Cut Pro accepts as a drop, and reads a
document from that type, a dropped file, or a string. A plug-in's inspector cannot start a drag
into the host, so the drag paths serve the workflow extension.

## Topics

### Documents

- ``FxGripFCPXMLDocument``
- ``FxGripFCPXMLVersion``
- ``FxGripFCPXMLTime``
- ``FxGripFCPXMLSchema``
- ``FxGripFCPXMLSchemaElement``
- ``FxGripFCPXMLSchemaAttribute``

### Elements

- ``FxGripFCPXMLElement``
- ``FxGripFCPXMLResources``
- ``FxGripFCPXMLResource``
- ``FxGripFCPXMLFormat``
- ``FxGripFCPXMLAsset``
- ``FxGripFCPXMLMediaRep``
- ``FxGripFCPXMLEffect``
- ``FxGripFCPXMLMedia``
- ``FxGripFCPXMLLocator``
- ``FxGripFCPXMLParam``
- ``FxGripFCPXMLKeyframeAnimation``
- ``FxGripFCPXMLKeyframe``
- ``FxGripFCPXMLFade``
- ``FxGripFCPXMLFilter``
- ``FxGripFCPXMLTemplateReference``
- ``FxGripFCPXMLFilterMask``
- ``FxGripFCPXMLData``
- ``FxGripFCPXMLStoryElement``
- ``FxGripFCPXMLMarker``
- ``FxGripFCPXMLMetadata``
- ``FxGripFCPXMLLibrary``
- ``FxGripFCPXMLEvent``
- ``FxGripFCPXMLProject``
- ``FxGripFCPXMLText``
- ``FxGripFCPXMLTextStyle``

### Parameter values

- ``FxGripFCPXMLValue``
- ``FxGripFCPXMLValueForm``
- ``FxGripFCPXMLMotionValue``
- ``FxGripFCPXMLAPI_v1-protocol``
- ``FxGripFCPXMLAPI_v1-class``
- ``FxGripFCPXMLCaptureOptions``
- ``FxGripFCPXMLApplyOptions``

### Final Cut Pro

- ``FxGripFinalCutPro``
- ``FxGripFCPXMLPasteboard``
- ``FxGripFCPXMLPasteboardType``
