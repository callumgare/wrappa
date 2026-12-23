# Integrating wrappa into an app

Build apps from `.wap` files in your own app, as the `wrappa` CLI does.

## Overview

A *caller* is an app that builds apps with wrappa. It depends on the package
by URL and links the products it needs:

```swift
dependencies: [
  .package(url: "https://github.com/callumgare/wrappa", from: "0.1.0")
],
```

- term `Wrappa`: checking, planning, building and installing, and reading a
  built app. The launcher every built app carries ships compiled in its
  resource bundle, `wrappa_Wrappa.bundle`, which the caller's app must hold
  in `Contents/Resources` or beside its executable.
- term `WrappaWine`, `WrappaRosetta`: the core modules, each linked only by
  a caller whose `.wap` files `USE` it, and given to ``Configuration``.
- term `WrappaRuntime`, `WineKit`, `WineHostKit`, `RosettaKit`: for a
  caller that gives its apps a launcher of its own (`APP --executable`).
- term `WrappaExtensionKit`: for a handler the caller answers in-process,
  or one written as a program in Swift.

wrappa needs macOS 15 or later, and so does every app it builds.

### Configure one wrappa for the process

One ``Wrappa/Wrappa`` serves a process. It's `Sendable`, and several builds
may run at once: they share only the caches and the locks, which are safe
across processes too.

```swift
import Wrappa
import WrappaWine

let wrappa = try Wrappa(configuration: .init(
  coreModules: [Wine.self],    // Wine brings Rosetta, which it uses
  caches: .standard,           // or .isolated(at: folder)
  log: { entry in record(entry) }
))
```

A GUI app started by `launchd` has only macOS's folders on its `PATH`, so a
caller that wants its steps to find the person's tools gives
``Configuration/searchPath`` the person's shell's.

### Describe a build

A ``BuildRequest`` names the `.wap` file, the target, the inputs, what the
build may read and request outside the app, and where the app goes.

```swift
var request = BuildRequest(file: fileURL)
request.inputs["game"] = .hostRelativePath(discURL)
request.destination = .init(appURL)
```

Before asking the person anything, ``Wrappa/Wrappa/inspect(_:access:)``
says which inputs each target reads, without needing them.

### Check, plan and build

wrappa goes through four *phases*, named as the extension protocol names
them. The first three have a call here.

| Phase | Started by | Does |
| --- | --- | --- |
| `lint` | ``Wrappa/Wrappa/lint(_:)`` | Parses and checks every stage and branch, and plans the target when nothing else is wrong. Changes nothing. |
| `plan` | ``Wrappa/Wrappa/plan(_:)``, and every build first | Works the target out into a ``Plan``: its steps in run order, custom instructions expanded, what's known filled in, `IF`s decided. |
| `build` | ``Wrappa/Wrappa/build(_:onEvent:)`` | Runs the plan's steps, restoring what layers it can, then signs and installs the app. |
| `launch` | someone opening the app | Runs the launch the build recorded, as the person's app. |

``Wrappa/Wrappa/lint(_:)`` reports every problem, each at its line, and
``Wrappa/Wrappa/plan(_:)`` gives the ``Plan`` a build would carry out. A plan
is deterministic: the same `.wap` file, inputs, Mac and target give the same
steps, in the same order, reading the same values. It encodes to the JSON
`wrappa plan --format json` prints, and decodes from it.
``Wrappa/Wrappa/build(_:onEvent:)`` builds, reporting each ``BuildEvent`` as
it happens, and returns the ``StagedApp``: installed already when the request
had a destination, otherwise staged until ``StagedApp/install(at:replacing:)``
or ``StagedApp/discard()``. The app is installed in one swap, so a failed
build leaves what was at the destination as it was.

The events are those `wrappa build --reporter json` prints. The first after
the start carries the plan's JSON. Each later one about a statement names its
run in that plan, so a reader looks the statement, its place and its values up
there.

``AppInfo`` reads what a built app recorded, without running it.

For a build that outlives the task that started it (a window's),
``Wrappa/Wrappa/startBuild(_:)`` gives a ``BuildHandle`` whose events one
consumer reads, and whose `cancel()` is the one way to cancel it.

A sandboxed caller can't build, as a step's own sandbox can't be made inside
another; it can still inspect, lint, plan and format.

### Fail well

Every failure is a ``WrappaError`` with a stable code, and the problems in a
`.wap` file each carry a ``SourceLocation``, so a caller can show them at their
line or match on the code. A build's failure has its place too, when it has
one: the run it happened in, its statement in the plan, and where that's
written (``WrappaError/run``, ``WrappaError/statement``, ``WrappaError/at``).
