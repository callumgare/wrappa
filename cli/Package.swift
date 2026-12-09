// swift-tools-version: 6.0
// The CLI is its own package so swift-argument-parser never enters the dependency
// graph of a caller of the wrappa package.

import PackageDescription

let package = Package(
  name: "wrappa-cli",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(path: ".."),
    .package(url: "https://github.com/apple/swift-argument-parser", exact: "1.8.1"),
  ],
  targets: [
    .executableTarget(
      name: "wrappa",
      dependencies: [
        .product(name: "Wrappa", package: "wrappa"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ]
    ),
    .testTarget(name: "wrappaTests", dependencies: ["wrappa"]),
  ]
)
