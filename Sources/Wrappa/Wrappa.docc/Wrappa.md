# ``Wrappa``

Check, plan and build `.wap` files into macOS apps.

## Overview

wrappa builds macOS `.app` bundles from `.wap` files, a language shaped like a
Dockerfile. This module is the package's public API: what the `wrappa` CLI
calls, and what an app that builds apps with wrappa (a *caller*) calls the
same way. Every CLI command has its equivalent here.

```swift
import Wrappa
import WrappaWine  // a core module, linked only by callers that use it

let wrappa = try Wrappa(configuration: .init(coreModules: [Wine.self]))
var request = BuildRequest(file: fileURL)
request.destination = .init(appURL)
let report = try await wrappa.lint(request)
let app = try await wrappa.build(request) { event in print(event.kind) }
```

The Wrapp language, the runtime of the apps wrappa builds and the CLI
are documented on the rest of this site, and the shape of this API, call by
call, in *The Swift API* (`docs/swift-api.md`). How the package is put together,
for someone working on it, is in `docs/architecture.md`.

## Topics

### Essentials

- <doc:IntegratingWrappa>
- ``Wrappa/Wrappa``
- ``Configuration``

### Checking and planning

- ``BuildRequest``
- ``Inspection``
- ``LintReport``
- ``Plan``
- ``FormatResult``

### Building and installing

- ``BuildHandle``
- ``BuildEvent``
- ``BuildEvents``
- ``StagedApp``
- ``AppInfo``

### Core modules

- ``CoreModule``
- ``CoreModuleSource``

### Stores, layers and checksums

- ``Stores``
- ``StoreInfo``
- ``Layers``
- ``LayerPruning``
- ``Checksum``

### Failing

- ``WrappaError``
- ``Problem``
- ``SourceLocation``
