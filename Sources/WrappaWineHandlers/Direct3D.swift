import Foundation
import WineKit
import WrappaExtensionKit

/// A download the module pins: its URL and SHA-256, and any headers it's sent with.
struct WinePin: Sendable {
  var url: String
  var sha256: String
  var headers: [String: String] = [:]

  /// The module's pins (docs/modules/wine/running-programs.md § "Direct3D 10 and 11", docs/modules/wine/prefix.md § "Winetricks").
  static let dxmt = WinePin(
    url: "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz",
    sha256: "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d")
  static let dxvk = WinePin(
    url: "https://github.com/Gcenx/DXVK-macOS/releases/download/v1.10.3-20230507-repack/"
      + "dxvk-macOS-async-v1.10.3-20230507-repack.tar.gz",
    sha256: "acd1520ad105d8ef124a09c8e11a259a5dc8bdc565ad18e0e52693f9807b2477")
  /// The Winetricks project's own script, at a commit of its `master` of 2026-12-22. Its
  /// release `20260125` leaves Wine's own `msvcp140.dll` in place in `vcrun2022`, with no error.
  static let winetricks = WinePin(
    url: "https://raw.githubusercontent.com/Winetricks/winetricks/"
      + "cee3f9a8dccb085f0a432dfa27fc5a20064f2700/src/winetricks",
    sha256: "508fa60f5b6be2e93d7567920d10a2ac9cc3660d3f9950370f5ff15713c030a1")
  /// wine-mac-builds' standalone `cabextract`, from its package registry, which serves an
  /// anonymous pull only with the header.
  static let cabextract = WinePin(
    url: "https://ghcr.io/v2/callumgare/wine-mac-builds/cabextract/blobs/"
      + "sha256:0a532976a952dce950b91b08739928a42325613449fcb9888bd9e750fa172844",
    sha256: "0a532976a952dce950b91b08739928a42325613449fcb9888bd9e750fa172844",
    headers: ["Authorization": "Bearer QQ=="])

  /// A pin by its name, or a test's in its place: `WRAPPA_TEST_WINE_DOWNLOADS`,
  /// `{"<name>": {"url", "sha256"}}`.
  /// docs/testing.md § "testcore and the modules' stand-ins"
  static func named(_ name: String, _ pin: WinePin, _ step: any StepContext) -> WinePin {
    guard let text = WineTree.hook("WRAPPA_TEST_WINE_DOWNLOADS", step),
      let data = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)),
      let url = data[name]?["url"]?.stringValue, let sha256 = data[name]?["sha256"]?.stringValue
    else { return pin }
    return WinePin(url: url, sha256: sha256, headers: pin.headers)
  }
}

/// What DXMT and DXVK share: Wine laid in, the warning without `view-layer`, and their
/// archive through a `fetch` mount (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").
enum Direct3D {
  /// docs/modules/wine/running-programs.md § "Direct3D 10 and 11" - planning warns without `view-layer`,
  /// as the module can't know whether a caller's launcher uses host mode.
  static func plan(_ step: any StepContext, _ what: String) throws {
    guard step.phase == .plan else { return }
    let version = try WineState.requireInstalled(step.states, for: what)
    guard !version.has.contains(.viewLayer) else { return }
    (step as? any CorePlanContext)?.warn(
      "\(what) draws into a Metal layer, and Wine \(version.id) lacks view-layer: with host "
        + "mode, the program's windows stay Wine's own")
  }

  /// Fetches a pinned archive, unpacked, at `target` while the work runs.
  static func fetch(_ pin: WinePin, to target: String, _ step: any StepContext) async throws {
    try await step.mount([
      "type": "fetch", "url": .string(pin.url), "sha256": .string(pin.sha256),
      "unpack": true, "target": .string(target),
    ])
  }

  /// The archive's one top folder, or the folder itself when it holds more than one.
  static func top(_ folder: URL) throws -> URL {
    let entries = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: nil
    ).filter { !$0.lastPathComponent.hasPrefix(".") }
    guard entries.count == 1, let only = entries.first, wineIsFolder(only) else { return folder }
    return only
  }
}

/// `WINE::DXMT`: DXMT 0.80 laid into `SharedSupport/dxmt`, where the runner points
/// `WINEDLLPATH_DXMT` (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").
struct DXMT: WrappaInstruction {
  static let keyword = "DXMT"
  static let usableIn: Set<Use> = [.build]

  static let fetched = "SharedSupport/.wine-dxmt"
  static let folder = "SharedSupport/dxmt"

  func body(_ step: any StepContext) async throws {
    try Direct3D.plan(step, "WINE::DXMT")
    try await Direct3D.fetch(WinePin.named("dxmt", .dxmt, step), to: Self.fetched, step)
    try await step.work("lay in DXMT") {
      let tree = try step.tree()
      let top = try Direct3D.top(tree.appending(path: Self.fetched, directoryHint: .isDirectory))
      let folder = tree.appending(path: Self.folder, directoryHint: .isDirectory)
      let manager = FileManager.default
      if manager.fileExists(atPath: folder.path(percentEncoded: false)) {
        try manager.removeItem(at: folder)
      }
      try manager.copyItem(at: top, to: folder)
    }
  }
}

/// `WINE::DXVK --into=<folder>`: DXVK-macOS 1.10.3's 64-bit `d3d11.dll` and
/// `d3d10core.dll` copied into a program's folder, a Windows path
/// (docs/modules/wine/running-programs.md § "Direct3D 10 and 11").
struct DXVK: WrappaInstruction {
  static let keyword = "DXVK"
  static let usableIn: Set<Use> = [.build]

  @Option(name: "into") var into: String

  static let fetched = "SharedSupport/.wine-dxvk"
  static let dlls = ["d3d11.dll", "d3d10core.dll"]

  func body(_ step: any StepContext) async throws {
    try Direct3D.plan(step, "WINE::DXVK")
    if step.phase == .plan { try WineState.requireCreated(step.states, for: "WINE::DXVK") }
    guard let folder = try WineScheme.inTree(into, states: step.states) else {
      throw step.refuse(
        "WINE::DXVK --into=\(into) isn't a Windows path: it's the program's folder, as "
          + "C:\\Program Files\\<program>")
    }
    try await Direct3D.fetch(WinePin.named("dxvk", .dxvk, step), to: Self.fetched, step)
    try await step.work("copy DXVK's DLLs into \(into)") {
      let tree = try step.tree()
      let top = try Direct3D.top(tree.appending(path: Self.fetched, directoryHint: .isDirectory))
      let x64 = top.appending(path: "x64", directoryHint: .isDirectory)
      let into = tree.appending(path: folder, directoryHint: .isDirectory)
      let manager = FileManager.default
      try manager.createDirectory(at: into, withIntermediateDirectories: true)
      for dll in Self.dlls {
        let source = x64.appending(path: dll)
        guard manager.fileExists(atPath: source.path(percentEncoded: false)) else {
          throw step.refuse("DXVK's archive has no x64/\(dll)")
        }
        let destination = into.appending(path: dll)
        if manager.fileExists(atPath: destination.path(percentEncoded: false)) {
          try manager.removeItem(at: destination)
        }
        try manager.copyItem(at: source, to: destination)
      }
    }
  }
}
