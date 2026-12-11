// swift-tools-version: 6.0
// A test host app for checking WineHostKit by hand, in a Screen Slots login only: it shows a
// Wine program's windows as its own (Tests/WineHostCheck/make-app.zsh builds the app). Its
// own package, so the root package never builds it.

import PackageDescription

let package = Package(
  name: "WineHostCheck",
  platforms: [.macOS(.v15)],
  dependencies: [.package(name: "wrappa", path: "../..")],
  targets: [
    .executableTarget(
      name: "wine-host-check",
      dependencies: [.product(name: "WineHostKit", package: "wrappa")],
      path: "Sources")
  ]
)
