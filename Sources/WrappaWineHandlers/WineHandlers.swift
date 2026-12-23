// The wine module's handlers, which its `.wap` file (Modules/wine/wine.wap) registers
// at ./Handlers/: WINE::INSTALL, the code instructions WINE::PREFIX's block uses, the
// command runner that runs Wine's commands, and the `wine` path scheme, adapters over
// WineKit (docs/modules/wine.md). Served in-process by wrappa.
import Foundation
import WineKit
import WrappaExtensionKit

package enum WineHandlers: WrappaHandlerProgram {
  package static let revision: String? = nil
  package static let handlers: [any WrappaHandler.Type] = [
    Install.self, PrefixForm.self, PrefixCreate.self, PrefixPack.self, PrefixUnpack.self,
    PrefixDelete.self, WineRunner.self, WineScheme.self, RegistryEditor.self, Drive.self,
    DriveMount.self, LinkMount.self, RegistryMount.self, Winetricks.self, DXMT.self,
    DXVK.self, CPUIdle.self, ShadowsTool.self, AuditTool.self,
  ]
}

extension StepContext {
  /// Sets a state when the use is planned, and does nothing otherwise: a set is refused
  /// when it's built, so a body that also runs when built sets only when planned
  /// (docs/extensions/swift-handlers.md § "States and signals").
  func setWhenPlanned(_ state: String, to value: JSONValue) async throws {
    guard phase == .plan else { return }
    try await set(state, to: value)
  }
}

/// The module's own states, by their short names (docs/modules/wine.md).
enum WineState {
  /// `none`, `created` or `packed` (docs/modules/wine/prefix.md § "The prefix").
  static let prefix = "prefix"
  /// The letters `WINE::DRIVE` gave, each to its folder in the app.
  static let drives = "drives"
  /// The version `WINE::INSTALL` laid in, and its features
  /// (docs/modules/wine.md § "Versions and their features").
  static let version = "version"
  static let has = "has"
  /// Where the prefix was packed, `<file>:<line>`, which a later path into C: names.
  static let packedAt = "packed-at"
  /// The drives at a path of the Mac's, by letter, as the record lists them.
  static let macDrives = "mac-drives"
  /// Each change a build's `EDIT --registry` made to the prefix: `{"change", "at",
  /// "edit"}`, the change as a layer's owner (docs/modules/wine/registry.md § "Registry layers" -
  /// a build's edit under a key a launch's layer owns).
  static let registryEdits = "registry-edits"

  /// The version laid in, from the states as they stand, or nil before any
  /// `WINE::INSTALL`.
  static func installed(_ states: [String: JSONValue]) -> WineVersion? {
    guard let id = states[version]?.stringValue, !id.isEmpty else { return nil }
    let features = (states[has]?.arrayValue ?? []).compactMap {
      $0.stringValue.flatMap(WineFeature.init(rawValue:))
    }
    return WineVersion(id: id, has: Set(features))
  }

  /// The version laid in, or the plan fails: a Wine step with no `WINE::INSTALL` before
  /// it (docs/modules/wine.md § "Versions and their features").
  static func requireInstalled(_ states: [String: JSONValue], for what: String) throws
    -> WineVersion
  {
    guard let version = installed(states) else {
      throw CoreRefusal(
        "wine-not-installed",
        "\(what) needs Wine, and no WINE::INSTALL comes before it to lay Wine in: add one, "
          + "or build FROM one of the module's stages (FROM wine::<version>)")
    }
    return version
  }

  /// The prefix made and not packed, or the plan fails: a Wine `RUN` or `START` runs
  /// in the prefix (docs/modules/wine/running-programs.md § "Running programs" - the prefix is created).
  static func requireCreated(_ states: [String: JSONValue], for what: String) throws {
    let state = states[prefix]?.stringValue ?? "none"
    guard state != "created" else { return }
    let why =
      state == "packed"
      ? "it was packed into its disk image by "
        + packedPlace(states[packedAt]?.stringValue) + ", and isn't a folder to run in"
      : "there's none: add WINE::PREFIX --create before it"
    throw CoreRefusal(
      "prefix-not-created", "\(what) runs in Wine's prefix, which isn't created: \(why)")
  }

  /// The prefix made, or the plan fails: at launch, a Wine `RUN` or `START` runs in the
  /// app's packed prefix, attached (docs/modules/wine/prefix.md § "At launch").
  static func requireMade(_ states: [String: JSONValue], for what: String) throws {
    let state = states[prefix]?.stringValue ?? "none"
    guard state == "none" else { return }
    throw CoreRefusal(
      "prefix-not-created",
      "\(what) runs in Wine's prefix, and the app has none: add WINE::PREFIX --create to its "
        + "build")
  }

  /// Where the prefix was packed, as a failure names it: `WINE::PREFIX --pack at
  /// <file>:<line>`, or the build's end.
  static func packedPlace(_ packedAt: String?) -> String {
    switch packedAt {
    case nil, ""?: "an earlier line"
    case endOfBuild?: endOfBuild
    case let line?: "WINE::PREFIX --pack at \(line)"
    }
  }

  /// `packed-at` once the build's end packed the prefix.
  static let endOfBuild = "the build's end"

  /// The version as an execute step carries it.
  static func json(_ version: WineVersion) -> JSONValue {
    ["id": .string(version.id), "has": .array(version.has.sorted().map { .string($0.rawValue) })]
  }

  static func version(from json: JSONValue?) -> WineVersion {
    let features = (json?["has"]?.arrayValue ?? []).compactMap {
      $0.stringValue.flatMap(WineFeature.init(rawValue:))
    }
    return WineVersion(id: json?["id"]?.stringValue ?? "", has: Set(features))
  }

  /// The first Wine process alive beside the use, named as its START was, or nil: what a
  /// step that changes the prefix's files can't be done beside.
  static func aliveWine(_ step: any StepContext) -> String? {
    aliveWine((step as? any CorePlanContext)?.requestContext["alive"])
  }

  static func aliveWine(_ alive: JSONValue?) -> String? {
    for entry in alive?.arrayValue ?? [] {
      guard let command = entry["command"]?.stringValue,
        WineCommand.claims(command, in: WineTree.planned)
      else { continue }
      let name = entry["as"]?.stringValue.map { "\($0) (START \(command))" }
      return name ?? "START \(command)"
    }
    return nil
  }

  /// Fails the plan while a Wine process is alive (`wine-alive`), naming it.
  static func refuseAlive(_ step: any StepContext, _ what: String) throws {
    guard step.phase == .plan, let alive = aliveWine(step) else { return }
    throw CoreRefusal(
      "wine-alive",
      "\(what) can't be done while a Wine process is alive, as it changes the prefix's "
        + "registry: \(alive) is still running; STOP it first")
  }

  /// `<file>:<line>` of the use, as the request's context gives it.
  static func written(_ step: any StepContext) -> String? {
    guard let at = (step as? any CorePlanContext)?.requestContext["at"],
      let file = at["file"]?.stringValue, let line = at["line"]?.intValue
    else { return nil }
    return "\(file):\(line)"
  }
}

/// Where Wine and its prefix are in a build's tree (docs/modules/wine/prefix.md § "The prefix").
enum WineTree {
  /// The installation in a tree, `Contents/`.
  static func installation(_ tree: URL, version: WineVersion) -> WineInstallation {
    WineInstallation(
      contents: tree,
      prefix: tree.appending(path: "SharedSupport/wine-prefix", directoryHint: .isDirectory),
      features: version.has, phase: .build)
  }

  /// The installation a planned command is read against: no tree yet, so nothing of a
  /// version's own files (`wine64`) is found.
  static var planned: WineInstallation {
    installation(URL(fileURLWithPath: "/wrappa-tree-when-built"), version: WineVersion(id: ""))
  }

  /// A test hook, read from the environment a core module's work is given, in a debug
  /// build only (docs/testing.md § "testcore and the modules' stand-ins").
  /// The home folder from an environment's `HOME`, as a launch's roots read it: one
  /// that's missing or not an absolute path is refused, never taken for the account's
  /// own, so a test's home stays its own.
  static func home(_ environment: [String: String]) throws(WineError) -> URL {
    guard let home = environment["HOME"], home.hasPrefix("/") else {
      throw WineError(
        "HOME isn't an absolute path (it's \(environment["HOME"].map { "\"\($0)\"" } ?? "not set")), "
          + "so where the app's Wine session and stores are kept isn't known")
    }
    return URL(fileURLWithPath: home, isDirectory: true)
  }

  static func hook(_ name: String, _ step: any StepContext) -> String? {
    #if DEBUG
      let environment =
        (step as? any CoreModuleStepContext)?.environment
        ?? (step as? any CorePlanContext)?.environment ?? [:]
      return environment[name]
    #else
      return nil
    #endif
  }
}
