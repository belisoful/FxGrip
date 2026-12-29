# Parameter Data

Mirror each parameter's static properties in the document, because FxPlug does not vend them back to the plugin after creation.

## Overview

``FxGripParameterData`` is an extension in the notification-driven system described in
<doc:ExtensionArchitecture>. FxPlug does not return a parameter's type, flags, parent, menu
items, or selector to the plugin after the parameter is created. This extension captures those
entries from the add notification, persists them to a hidden custom parameter
(`kFxParameterId_ParameterData`), and answers reads for them. It is an
``FxGripCustomExtension``, so its store rides in the custom parameter's value.

The store is a dictionary keyed by parameter ID; each value is that parameter's record. The
record keys alias the parameter property keys the payloads carry: `kExtParameterData_Type`,
`kExtParameterData_Flag`, `kExtParameterData_SubGroup`, `kExtParameterData_MenuItems`, and
`kExtParameterData_Selector`.

## What it observes

- Add parameters → registers the hidden ParameterData custom parameter. It carries no state,
  is never presented or animated, and stays out of the debug view.
- Parameter add → copies the parameter's configuration into the store, keyed by ID.
- Added to document → reads the stored records from the custom parameter. An instance without an add
  pass, such as a duplicate, takes them whole. After an add pass they are merged, as
  <doc:ParameterData#Reopening-a-document> describes.
- Get flags → merges the stored app-mask flag bits into the flags the read reports.
- Set flags → recaptures the app-mask flags on a write, dropping temporary bits first.
- Set menu → recaptures the menu items on a write.
- Parameter remove → drops the parameter's record.
- Flush → persists the store to the custom parameter when it has unsaved changes. An entry that a
  secure archive cannot give back, such as a tagged menu entry, stays out of the written value.

## Reopening a document

The host runs the add pass again when a document opens, so the records start from what the plug-in
declares. The store then lays the saved changes over them:

- An entry that changed while the instance ran → the saved value returns. These are the app-mask flags,
  the menu items, and entries written with `setObject:forKey:toParameter:`.
- An entry that never changed → the value of the running plug-in stays, so a new plug-in version can
  declare another menu or name.
- A parameter that the configuration does not declare and that was added while the instance ran → its
  record returns when the host still has the parameter. Final Cut Pro does not bring such a parameter
  back.
- A parameter that the plug-in no longer declares → its record is dropped.

A record names its changed entries under `kExtParameterData_ChangedKeys` and carries
`kExtParameterData_AddedAtRuntime` when the parameter was added while the instance ran. Opening a
document does not write the store.

Final Cut Pro keeps the selected number of a popup menu and shows the declared entries when a document
opens. The store therefore gives a changed menu back to the host, on the main queue after the
added-to-document callback. A menu that the plug-in builds again on every open stays out with
`forgetMenuChangeOfParameter:`. The About menu and the presets menus do this. A name set while the
instance ran does not return.

## Notification priorities

The store must be current before other observers read it, so the extension reorders three
notifications:

| Notification | Priority | Reason |
| --- | --- | --- |
| `FxGripNotifyAPI_ParameterAddName` | -20 | seed the store before the parameters are constructed, ahead of the effect's -18 capture |
| `FxGripTileableEffectAddedToDocumentName` | -18 | load the stored records early |
| `FxGripTileableEffectFlushName` | -13 | persist after the effect's -14 flag flush, so the flag words it writes are captured this cycle |

## Accessors

The stored records answer reads for the properties FxPlug will not vend:

- `storedType:` → the stored type, or 0 when unknown.
- `storedFlags:` → the stored flags, or 0 when unknown.
- `storedParentId:` → the stored parent group ID, or -1 when unknown.
- `storedMenus:` → the stored menu items, or nil when unknown.
- `storedSelector:` → the stored action selector, or nil when unknown.

`setObject:forKey:toParameter:` writes a value into a record when it differs and marks the
store dirty; `objectForKey:fromParameter:` reads one. `isLoaded` reports whether the store
exists, and `isCacheDirty` reports unsaved changes.

A change stays unsaved when the host refuses the write. Motion offers no setting API until
`-pluginInstanceAddedToDocument` returns, so the first refused change of an instance in a
document is written again from the main queue. The records of the add pass are not: each open
makes them again, and an unchanged document stays unchanged.

## The resolve bridge

At load, the extension observes `FxGripTileableEffectResolveParameterDataName` and answers it
with itself under `FxGripTileableEffectResolvedObjectKey`, so the stored menus and flags reach
a plain host that loads it.

## Topics

### Extension

- ``FxGripParameterData``
- ``FxGripCustomExtension``
- <doc:ExtensionArchitecture>

### The extension's parameter keys

- ``kExtParameterData_AddedAtRuntime``
- ``kExtParameterData_ChangedKeys``
- ``kExtParameterData_Flag``
- ``kExtParameterData_MenuItems``
- ``kExtParameterData_Selector``
- ``kExtParameterData_SubGroup``
- ``kExtParameterData_Type``
