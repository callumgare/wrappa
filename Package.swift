// swift-tools-version: 6.0
// The package's targets are its layers, split by who needs them, so a built app
// carries only what runs a launch: docs/architecture.md § "The targets".

import PackageDescription

let package = Package(
  name: "wrappa",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "Wrappa", targets: ["Wrappa"]),
    .library(name: "WrappaRuntime", targets: ["WrappaRuntime"]),
    // What an executable handler written in Swift links: docs/swift-api.md § "Where it lives".
    .library(name: "WrappaExtensionKit", targets: ["WrappaExtensionKit"]),
    // The core module rosetta, and its library, which a caller's own launcher uses too:
    // docs/swift-api.md § "Where it lives".
    .library(name: "WrappaRosetta", targets: ["WrappaRosetta"]),
    .library(name: "RosettaKit", targets: ["RosettaKit"]),
    // The library the wine module is built on, which a caller's own launcher uses too:
    // docs/modules/wine.md § "The libraries".
    .library(name: "WineKit", targets: ["WineKit"]),
    // Wine's host mode, which shows a program's windows as the app's own, for a caller's own
    // launcher: docs/modules/wine.md § "The libraries".
    .library(name: "WineHostKit", targets: ["WineHostKit"]),
    // The core module wine: docs/swift-api.md § "Where it lives".
    .library(name: "WrappaWine", targets: ["WrappaWine"]),
  ],
  targets: [
    // The parser and the syntax tree.
    .target(name: "WrappaSyntax"),
    // Writing code instructions and handlers: WrappaInstruction and every other extension
    // point's protocol, StepContext, signatures, values, the protocol's messages and its
    // server, which answers in a program or in-process. A public product, on Foundation alone.
    .target(name: "WrappaExtensionKit"),
    // macOS's C libraries the SDK has no headers for (libarchive), declared by hand.
    // Everything it links is in /usr/lib, so the launcher may link it.
    .target(name: "CWrappaSystem", linkerSettings: [.linkedLibrary("archive")]),
    // hdiutil's attach, detach, create and convert under the attach lock, shared by wrappa's
    // unpacker and WineKit: docs/internals/wine.md § "Disk images". Named
    // without wrappa and depending on no other target; never a product.
    .target(name: "DiskImages"),
    // wrappa's own instructions that do work, written against WrappaExtensionKit.
    .target(
      name: "WrappaCoreInstructions",
      dependencies: ["WrappaExtensionKit", "CWrappaSystem", "DiskImages"]),
    // What both the planner and the launcher compute: operators, values written as text,
    // and the tagged expressions a plan keeps for a value known only when reached.
    .target(name: "WrappaValues", dependencies: ["WrappaExtensionKit"]),
    // Binding, values, scopes, checks and the plan.
    .target(
      name: "WrappaPlanner",
      dependencies: [
        "WrappaSyntax", "WrappaExtensionKit", "WrappaCoreInstructions", "WrappaRuntime",
        "WrappaValues",
      ]),
    // Stores' folders, declarations and locks: what running an app must share with builds.
    .target(name: "WrappaRuntime"),
    // Running steps: RUN's sandbox, processes, mounts, executable handlers.
    .target(
      name: "WrappaExecutor",
      dependencies: [
        "WrappaRuntime", "WrappaExtensionKit", "WrappaCoreInstructions", "WrappaValues",
        "CWrappaSystem", "DiskImages",
      ]),
    // Every core module's handlers, written by Scripts/rebuild-core-modules: what the
    // launcher serves a plan's core handlers from
    // (docs/internals/handlers.md § "Core modules, compiled in").
    .target(
      name: "WrappaCoreModules",
      dependencies: [
        "WrappaCoreInstructions", "WrappaExtensionKit", "WrappaTestcoreHandlers",
        "WrappaRosettaHandlers", "WrappaWineHandlers",
      ]),
    // Rosetta on Apple silicon, as an app needs it: plain Swift, no AppKit, depending on no
    // wrappa target (docs/modules/rosetta.md § "A caller's own launcher").
    .target(name: "RosettaKit"),
    // Wine, as an app needs it: plain Swift, no AppKit, depending on no wrappa target
    // (docs/modules/wine.md § "The libraries").
    .target(name: "WineKit", dependencies: ["DiskImages"]),
    // The app-embedded protocol's header, copied from wine-mac-builds unchanged, and sending
    // and receiving one message over Mach. C compiled at build time; libbsm is in /usr/lib.
    .target(name: "WineHostProtocol", linkerSettings: [.linkedLibrary("bsm")]),
    // Wine's host mode: the service Wine's Mac driver connects to, and the AppKit host that
    // shows a program's windows as the app's own. Depends on WineKit and no wrappa target;
    // the launcher doesn't link it.
    // Sources/WineHostKit/WineHostKit.docc/HostMode.md § "A program's windows in the app's own"
    .target(name: "WineHostKit", dependencies: ["WineKit", "WineHostProtocol", "DiskImages"]),
    // The rosetta module's handlers: ROSETTA::REQUIRE, an adapter over RosettaKit, and the
    // helper's files, written by Scripts/rebuild-core-modules.
    .target(name: "WrappaRosettaHandlers", dependencies: ["WrappaExtensionKit", "RosettaKit"]),
    // The core module rosetta, `Rosetta`, written by Scripts/rebuild-core-modules.
    .target(name: "WrappaRosetta", dependencies: ["Wrappa", "WrappaRosettaHandlers"]),
    // The wine module's handlers: WINE::INSTALL, WINE::PREFIX's code instructions, its
    // command runner and path scheme, adapters over WineKit, and its table of versions,
    // written by Scripts/rebuild-core-modules.
    .target(
      name: "WrappaWineHandlers",
      dependencies: [
        "WrappaExtensionKit", "WineKit", "WrappaRosettaHandlers", "WrappaRuntime",
      ]),
    // The core module wine, `Wine`, written by Scripts/rebuild-core-modules.
    .target(name: "WrappaWine", dependencies: ["Wrappa", "WrappaWineHandlers", "WrappaRosetta"]),
    // testcore's handlers, a core module only tests have, compiled in debug builds only
    // (docs/testing.md § "testcore and the modules' stand-ins"); never a product.
    .target(
      name: "WrappaTestcoreHandlers", dependencies: ["WrappaExtensionKit"],
      path: "Tests/WrappaTestcoreHandlers"),
    // The launcher's revision, a hash of its sources, written by Scripts/rebuild-launcher.
    .target(name: "WrappaLauncherRevision"),
    // The public API.
    .target(
      name: "Wrappa",
      dependencies: [
        "WrappaSyntax", "WrappaExtensionKit", "WrappaCoreInstructions", "WrappaPlanner",
        "WrappaRuntime", "WrappaExecutor", "WrappaLauncherRevision", "WrappaValues",
        "WrappaTestcoreHandlers",
      ],
      // The launcher, built universal by Scripts/rebuild-launcher and checked in:
      // docs/internals/launcher.md § "How it ships" - the launcher ships compiled.
      resources: [.copy("Resources/wrappa-launcher"), .copy("Resources/GenericWrappIcon")]
    ),
    // A launch's logic, with no AppKit: reading launch.json, running it, its log, what
    // its UI is asked to show (docs/app-runtime.md § "Launching").
    .target(
      name: "WrappaLaunch",
      dependencies: [
        "WrappaExecutor", "WrappaRuntime", "WrappaCoreInstructions", "WrappaExtensionKit",
        "WrappaValues",
      ]),
    // The launcher every app carries: no parser, no planner.
    .executableTarget(
      name: "wrappa-launcher",
      dependencies: [
        "WrappaLaunch", "WrappaLauncherRevision", "WrappaCoreModules", "WineHostKit", "WineKit",
        "WrappaExtensionKit",
      ]
    ),

    // Shared by the test targets only; never a product.
    .target(name: "WrappaTestSupport", path: "Tests/WrappaTestSupport"),
    // The long-running processes process fixtures start (Tests/Fixtures/README.md); never
    // a product. `swift test` builds it beside the test bundles.
    .executableTarget(name: "wrappa-test-helper", path: "Tests/WrappaTestHelper"),
    // Wine's Mac driver played in a process of its own, so the window host's tests check
    // its rights across two rights spaces; never a product. `swift test` builds it beside
    // the test bundles.
    .executableTarget(
      name: "wine-host-test-driver", dependencies: ["WineHostProtocol"],
      path: "Tests/WineHostTestDriver"),
    // The kit types the handler fixtures' kit cases drive, linked by the test handler and,
    // for the in-process transport, by the tests; never a product.
    .target(
      name: "WrappaTestHandlerTypes", dependencies: ["WrappaExtensionKit"],
      path: "Tests/WrappaTestHandlerTypes"),
    // The executable handler the handler fixtures register and drive: a transcript's
    // replay, and the kit types as one program (Tests/Fixtures/README.md, under
    // `handlers/`); never a product. `swift test` builds it beside the test bundles.
    .executableTarget(
      name: "wrappa-test-handler",
      dependencies: ["WrappaExtensionKit", "WrappaTestHandlerTypes"],
      path: "Tests/WrappaTestHandler"),

    // testcore's handlers as a program, which the handlers/core-both-ways-* cases compare
    // with the same types served in-process; never a product.
    .executableTarget(
      name: "wrappa-testcore-handler", dependencies: ["WrappaTestcoreHandlers"],
      path: "Tests/WrappaTestcoreHandler"),
    // The rosetta module's handlers as a program, for the handlers/rosetta-both-ways-*
    // cases; never a product.
    .executableTarget(
      name: "wrappa-rosetta-handler", dependencies: ["WrappaRosettaHandlers"],
      path: "Tests/WrappaRosettaHandler"),

    .testTarget(name: "WrappaSyntaxTests", dependencies: ["WrappaSyntax", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaExtensionKitTests", dependencies: ["WrappaExtensionKit", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaCoreInstructionsTests",
      dependencies: ["WrappaCoreInstructions", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaPlannerTests",
      dependencies: ["WrappaPlanner", "WrappaValues", "WrappaTestSupport"]),
    .testTarget(name: "WrappaValuesTests", dependencies: ["WrappaValues", "WrappaTestSupport"]),
    .testTarget(name: "WrappaRuntimeTests", dependencies: ["WrappaRuntime", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaExecutorTests", dependencies: ["WrappaExecutor", "WrappaTestSupport"]),
    .testTarget(name: "WrappaLaunchTests", dependencies: ["WrappaLaunch", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaTests",
      dependencies: [
        "Wrappa", "WrappaLaunch", "WrappaTestSupport", "WrappaTestHandlerTypes",
        "WrappaCoreModules", "WrappaTestcoreHandlers", "WrappaRosetta", "WrappaRosettaHandlers",
        "RosettaKit", "WrappaWine", "WrappaWineHandlers", "WineKit",
      ]),
    .testTarget(name: "WrappaTestSupportTests", dependencies: ["WrappaTestSupport"]),
    .testTarget(name: "RosettaKitTests", dependencies: ["RosettaKit", "WrappaTestSupport"]),
    .testTarget(name: "DiskImagesTests", dependencies: ["DiskImages", "WrappaTestSupport"]),
    .testTarget(
      name: "WineKitTests", dependencies: ["WineKit", "DiskImages", "WrappaTestSupport"]),
    .testTarget(
      name: "WineHostKitTests",
      dependencies: ["WineHostKit", "WineHostProtocol", "WineKit", "WrappaTestSupport"]),
    .testTarget(name: "PackageTests", dependencies: ["WrappaTestSupport"]),
  ]
)
