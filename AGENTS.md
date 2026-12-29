# AGENTS.md

## Project Overview

**FxGrip** is a macOS Objective-C framework for Apple's **FxPlug 4 SDK** that provides advanced features and functionality not built into Apple's implementation. It wraps the standard FxPlug API protocols and adds its own APIs (e.g. `FxGripPresetsAPI_v1`, `FxGripParameterTagsAPI_v1`), plugin registrars, parameter management, and host-integration extensions for Final Cut Pro and Motion plugins. The project uses Xcode for building and XCTest for unit testing.

The framework is **macOS-only** (FxPlug hosts are macOS applications). Two primary base classes are `FxGripTileableEffect` and `FxGripTileableGenerator` (see `FxGrip/FxGrip.docc`).

FxGrip itself is Objective-C. Two companion frameworks are **Swift-only**: **`FxGripRealityKit`**, because RealityKit publishes no Objective-C interface, and **`FxGripStoreKit`**, because StoreKit 2 is Swift-only. See "Swift-only: FxGripRealityKit" below; `FxGripStoreKit` follows the same rules at FxGrip's 13.5 floor. A third companion, **`FxGripWorkflow`**, is Objective-C: it links FxGrip and is what a Final Cut Pro workflow extension links.

## Build & Test Commands

The `FxGrip` scheme builds and tests every target: the `FxGrip` framework, `FxGripTests`, the
Swift `FxGripRealityKit` and `FxGripStoreKit` frameworks, the Objective-C `FxGripWorkflow`
framework, and their `*Tests` bundles. The four commands below cover all of them, so the Full
Check stays at four commands.

```bash
# Build all targets (macOS)
xcodebuild -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS' build

# Run unit tests (macOS, arm64 native) — uses FxGrip.xctestplan
xcodebuild -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS' test

# Run unit tests on the x86_64 slice (Rosetta on Apple Silicon)
xcodebuild test -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS,arch=x86_64'

# Run unit tests under AddressSanitizer
xcodebuild test -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS' -enableAddressSanitizer YES

# Validate the DocC catalog
xcodebuild docbuild -project FxGrip.xcodeproj -scheme FxGrip -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

The kernel tests run on checked-in `slangc` output. One test also runs `slangc` itself when the
test process finds it through `FXGRIP_SLANGC` or the `PATH`, and skips otherwise; CI has no
`slangc`. To run it locally, pass the path through the test runner:

```bash
TEST_RUNNER_FXGRIP_SLANGC=/path/to/slangc xcodebuild -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS' -only-testing:FxGripTests/FxGripKernelPipelineTests test
```

### Full Check (required before commit)

Code is commit-ready only when every check below passes.

1. Build + `test` on **macOS arm64** (`platform=macOS`)
2. `test` on the **macOS x86_64** slice (`platform=macOS,arch=x86_64`)
3. `test` under **AddressSanitizer** (`-enableAddressSanitizer YES`)
4. `docbuild` of the DocC catalog

### Continuous integration

`.github/workflows/ci.yml` runs the Full Check on GitHub Actions for every push to `main` and every
pull request. `.github/actions/setup-fxgrip` selects Xcode and installs two dependencies that
cannot enter this public repository, each from a private repository through its own read-only
deploy key:

- `belisoful/FxPlug-SDK` → Apple's `FxPlugSDK.pkg` at the root of tag `v<version>`, secret
	`FXPLUG_SDK_DEPLOY_KEY`, version from the `FXPLUG_SDK_VERSION` Actions variable.
- `belisoful/FxFactory-SDK` → a link-only `FxFactory.framework` stub (headers, module map, `.tbd`)
	at the root of tag `v<version>`, installed into `/Library/Frameworks`, secret
	`FXFACTORY_SDK_DEPLOY_KEY`, version from the `FXFACTORY_VERSION` Actions variable.
- `belisoful/FxPlug-SDK` tag `workflow-v<version>` → Apple's `WorkflowExtensionSDK.sdk` folder at
	the root, installed into `/Library/Developer/SDKs`, the same deploy key, version from the
	`WORKFLOW_SDK_VERSION` Actions variable.

`FxGripFxFactoryProvider.m` imports `<FxFactory/FxFactory.h>` and the target weak-links FxFactory, so every
build needs the framework headers. `Scripts/make-fxfactory-stub.sh --publish <clone>` builds the
stub from the installed framework and publishes it as a new tag. Fork pull requests receive no
secrets, so their macOS jobs skip.

`.github/workflows/dependency-watch.yml` checks fxfactory.com daily and opens an issue when an
FxFactory release is newer than the newest stub. FxPlug SDK releases are listed only behind an
Apple Developer sign-in, so the scheduled Claude task `fxplug-sdk-version-check` reads the
downloads page weekly in the in-app browser and opens an issue for a newer SDK.

### Diagnostic build flags

Off by default. Each is opt-in through the target's preprocessor macros and compiles out of a
Release build whatever its value.

| Flag | Effect |
| --- | --- |
| `FXGRIP_LOG_HOST_API_METHODS` | Logs every selector the host's API manager implements, once per effect instance. Use it to find out what a given host actually vends. |

```bash
xcodebuild -project FxGrip.xcodeproj -scheme FxGrip -configuration Debug -destination 'platform=macOS' GCC_PREPROCESSOR_DEFINITIONS='$(inherited) FXGRIP_LOG_HOST_API_METHODS=1' build
```

## SDK and Host Requirements

- **FxPlug SDK** — the project links `FxPlug.framework` from `/Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks/`. The FxPlug 4 SDK must be installed at that path to build.
- **FxFactory.framework** — weak-linked from `/Library/Frameworks/` (installed by the FxFactory app); `FxGripFxFactoryProvider.m` imports its header, so the public headers compile without the SDK.
- **PluginManager.framework** — linked from `/Library/Developer/Frameworks/` (installed by the FxPlug SDK / Pro Apps).
- **Workflow Extensions SDK** — the `FxGripWorkflow` and `FxGripWorkflowTests` targets add `/Library/Developer/SDKs/WorkflowExtensionSDK.sdk` to `ADDITIONAL_SDKS` and compile against its `ProExtensionHost.framework` headers (`FCPXHost.h`) and `usr/include/ProExtension/ProExtension.h`. Nothing in this project links the SDK's `.tbd` stub or its `libProExtension.a`: the library belongs in a workflow extension's executable, and `FxGripFinalCutHost` resolves its `ProExtensionHostSingleton` with `dlsym`. SDK 1.0.3 is installed on the dev Mac (receipt `com.apple.pkg.WorkflowExtensionsSDK`); CI installs it from the FxPlug SDK repository.
- **Deployment target** — macOS 13.5 (framework target); build with a current Xcode.
- **No private Apple APIs** — plugins that ship this framework must not call private methods in Apple's APIs; FxPlug hosts (Final Cut Pro, Motion) run plugins out-of-process and Apple validates behavior.
- **FxPlug ships no clang module map.** `Modules/FxPlug/module.modulemap` supplies one for both `FxPlug` and `PluginManager`, using absolute paths into the SDK. The `FxGrip` target defines a module (`DEFINES_MODULE = YES`) so Swift can import it, and passes this file to the module verifier through `OTHER_MODULE_VERIFIER_FLAGS`. Keep `/Library/Developer/Frameworks` out of `FRAMEWORK_SEARCH_PATHS`: its `FxPlug.framework` and `PluginManager.framework` carry no headers and would shadow the SDK copies.

## Project Structure

- `FxGrip/` — Framework source (synchronized folder groups: files added on disk are picked up by Xcode automatically)
  - Root: umbrella header `FxGrip.h`, shared types `FxGripTypes.h`, error domain `FxGripErrors.h`, memory-management macros `FxGrip_ARC.h`
  - `APIAccessing/` — wrappers around FxPlug host API protocols plus FxGrip-added APIs (`FxGripAPIAccessing`, `FxGripCommonAPI`, `FxGripAPINotifications`, versioned parameter creation/retrieval/setting/dynamic/timing wrappers, FxGrip-owned `*API_v1` classes for custom creation, grouping, tags, meta, bounds, info, presets, and FCPXML, `FxGripPreset`)
  - `CustomParameter/` — custom parameter value classes and delegates for custom views (`FxGripDictionary`, `FxGripInterpolatingDictionary`, `FxGripFrameData`, `FxGripPathData`, `FxGripPathGeometry`, `FxGripMetaManager`, `FxGripOOBParameterAccess`)
  - `Extensions/` — effect extensions (`FxGripExtension`, `FxGripExtensionSystem`, `FxGripAboutMenu`, `FxGripAnalysis`, `FxGripDebugMenu`, `FxGripGoogleAnalytics`, `FxGripI18N`, `FxGripInstanceTracker`, `FxGripMLCache`, `FxGripMLClip`, `FxGripMeta`, `FxGripParameterData`, `FxGripRegression`, `FxGripWindow`)
    - `Licensing/` — the store-neutral `FxGripLicensing` extension, the `FxGripLicensingProvider` protocol, `FxGripLicenseEntitlement`, and `FxGripFxFactoryProvider` (the only file that imports the FxFactory SDK)
    - `ParameterExtensions/` — extensions that are also effect parameters (`FxGripParameterExtension`, `FxGripCustomExtension`, `FxGripToggleExtension`)
  - `FCPXML/` — the Final Cut Pro interchange format (`FxGripFCPXMLDocument`, `FxGripFCPXMLElement` and the typed element classes, `FxGripFCPXMLSchema` over the generated `FxGripFCPXMLSchemaTable.m`, `FxGripFCPXMLTime`, `FxGripFCPXMLVersion`, `FxGripFCPXMLValue`, `FxGripFCPXMLPasteboard`, `FxGripFinalCutPro`, `FxGripPreset+FCPXML`). `FxGripFCPXMLTemplateReference`, in `FxGripFCPXMLFilter.h`, is the Motion template form Final Cut Pro uses for an FxPlug effect: the template uid and the `9999/…/<parameter ID>` key path. That form encodes two values its own way, selected by `FxGripFCPXMLValueForm`: a color as three sRGB-encoded components, and a custom value as a Motion `ozml` fragment, which `FxGripFCPXMLMotionValue` in `FxGripFCPXMLValue.h` reads and writes. `FxGripFCPXMLSchemaTable.m` is generated by `Scripts/make-fcpxml-schema.py` from the DTDs inside Final Cut Pro; do not edit it by hand.
  - `Workflow/` — the plug-in side of the link to a Final Cut Pro workflow extension (`FxGripWorkflowMailbox`, the App Group mailbox both sides share, and `FxGripWorkflowRelay`, the extension gated by the `workflow` plugin property)
  - `Inference/` — ML inference layer (`FxGripInferenceBackend` protocol, `FxGripInferenceRequest`, `FxGripInferenceResult`, `FxGripInferenceBridge`, `FxGripPassthroughBackend`, and the `FxGripMLImageEffect`, `FxGripMLVideoEffect`, `FxGripMLImageGenerator`, `FxGripMLVideoGenerator` templates)
  - `OnScreenControls/` — on-screen controls (`FxGripOnScreenControl` base class, `FxGripOSCPart`, `FxGripOSCPathPart`, `FxGripPointOSC`, `FxGripObjectTrackerOSC`, the `FxGripOSC.metal` shader)
  - `Shader/` — shader effects (`FxGripShaderMetadata`, the JSON5 metadata scanner; `FxGripShaderPipeline`, `FxGripShaderEffect`, and `FxGripShaderGenerator`, the Metal fragment path; `FxGripShaderGeometry`, the placements and draw areas both paths resolve; `FxGripKernelLayout`, `FxGripKernelPipeline`, and `FxGripKernelEffect`, the Slang compute kernel path; `GripKernel.slang`, the kernel module shipped as a framework resource). `FxGripTests/Shader/Fixtures/` holds kernels with the `.metal` and `.json` that `slangc` emitted for them, so the tests need no `slangc`; regenerate them with `Scripts/fxgrip-slang.sh` after a module change.
  - `Parameters/` — parameter model (`FxGripParameter`, `FxGripParameterFlags`, the `*Library.m` parameter library fragments, `NSView+FxGrip`)
    - `Common/` — classes for the standard FxPlug parameter types, plus the convenience header `FxGripAllParameters.h`
    - `Analyzer/`, `Banner/`, `Capsule/`, `Curve/`, `CurveSet/`, `Divider/`, `LiveImage/`, `ObjectTracker/`, `Point/`, `Presets/`, `Progress/`, `Random/`, `Section/`, `Status/`, `Switch/`, `TrackingOpacity/`, `Video/`, `WebView/` — one folder per FxGrip custom control
  - `Space/` — engine-neutral base of the 3D Space subsystem (`FxGripSpaceEffect`, `FxGripSpaceMotion`, `FxGripPhysicsBake`, `FxGripPhysicsSimulationStore`, `FxGripParticleInteraction`, `FxGripParticleRand`, the `FxGripFMM*` Fast Multipole Method classes)
    - `SceneKit/` — SceneKit engine (`FxGripSceneKitEffect`, `FxGripSceneKitBackend`, the Metal and physics backends, `FxGripParticleSystem`, `SCN*` categories)
  - `Tracking/` — `FxGripObjectTracker`, the Vision-backed object tracking engine
  - `Utilities/` — base classes `FxGripTileableEffect` (+ `Analyze`, `ColorGamut`, `CustomUI`, `Extensions`, `Notifications`, `OOBParameterAccess`, `Parameters`, `PluginProperties`, `ProjectProperties`, `Timing`, `Versioning` categories) and `FxGripTileableGenerator`, host contracts (`FxGripEffectHost`, `FxGripPluginHost`, `FxGripPrincipalDelegate`), helpers (`FxGripMTLDeviceCache`, `FxGripMTLPipelineOptions`, `FxGripParameterUtility`, `FxGripPluginInfo`, `FxGripRect`, `FxGripColorGamut`, `FxGripTimecode`, `FxGripEventModifiers`, `FxGripImageBuffer`, `FxGripTextImage`, `FxGripWatermark`, `FxGripURLWhitelist`, `FxGripCodeSignature`), categories on FxPlug and Foundation classes
    - `Registrars/` — plugin registrars (`FxGripStaticRegistrar`, `FxGripClassRegistrar`, `FxGripConfigRegistrar`, `FxGripDynamicRegistrar`) and registration data (`FxGripPluginData`, `FxGripPluginGroupData`, `FxGripRegisteredPlugin`)
    - `Object Extensions/` — `FxGripPrimeNumbers`, the table of 16-bit primes
  - `Resources/` — FxPlug timing reference images and a link to Apple's timing documentation
  - `FxGrip.docc/` — DocC catalog (articles at the root, symbol extension files in `Extensions/`, images in `Resources/`)
- `FxGripRealityKit/` — **Swift-only** RealityKit render engine for the 3D Space subsystem (separate framework target, macOS 15.0 floor, own DocC catalog)
- `FxGripRealityKitTests/` — Swift XCTest unit tests for that framework (synchronized group)
- `FxGripStoreKit/` — **Swift-only** Mac App Store licensing provider (`FxGripStoreKitProvider` for the plugin, `FxGripStoreKitStore` for the wrapper app, the shared `FxGripStoreKitEntitlementRecord` store; separate framework target, macOS 13.5 floor, own DocC catalog). StoreKit is unsupported in app extensions, so the wrapper app owns every StoreKit call and the plugin reads records from the App Group container. `FxGripStoreKitRegistration.m` is the one Objective-C file: its `+load` registers the provider.
- `FxGripStoreKitTests/` — Swift XCTest unit tests for that framework (synchronized group)
- `FxGripWorkflow/` — **Objective-C** companion framework for a Final Cut Pro workflow extension (`FxGripWorkflowViewController`, the principal view controller base with FCPXML drag and drop; `FxGripFinalCutHost`, the host client over Apple Events and the optional ProExtensionHost; `FxGripWorkflowClient`, the extension's side of the mailbox; separate framework target that links FxGrip, macOS 13.5 floor, own DocC catalog). `FxGripFinalCutHost.m` compiles against the headers of Apple's Workflow Extensions SDK (see SDK and Host Requirements) and links nothing from it; the extension executable links the SDK's `libProExtension.a`.
- `FxGripWorkflowTests/` — XCTest unit tests for that framework (synchronized group)
- `FxGripOfxAdapter/`, `FxGripAEAdapter/` — **C++20** adapters that run a native OfxGrip or AEGrip plug-in as an FxGrip one (two static library targets, macOS 13.5 floor; a plug-in links one of them). `include/`, `src/` and `external/` are unedited copies of the sibling library's host-free files at the commit `import.json` names; `bridge/` is FxGrip's own code. Never edit a copy: fix it in the sibling library, then import it again. The adapters never include each other. `Information/Adapters Design.md` states the rules.
- `FxGripOfxAdapterTests/`, `FxGripAEAdapterTests/` — XCTest unit tests for the adapters (synchronized groups). `FxGripAEAdapterTests/Examples/` holds copies of plug-in sources from AEGrip-Examples; `FxGripOfxAdapterTests/Effects/` holds effects written for the tests.
- `FxPlugStub/` — test-only stand-ins for the FxPlug classes FxGrip references directly (`FxPlugStub` target, embedded by the test bundles)
- `Modules/FxPlug/module.modulemap` — repo-owned clang module map for Apple's FxPlug SDK and PluginManager, which ship none; required for any Swift target that imports FxGrip
- `Modules/FxPlugStub/module.modulemap` — test-only clang module for `FxPlugStub`, imported by Swift test targets
- `FxGripTests/` — XCTest unit tests (synchronized group: files added to this folder are compiled automatically). Subfolders mirror `FxGrip/`. `Support/` holds shared test support code and `Integration/` holds tests that span classes.
- `FxGrip.xcodeproj/` — Xcode project file (targets: `FxGrip` framework, `FxGripTests` unit-test bundle, `FxGripRealityKit` framework, `FxGripRealityKitTests` unit-test bundle, `FxGripStoreKit` framework, `FxGripStoreKitTests` unit-test bundle, `FxGripWorkflow` framework, `FxGripWorkflowTests` unit-test bundle, `FxGripOfxAdapter` and `FxGripAEAdapter` static libraries with their `FxGripOfxAdapterTests` and `FxGripAEAdapterTests` unit-test bundles, `FxPlugStub` test framework)
- `FxGrip.xctestplan` — Test plan configuration (parallelizable)
- `Frameworks/` — vendored binary frameworks (see below)
- `Information/` — reference material (design documents, FCP preset XML samples)
- `Scripts/` — developer tooling (`make-fxfactory-stub.sh`, `make-fcpxml-schema.py`, `fxgrip-slang.sh`, `pluginkit-manager.sh`), documented in `Scripts/README.md`
- `agents/` — `FxPlug_ChangeLog.md`, the symbol-level change log of the FxPlug SDK
- `Apple FxPlug Bugs.md` — the bugs found in Apple's FxPlug, its hosts, headers, and examples, each with the version it is found in and the version that fixes it
- `Apple FxPlug Requests.md` — features FxPlug does not have
- `.github/` — CI and dependency-watch workflows, the `setup-fxgrip` composite action, issue and pull request templates, Dependabot

### Vendored: BEFoundation.framework

`Frameworks/BEFoundation.framework` is a vendored **binary** build of the standalone upstream repo (`github.com/belisoful/BEFoundation`). Do not edit files inside the vendored framework. To change BEFoundation behavior, edit the upstream repo, build its Release framework, and replace the vendored copy.

## Apple FxPlug Bugs

A session that finds a bug in FxPlug, in the way Final Cut Pro or Motion hosts a plug-in, in Apple's headers, or in Apple's examples adds it to `Apple FxPlug Bugs.md`. When a new FxPlug SDK, Final Cut Pro, or Motion version arrives, test the open entries again and record the version that fixes each one. The file's Maintenance section has the procedure.

## Code Conventions

- Objective-C header/implementation pattern (.h/.m files)
- Tests follow the naming pattern: `<ClassName>Tests.m`
- `if` statements always use a block (`{}`), never a single-line body.
- Uniform Access Principle / self-encapsulation: read and write state through accessors, not direct ivar access.
- Extract Method → Predicate/Guard Clause (Fowler) is preferred over nested conditionals.
- **Backward compatibility** — point releases must stay backward compatible. Minor releases may break, but minimize the breaks.
- Document the introducing version on new public methods and classes.
- **Category methods on Apple classes must not reuse Apple method names.** Apple attaches private same-named categories at runtime, and duplicate resolution is undefined. Public: descriptive non-Apple names; private helpers should avoid the "common name" or prefix with "fxg_". Verify the selector at runtime, not just in headers.
- Versioned API classes (`*API_v3` … `*API_v7`) mirror FxPlug protocol versions. The FxGrip-owned `*API_v1` classes are APIs no host vends, versioned on their own. A semantic change goes in a new versioned class; a shipped class keeps its semantics.

## Swift-only: FxGripRealityKit

`FxGripRealityKit` is the one Swift target in the project. It exists because RealityKit publishes no
Objective-C interface: `RealityFoundation` ships a Swift module, and the `.h` files inside
`RealityKit.framework` are Metal shader headers. A RealityKit engine cannot be written in
Objective-C, so it is not a port of the SceneKit engine and does not mirror its architecture.

- **Scope** — Swift is confined to this framework and its tests. FxGrip stays Objective-C, and a
  plugin that requires Objective-C subclasses `FxGripSceneKitEffect` instead.
- **Deployment floor** — macOS 15.0, for `RealityRenderer`. FxGrip's own floor stays at 13.5, so
  linking `FxGripRealityKit` raises a plugin's floor. The target's floor makes `@available` gating
  unnecessary inside the module.
- **Objective-C exposure** — only the effect class is `@objc`, so a host registrar instantiates it by
  name. The rest of the API is Swift-native.
- **Main actor** — `RealityRenderer` and the entity graph are `@MainActor`. The host renders frames
  concurrently on many threads, so RealityKit work is scheduled onto the main actor and the render
  thread waits for it. Never touch a RealityKit type off the main actor.
- **Documentation** — Swift uses `///` doc comments, which DocC reads. The file-header block keeps the
  `/*! @file ... */` form the Objective-C sources use. The Documentation Style rules below apply
  unchanged.
- **Module map** — the target passes `Modules/FxPlug/module.modulemap` to the clang importer through
  `OTHER_SWIFT_FLAGS`. A new Swift target that imports FxGrip needs the same flag.
- **Designated initializer** — `FxGripTileableEffect` declares `initWithAPIManager:` with
  `NS_DESIGNATED_INITIALIZER`. Keep it that way. Swift applies a subclass's stored-property defaults
  only when the initializer it inherits is declared on the class; without the declaration every
  stored property in a Swift subclass reads as zeroed memory, and an object-typed one crashes the
  first code that touches it. `FxGripRealityKitEffectTests` covers this.

## Code Comments

The bar for a comment is high. Code should explain itself through clear naming and
structure; comments are reserved for what the code cannot express.

- Use HeaderDoc `/*! ... */` blocks for public types, methods, and properties — the
  established house style. Put multi-sentence rationale in the method's `@discussion`.
- Write an inline `//` comment ONLY when it documents something non-obvious the code cannot
  state on its own: a subtle invariant (e.g. "must run on the access queue"), an external
  constraint or platform quirk (e.g. an FxPlug host API that returns nil with no error), or
  a deliberate omission a maintainer might otherwise "fix".
- Do NOT narrate what the code obviously does, restate the method name, or leave
  historical / "FIX:" / "previously the code did X" / "regression" justifications. The diff
  and commit message carry that — not the source.
- Prefer one terse line over a paragraph. If a comment needs several lines, it usually
  belongs in the HeaderDoc `@discussion`, not inline.
- The same bar applies to test code: the test method name should describe intent; add a
  comment only for a non-obvious setup or invariant.

## Documentation Style (enforced)

HeaderDoc blocks and comments are technical documentation written with direct technical statements.
Language and National Variety: English — American.
Qualities of the writing: clear, thorough, easy to comprehend, not verbose (brevity), timeless, integrated, wholistic.
Tense: Present — tuned for ease of comprehension.

_Banned constructions_:
- **Antithesis / "not merely X — it Ys"**: no "does not just X, it Ys", "is not a Y, it's a Z", "rather than X, it Ys". State what it does, once.
- **Em-dash dramatic asides** used for emphasis or reveal ("— and that's the point"). Use a period or plain clause.
- **Editorializing / filler.**
- **Rule-of-three rhetorical lists** and build-up sentences. One fact per sentence.

The build enables `-Wdocumentation` and `-Wdocumentation-unknown-command`, so a doc comment
attached to a declaration must use only tags clang recognizes. HeaderDoc tags clang does not know —
`@field`, `@group`, `@description`, `@default` — warn; use `@discussion` with a markdown list
instead. The first paragraph of a tag keeps the aligned continuation indent. Every paragraph or
list that follows a blank line sits at the tag column (a single tab), with a list item's wrapped
lines at a tab plus two spaces. The aligned indent is past markdown's four-space threshold, so a
later paragraph there renders as a code block, and consecutive indented paragraphs merge into one.
DocC drops `@constant` lines and renders their wrapped lines as code, so each enum case carries its
own `/*! ... */` comment instead. Read the generated page, not just the warning count. A file block that lands directly before a declaration is parsed as that declaration's
documentation, which is why the `*Library.m` fragments give their first method its own block. The
`FxPlugStub` target opts out, because it mirrors Apple's headers verbatim.

Prefer subject–verb–object declaratives, and bullet lists of `condition → result` where appropriate. Documentation informs and describes; it is not persuasive writing. Documentation additions, changes, and removals are integrated into the surrounding text at each level of detail.

## Adding New Source Files

1. Add .h and .m files to the appropriate `FxGrip/` subfolder (synchronized groups: the files are picked up automatically)
2. Add a corresponding test file to the matching subfolder of `FxGripTests/` (also synchronized — compiled automatically)
3. Mark new public headers `Public` in the target's build phases when they are part of the framework API
4. Add the public header to the umbrella `FxGrip.h`. Every `Public` header must appear there, or the module verifier fails.
5. Inside a framework header, import with angle brackets (`#import <FxGrip/FxGripTypes.h>`), never quotes. Quoted includes fail the module verifier.

Swift files go in `FxGripRealityKit/`, tests in `FxGripRealityKitTests/` (both synchronized). They have no umbrella header and no public-header marking. A `.metal` file in `FxGripRealityKit/` compiles into the framework's `default.metallib`, loaded with `makeDefaultLibrary(bundle:)`.

Objective-C sources for the workflow companion go in `FxGripWorkflow/`, tests in `FxGripWorkflowTests/` (both synchronized). A new public header there is listed in the folder's exception set in the project file and imported by the umbrella `FxGripWorkflow.h`; the target links FxGrip, so its headers import `<FxGrip/...>` with angle brackets.

## Key Dependencies

- FxPlug.framework (FxPlug 4 SDK, `/Library/Developer/SDKs/FxPlug.sdk`)
- PluginManager.framework (`/Library/Developer/Frameworks`)
- ProExtensionHost.framework headers and ProExtension.h (Workflow Extensions SDK, `/Library/Developer/SDKs/WorkflowExtensionSDK.sdk`; `FxGripWorkflow` target, headers only)
- BEFoundation.framework (vendored, `Frameworks/`)
- Foundation.framework / AppKit.framework / Cocoa.framework
- CoreMedia.framework, CoreImage.framework, Metal.framework, Accelerate.framework, WebKit.framework
- AVFoundation.framework, AVKit.framework, ImageIO.framework (the video control and the preset browser)
- RealityKit.framework / RealityFoundation (Swift-only, `FxGripRealityKit` target, macOS 15.0+)
- StoreKit.framework (Swift-only, `FxGripStoreKit` target)
- Security.framework (the workflow mailbox and the host client read the process entitlements; `FxGripCodeSignature` reads the entitlements in a code signature)
- XCTest.framework (for tests)

## Git Workflow

Several agent sessions work on this repository at once, and the main checkout holds their
uncommitted files. Each session works in its own git worktree and commits directly on `main`.
Sessions do not create feature branches, open pull requests, or merge through pull requests.

1. Create a detached worktree at the current `main`. Git checks out a branch in only one worktree,
	so the worktree stays detached:
	`git fetch origin && git worktree add --detach <scratch dir>/wt origin/main`
2. Make the change in that worktree and run the Full Check there with a private
	`-derivedDataPath`.
3. Commit in the worktree and push to `main`: `git push origin HEAD:main`. A rejected push →
	`git fetch && git rebase origin/main`, re-run the affected tests, and push again.

- Never `git checkout`, `git add`, or commit in the main checkout. Other sessions' uncommitted
	work lives there.
- A branch left from earlier work → merge it into `main`, then pull `main`.
- The developer approves commits and pushes in advance (2026-12-05). A session commits and pushes
	once the Full Check passes.

## Safeguards (Anti-Patterns)

Required without exception:

- **NEVER** run `git clone/mv/restore/rm/branch/merge/rebase/reset/pull` without developer approval first.
	Commits and pushes are approved in advance (Git Workflow).
- **NEVER** run `rm` on any path without developer approval first.
- **NEVER** erase or overwrite files for the task of unit testing — the changes being tested must be preserved.
- **NEVER** delete a file or folder until its associated task is completely finished.
- **NEVER** add Claude attribution (a `Co-Authored-By: Claude` trailer or a "Generated with Claude Code" line) to any commit, tag, or pull request, in this repository or any other.
