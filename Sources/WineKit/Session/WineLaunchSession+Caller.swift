import CryptoKit
import Foundation

// What the wine module's launch half and a caller's own launcher both do with a session:
// opening and closing it, watching Wine's saves, and placing links, registry layers and
// accessories in code (Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher").
extension WineLaunchSession {
  /// The session for an app at `app`, its place found by the app's bundle id under
  /// `caches`, wrappa's caches folder; `prefixData` and `temp` are the `prefix-data` and
  /// `temp` stores' folders, the first with its lock held by the caller. Fails when the app
  /// has no bundle id, or no prefix image.
  ///
  /// With no `caches`, it's `$HOME/Library/Caches/wrappa`, from the process's own `HOME`,
  /// as the wine module finds it (``WineLaunchPlace/caches(environment:)``): a `HOME` that's
  /// missing or relative is refused, never taken for the account's home.
  public init(
    app: URL, caches: URL? = nil, prefixData: URL, temp: URL,
    imaging: any DiskImaging = HDIUtilImaging()
  ) throws {
    let contents = app.appending(path: "Contents", directoryHint: .isDirectory)
    try self.init(
      contents: contents,
      place: WineLaunchPlace(
        appID: try Self.bundleID(of: contents), caches: try caches ?? WineLaunchPlace.caches()),
      prefixData: prefixData, temp: temp, imaging: imaging)
  }

  /// The bundle id in an app's `Contents/Info.plist`.
  public static func bundleID(of contents: URL) throws -> String {
    let info = contents.appending(path: "Info.plist")
    guard let data = try? Data(contentsOf: info),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let id = plist["CFBundleIdentifier"] as? String
    else {
      throw WineError("the app's Info.plist has no bundle id, which Wine's session is kept by")
    }
    return id
  }

  /// Wine at the mount point, for clearing and shutting it down, started plainly with
  /// Wine's environment over `inherited`; `leftovers` are the programs that never end by
  /// themselves, by Windows name.
  public func server(
    inherited: [String: String] = ProcessInfo.processInfo.environment,
    leftovers: Set<String> = []
  ) -> WineServer {
    WineServer(
      installation: installation, runner: PlainWineProgramRunner(),
      environment: WineEnvironment.make(for: installation, inherited: inherited),
      leftovers: leftovers)
  }

  /// Opens it, as ``open(server:log:)`` does, with ``server(inherited:leftovers:)``. The
  /// caller has made sure of Rosetta first (`RosettaKit`).
  public func open(
    inherited: [String: String] = ProcessInfo.processInfo.environment,
    log: @Sendable (String) -> Void = { _ in }
  ) async throws {
    try await open(server: server(inherited: inherited), log: log)
  }

  /// Closes it, as ``close(server:log:)`` does, with ``server(inherited:leftovers:)``.
  public func close(
    inherited: [String: String] = ProcessInfo.processInfo.environment,
    leftovers: Set<String> = [], log: @Sendable (String) -> Void = { _ in }
  ) async throws {
    try await close(server: server(inherited: inherited, leftovers: leftovers), log: log)
  }

  /// Watches Wine's saves while the session is open: every `interval`, a `.reg` file newer
  /// than its last split is split into the layers (``splitIfSaved()``), a failure logged.
  /// Cancel the task before closing the session.
  ///
  /// docs/modules/wine.md § "At launch" - Wine's saves are watched
  public func watchSaves(
    every interval: Duration = .seconds(2), log: @escaping @Sendable (String) -> Void = { _ in }
  ) -> Task<Void, Never> {
    Task.detached {
      while !Task.isCancelled {
        try? await Task.sleep(for: interval)
        guard !Task.isCancelled else { return }
        do {
          try splitIfSaved()
        } catch {
          log("Wine's registry couldn't be split into its layers: \(error)")
        }
      }
    }
  }

  /// Refuses while any of Wine's processes runs, naming them: placing or removing what
  /// writes the registry is done only while nothing of Wine's is alive.
  public func refuseWhileWineRuns(_ what: String) throws {
    let running = WineProcesses(installation).list()
    guard running.isEmpty else {
      throw WineError(
        "\(what) changes the prefix's registry, so it's done only while none of Wine's "
          + "processes runs, and these are: "
          + Set(running.map(\.name)).sorted().joined(separator: ", "))
    }
  }

  // MARK: Links

  /// Places a link at a Windows path (`C:\Iji\*.ini`, a folder or the files in it a pattern
  /// matches) to `source`, which the caller says is one of two kinds, as nothing about a
  /// folder tells:
  ///
  /// - `fromStore: true`: a store's folder, which an empty one is seeded from what the
  ///   target held and what a program writes there is collected into. A `source` inside
  ///   the app's bundle is refused, as the app is signed and never written.
  /// - `fromStore: false`: a folder in the app, linked read-only.
  ///
  /// docs/modules/wine.md § "Links"
  @discardableResult
  public func placeLink(
    from source: URL, to windowsTarget: String, fromStore: Bool
  ) throws -> WineLink.Target {
    if fromStore, Self.isInside(source, contents.deletingLastPathComponent()) {
      throw WineError(
        "a link from a store's folder can't be from \(source.path(percentEncoded: false)), "
          + "which is in the app: the app is signed, so nothing is collected into it; a "
          + "folder in the app is linked with fromStore: false")
    }
    let name = Self.shortHash(
      source.standardizedFileURL.path(percentEncoded: false)
        + "\n" + windowsTarget)
    let link = try WineLink(
      source: source, windowsTarget: windowsTarget, prefix: place.prefix,
      setAside: setAside(named: "link-\(name)"), seeds: fromStore, collects: fromStore)
    try place(link)
    return link.target
  }

  /// Removes the link at a Windows path: what a program wrote collected, the link removed,
  /// and what it set aside put back. One the session didn't place is passed over.
  public func removeLink(at windowsTarget: String) throws {
    let link = try WineLink(
      source: temp, windowsTarget: windowsTarget, prefix: place.prefix, setAside: temp)
    try removeLink(link.target)
  }

  // MARK: Registry layers

  /// Adds a registry layer, composed after those placed, `identity.reg` always first; with
  /// Wine running it's refused.
  ///
  /// docs/modules/wine.md § "Registry layers"
  public func addLayer(_ layer: RegistryLayer, log: @Sendable (String) -> Void = { _ in }) throws {
    try refuseWhileWineRuns("placing a registry layer")
    try recompose(log: log, change: { $0.append(layer) })
  }

  /// Removes the registry layer kept in `file`: split, then the rest composed again; with
  /// Wine running it's refused.
  public func removeLayer(file: URL, log: @Sendable (String) -> Void = { _ in }) throws {
    try refuseWhileWineRuns("removing a registry layer")
    let removed = file.standardizedFileURL
    try recompose(
      log: log, change: { $0.removeAll { $0.file.standardizedFileURL == removed } })
  }

  // MARK: Accessories

  /// Keeps the programs whose exes are `names` as accessories, with no Dock icon and never
  /// brought to the front, for programs other than the main one that the caller doesn't
  /// start itself (a game manager's): each's `AppDefaults\<exe>\Mac Driver`
  /// `ActivationPolicy` set to `accessory` in the prefix's registry, which a version with
  /// `activation-policy` reads; refused without it, and while Wine runs.
  ///
  /// Sources/WineKit/WineKit.docc/OwnLauncher.md § "A caller's own launcher" - accessories
  public func keepAsAccessories(_ names: [String]) throws {
    guard installation.features.contains(.activationPolicy) else {
      throw WineError(
        "Wine \(record.wine.version) hasn't activation-policy, so it can't keep a program as "
          + "an accessory")
    }
    try refuseWhileWineRuns("keeping programs as accessories")
    let prefix = place.prefix
    // Under the session's lock, as the registry's layers are composed and split under it.
    try state.update { _ in
      var registry = try PrefixRegistry(prefix: prefix)
      for name in names {
        try registry.set(
          #"HKCU\Software\Wine\AppDefaults\"# + name + #"\Mac Driver"#, "ActivationPolicy",
          .string("accessory"))
      }
      try registry.write(to: prefix, roots: [.user])
    }
  }

  /// Whether `path` is `folder` or inside it, links on the way followed.
  static func isInside(_ path: URL, _ folder: URL) -> Bool {
    func parts(_ url: URL) -> [String] {
      url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.filter { $0 != "/" }
    }
    let inside = parts(path)
    let outer = parts(folder)
    return inside.count >= outer.count && Array(inside.prefix(outer.count)) == outer
  }

  static func shortHash(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
  }
}
