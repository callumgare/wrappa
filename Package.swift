// swift-tools-version: 6.0
// The package's targets are its layers, split by who needs them, so a built app
// carries only what runs a launch: docs/implementation-notes.md § "The package's layers".

import PackageDescription

let package = Package(
  name: "wrappa",
  platforms: [.macOS(.v15)],
  products: [
    .library(name: "Wrappa", targets: ["Wrappa"]),
    .library(name: "WrappaRuntime", targets: ["WrappaRuntime"]),
  ],
  targets: [
    // The parser and the syntax tree.
    .target(name: "WrappaSyntax"),
    // Values, scopes, checks and the plan.
    .target(name: "WrappaPlanner", dependencies: ["WrappaSyntax"]),
    // Stores' folders, declarations and locks: what running an app must share with builds.
    .target(name: "WrappaRuntime"),
    // Running steps: RUN's sandbox, mounts, executable handlers.
    .target(name: "WrappaExecutor", dependencies: ["WrappaRuntime"]),
    // The public API.
    .target(
      name: "Wrappa",
      dependencies: ["WrappaSyntax", "WrappaPlanner", "WrappaRuntime", "WrappaExecutor"]
    ),
    // The launcher every app carries: no parser, no planner.
    .executableTarget(
      name: "wrappa-launcher",
      dependencies: ["WrappaExecutor", "WrappaRuntime"]
    ),

    // Shared by the test targets only; never a product.
    .target(name: "WrappaTestSupport", path: "Tests/WrappaTestSupport"),

    .testTarget(name: "WrappaSyntaxTests", dependencies: ["WrappaSyntax", "WrappaTestSupport"]),
    .testTarget(name: "WrappaPlannerTests", dependencies: ["WrappaPlanner", "WrappaTestSupport"]),
    .testTarget(name: "WrappaRuntimeTests", dependencies: ["WrappaRuntime", "WrappaTestSupport"]),
    .testTarget(
      name: "WrappaExecutorTests", dependencies: ["WrappaExecutor", "WrappaTestSupport"]),
    .testTarget(name: "WrappaTests", dependencies: ["Wrappa", "WrappaTestSupport"]),
    .testTarget(name: "WrappaTestSupportTests", dependencies: ["WrappaTestSupport"]),
    .testTarget(name: "PackageTests", dependencies: ["WrappaTestSupport"]),
  ]
)
