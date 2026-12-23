// swift-tools-version: 6.0
// The CLI is its own package so swift-argument-parser never enters the dependency
// graph of a caller of the wrappa package.

import PackageDescription

let package = Package(
  name: "wrappa-cli",
  platforms: [.macOS(.v15)],
  // The command is `wrappa`; its module is WrappaCLI, as a module named `wrappa` can't
  // sit beside the library's `Wrappa` on a case-insensitive file system.
  products: [
    .executable(name: "wrappa", targets: ["WrappaCLI"]),
    // The website's CLI reference, from `wrappa --experimental-dump-help`: a development
    // tool, run by Scripts/build-website (docs/documentation-tooling.md § "Decision").
    .executable(name: "gen-cli-docs", targets: ["GenCLIDocs"]),
  ],
  dependencies: [
    .package(name: "wrappa", path: ".."),
    .package(url: "https://github.com/apple/swift-argument-parser", exact: "1.8.1"),
  ],
  targets: [
    .executableTarget(
      name: "WrappaCLI",
      dependencies: [
        .product(name: "Wrappa", package: "wrappa"),
        .product(name: "WrappaRosetta", package: "wrappa"),
        .product(name: "WrappaWine", package: "wrappa"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        "WrappaLanguageServer",
      ],
      path: "Sources/wrappa"
    ),
    // Golden/ holds the golden event streams, GoldenText/ and GoldenCasts/ what they draw,
    // RealBuilds/ what some are built from, all read from the source tree.
    .testTarget(
      name: "wrappaTests",
      dependencies: ["WrappaCLI", .product(name: "WrappaExtensionKit", package: "wrappa")],
      exclude: ["Golden", "GoldenText", "GoldenCasts", "RealBuilds"]),
    // `wrappa lsp`, a library so it's tested in-process; its JSON-RPC is written by hand
    // (docs/internals/language-tools.md § "Highlighting").
    .target(
      name: "WrappaLanguageServer", dependencies: [.product(name: "Wrappa", package: "wrappa")]),
    .testTarget(
      name: "WrappaLanguageServerTests",
      dependencies: [
        "WrappaLanguageServer", .product(name: "Wrappa", package: "wrappa"),
        .product(name: "WrappaWine", package: "wrappa"),
      ]),
    // Foundation alone: it reads the JSON the built `wrappa` prints.
    .executableTarget(name: "GenCLIDocs", path: "Tools/gen-cli-docs"),
    .testTarget(
      name: "GenCLIDocsTests", dependencies: ["GenCLIDocs"], exclude: ["dump-help-shape.json"]),
  ]
)
