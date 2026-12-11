import Darwin
import Foundation

/// Wine's session at launch: the app's image attached at its fixed mount point, with the
/// session's links, the record's drives at a path of the Mac's, and the registry's
/// layers, `identity.reg` first; and closing it all again. What it did is kept on disk
/// (`WineSession`, in `session/` beside the mount point), with the launcher that opened
/// it, so the next launch after a killed one recovers what's left.
///
/// The caller holds the `prefix-data` store's lock throughout, and gives its folder.
///
/// docs/modules/wine.md § "At launch"
public struct WineLaunchSession: Sendable {
  /// The app's `Contents/`.
  public var contents: URL
  public var place: WineLaunchPlace
  /// The `prefix-data` store's folder, its lock held by the caller.
  public var prefixData: URL
  /// The `temp` store's folder.
  public var temp: URL
  public var imaging: any DiskImaging
  /// The app's prefix record.
  public var record: PrefixRecord

  /// The session for an app; fails when it has no prefix image, or its record can't be
  /// read.
  public init(
    contents: URL, place: WineLaunchPlace, prefixData: URL, temp: URL, imaging: any DiskImaging
  ) throws {
    self.contents = contents
    self.place = place
    self.prefixData = prefixData
    self.temp = temp
    self.imaging = imaging
    let image = PrefixImage(sharedSupport: Self.sharedSupport(of: contents), imaging: imaging)
    guard FileManager.default.fileExists(atPath: image.record.path(percentEncoded: false)) else {
      throw WineError(
        "the app has no prefix: SharedSupport/\(PrefixRecord.fileName) isn't there, so its "
          + "prefix was never packed")
    }
    record = try PrefixRecord.read(from: image.record)
  }

  static func sharedSupport(of contents: URL) -> URL {
    contents.appending(path: "SharedSupport", directoryHint: .isDirectory)
  }

  /// Wine in the app, its prefix the mount point.
  public var installation: WineInstallation {
    WineInstallation(
      contents: contents, prefix: place.prefix, features: record.features, phase: .launch)
  }

  public var image: URL {
    PrefixImage(sharedSupport: Self.sharedSupport(of: contents), imaging: imaging).image
  }

  /// The shadow for the app's image, in the `prefix-data` store.
  public var shadow: URL { WineLaunchPlace.shadow(for: record, prefixData: prefixData) }

  /// The session's record, as `WineKit` keeps it.
  public var state: WineSession {
    WineSession(folder: place.folder.appending(path: "session", directoryHint: .isDirectory))
  }

  var ownerFile: URL { state.folder.appending(path: "owner.json") }
  var setAside: URL { state.folder.appending(path: "set-aside", directoryHint: .isDirectory) }

  /// `identity.reg`, the `MachineGuid` layer, in the `prefix-data` store.
  public var identity: URL { prefixData.appending(path: "identity.reg") }

  /// What `identity.reg` owns.
  public static let identityOwner = RegistryOwner.value(
    key: #"HKLM\Software\Microsoft\Cryptography"#, name: "MachineGuid")

  // MARK: Opening

  /// Opens it: what a killed session left cleared, the image attached with its shadow
  /// and the `app` link made, a killed session's record recovered, then the session's
  /// links, the record's drives, and `identity.reg` composed. `server` is Wine at the
  /// mount point, for clearing what a killed session left; `log` gets a line for each
  /// thing worth the launch's log.
  public func open(server: WineServer, log: @Sendable (String) -> Void) async throws {
    let manager = FileManager.default
    try manager.createDirectory(at: state.folder, withIntermediateDirectories: true)
    // Step 2: what a killed session left on the old mount.
    let wasAttached = try state.read().attached != nil
    if imaging.isAttached(at: place.prefix) || wasAttached {
      let killed = try await server.clearKilledSession()
      if !killed.isEmpty {
        log("Wine's programs a killed launch left were ended: \(killed.joined(separator: ", "))")
      }
      let old = try state.read().attached
      let detached = try imaging.detach(
        place.prefix, image: old.map { URL(fileURLWithPath: $0.image) })
      guard detached else {
        throw WineError(
          "the prefix a killed launch left attached at \(place.prefix.path(percentEncoded: false)) couldn't be detached"
        )
      }
      try state.update { $0.attached = nil }
    }
    // Step 3: attached with its shadow, at the fixed mount point.
    if !manager.fileExists(atPath: shadow.path(percentEncoded: false)) {
      log("the prefix's shadow for this image starts fresh: \(shadow.lastPathComponent)")
    }
    try manager.createDirectory(
      at: shadow.deletingLastPathComponent(), withIntermediateDirectories: true)
    try state.attach(image, shadow: shadow, at: place.prefix, imaging: imaging)
    try writeOwner()
    try place.placeAppLink(to: contents)
    // Step 4: a killed session's record.
    try recover(log: log)
    // Step 5: the session's links, the record's drives, then identity.reg.
    for link in WineLink.sessionTemp(prefix: place.prefix, folder: temp, setAside: setAside) {
      try state.place(link)
    }
    for drive in record.drives {
      if !manager.fileExists(atPath: drive.path) {
        log(
          "the drive \(drive.letter.uppercased()): at \(drive.path) isn't there: it's linked "
            + "all the same, an empty drive")
      }
      try state.place(
        WineDrive(
          letter: drive.letter, link: drive.path, cdrom: drive.cdrom, label: drive.label,
          serial: drive.serial), in: place.prefix)
    }
    try makeIdentity()
    try recompose(log: log, change: { _ in })
  }

  /// Recovers what a killed session's record lists; a split that fails again drops what
  /// came from where, logging so, rather than failing every launch after.
  func recover(log: @Sendable (String) -> Void) throws {
    let wine = WineProcesses(installation)
    do {
      let collected = try state.recover(prefix: place.prefix, wine: wine)
      if !collected.isEmpty {
        log("a killed launch's files were collected: \(collected.joined(separator: ", "))")
      }
    } catch {
      guard try state.read().registry != nil else { throw error }
      log("the registry a killed launch left couldn't be split again, so it's dropped: \(error)")
      try state.update {
        $0.registry = nil
        $0.registrySaved = [:]
      }
      try state.recover(prefix: place.prefix, wine: wine)
    }
  }

  /// Makes `identity.reg` with a new `MachineGuid` when it isn't there.
  func makeIdentity() throws {
    guard !FileManager.default.fileExists(atPath: identity.path(percentEncoded: false)) else {
      return
    }
    try FileManager.default.createDirectory(at: prefixData, withIntermediateDirectories: true)
    try Self.identityText().write(to: identity, atomically: true, encoding: .utf8)
  }

  /// `identity.reg`'s text: a new `MachineGuid`, lower case, as Windows writes it.
  public static func identityText(_ guid: UUID = UUID()) -> String {
    "REGEDIT4\n\n[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Cryptography]\n"
      + "\"MachineGuid\"=\"\(guid.uuidString.lowercased())\"\n"
  }

  // MARK: While it's open

  /// The session's layers changed and composed again, `identity.reg` always first: those
  /// placed split first (a split that fails is logged, the layers keeping what they had),
  /// then cleared, changed and composed.
  public func recompose(
    log: @Sendable (String) -> Void, change: (inout [RegistryLayer]) -> Void
  ) throws {
    let prefix = place.prefix
    let identityLayer = RegistryLayer(file: identity, owns: [Self.identityOwner])
    try state.update { state in
      var registry = try PrefixRegistry(prefix: prefix)
      var layers = Array((state.registry?.layers ?? []).dropFirst())
      if let composition = state.registry {
        do {
          _ = try RegistryLayers.splitIntoFiles(registry, from: composition)
        } catch {
          log("Wine's registry couldn't be split into its layers: \(error)")
        }
        RegistryLayers.clear(composition.layers, in: &registry)
        state.registry = nil
      }
      change(&layers)
      state.registry = try RegistryLayers.compose([identityLayer] + layers, into: &registry)
      try registry.write(to: prefix)
      state.registrySaved = Self.savedTimes(prefix)
    }
  }

  /// Splits Wine's saves into the layers when one of the three files is newer than the
  /// record says: it reads the files and writes only the layers', so it's done while
  /// Wine runs. Whether it split.
  @discardableResult
  public func splitIfSaved() throws -> Bool {
    let prefix = place.prefix
    return try state.update { state in
      guard let composition = state.registry else { return false }
      let now = Self.savedTimes(prefix)
      guard now.contains(where: { $0.value > state.registrySaved[$0.key] ?? 0 }) else {
        return false
      }
      let registry = try PrefixRegistry(prefix: prefix)
      state.registry = try RegistryLayers.splitIntoFiles(registry, from: composition)
      state.registrySaved = now
      return true
    }
  }

  /// The three `.reg` files' modification times, by name.
  static func savedTimes(_ prefix: URL) -> [String: Double] {
    var times: [String: Double] = [:]
    for root in RegistryRoot.allCases {
      let path = prefix.appending(path: root.fileName).path(percentEncoded: false)
      if let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]
        as? Date
      {
        times[root.fileName] = date.timeIntervalSince1970
      }
    }
    return times
  }

  /// Places a link through the session's record.
  public func place(_ link: WineLink) throws {
    try state.place(link)
  }

  /// Removes a link the session placed: what a program wrote collected, the link
  /// removed, and what it set aside put back.
  public func removeLink(_ target: WineLink.Target) throws {
    try state.update { state in
      guard let index = state.links.firstIndex(where: { $0.target == target }) else { return }
      let link = state.links[index]
      _ = try link.collectNewFiles()
      try link.removeLinks()
      state.links[index].stage = .removing
      try link.putBack()
      state.links.remove(at: index)
    }
  }

  /// Places a drive through the session's record, so it's removed at its close, and a
  /// drive the image has at its letter put back.
  public func place(_ drive: WineDrive) throws {
    try state.place(try drive.replacing(in: place.prefix), in: place.prefix)
  }

  /// Removes a drive the session placed: its letter blocked again, or the drive it
  /// replaced put back.
  public func removeDrive(_ letter: String) throws {
    let prefix = place.prefix
    try state.update { state in
      guard let drive = state.drives.first(where: { $0.letter == letter }) else { return }
      try drive.remove(from: prefix)
      state.drives.removeAll { $0.letter == letter }
    }
  }

  /// Where a set-aside for a launch's own link goes, by a name of its own.
  public func setAside(named name: String) -> URL {
    setAside.appending(path: name, directoryHint: .isDirectory)
  }

  // MARK: Closing

  /// Closes it: Wine shut down if any of it is left, then the registry split, what
  /// programs wrote collected, the links and drives removed, the image detached, the
  /// `app` link removed, and the record with it once nothing is left to undo.
  public func close(server: WineServer, log: @Sendable (String) -> Void) async throws {
    if !WineProcesses(installation).list().isEmpty {
      let report = try await server.shutDown()
      if !report.killed.isEmpty {
        log("Wine's programs killed as it shut down: \(report.killed.joined(separator: ", "))")
      }
    }
    // What Wine's shutdown killed may take a moment to be gone.
    var waits = 0
    while waits < 100, !WineProcesses(installation).list().isEmpty {
      try? await Task.sleep(for: .milliseconds(50))
      waits += 1
    }
    let detached = try state.close(
      prefix: place.prefix, imaging: imaging, wine: WineProcesses(installation))
    guard detached else {
      throw WineError("the prefix's image couldn't be detached, so Wine's session stays open")
    }
    place.removeAppLink()
    try? FileManager.default.removeItem(at: ownerFile)
    try? FileManager.default.removeItem(at: setAside)
    try state.remove()
  }

  // MARK: Its launcher

  /// The launcher that opened the session: its pid and when it started.
  struct Owner: Codable, Equatable {
    var pid: Int32
    var started: Double
  }

  func writeOwner() throws {
    let owner = Owner(pid: getpid(), started: Self.startTime(of: getpid()) ?? 0)
    try JSONEncoder().encode(owner).write(to: ownerFile, options: .atomic)
  }

  /// Whether the session's record was opened by this process, so it's open now, rather
  /// than a killed launch's.
  public var isOpenHere: Bool {
    guard let data = try? Data(contentsOf: ownerFile),
      let owner = try? JSONDecoder().decode(Owner.self, from: data)
    else { return false }
    return owner.pid == getpid() && owner.started == (Self.startTime(of: getpid()) ?? 0)
  }

  /// When a process started, in seconds since 1970; nil when it's gone.
  static func startTime(of pid: pid_t) -> Double? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
  }
}
