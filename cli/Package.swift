// swift-tools-version: 6.0
// The CLI is its own package so swift-argument-parser never enters the dependency
// graph of a caller of the wrappa package.

import PackageDescription

let package = Package(
  name: "wrappa-cli",
  platforms: [.macOS(.v15)],
  // The command is `wrappa`; its module is WrappaCLI, as a module named `wrappa` can't
  // sit beside the library's `Wrappa` on a case-insensitive file system.
  products: [.executable(name: "wrappa", targets: ["WrappaCLI"])],
  dependencies: [
    .package(path: ".."),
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
      ],
      path: "Sources/wrappa"
    ),
    .testTarget(name: "wrappaTests", dependencies: ["WrappaCLI"]),
  ]
)
