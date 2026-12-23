import DiskImages
import Foundation

/// A link in the prefix that puts a folder in place of a folder or of files, so what a
/// program writes there goes to a store, placed and removed on disk.
///
/// docs/modules/wine/drives-and-links.md § "Links"
public struct WineLink: Codable, Sendable, Equatable {
  /// What it replaces: a folder, or the files in a folder matching a pattern.
  public enum Target: Codable, Sendable, Equatable {
    case folder(String)
    case files(folder: String, pattern: String)
  }

  /// Where a link is in its life, as a session records it, so a launch killed at any
  /// point is cleaned up from what it left.
  public enum Stage: String, Codable, Sendable {
    /// Recorded before anything's moved: a link that fails partway is still cleaned up.
    case placing
    case placed
    /// Its links gone, and what it set aside being put back: what's in its folder then
    /// is the build's, never a file a program made, so nothing is collected.
    case removing
  }

  /// The folder linked to: a store's, or one in the app.
  public var source: String
  /// The folder in the prefix the link is placed at.
  public var target: Target
  /// Where what the target held is set aside while the link is in place.
  public var setAside: String
  /// Whether what the target held fills an empty store the first time.
  public var seeds: Bool
  /// Whether what a program wrote in its place is collected into the source: false for a
  /// folder in the app, linked read-only, which is never written to; nil is true.
  public var collects: Bool?
  /// Where it is in its life, as a session records it; nil is placed.
  public var stage: Stage?

  /// A link from a target's Mac path (`target`, the last segment a pattern for files when
  /// it holds `*` or `?`).
  public init(
    source: URL, target: URL, setAside: URL, seeds: Bool = true, collects: Bool = true
  ) {
    self.source = WineEnvironment.path(MacPath.normalized(source))
    let last = target.lastPathComponent
    if last.contains("*") || last.contains("?") {
      self.target = .files(
        folder: WineEnvironment.path(MacPath.normalized(target.deletingLastPathComponent())),
        pattern: last)
    } else {
      self.target = .folder(WineEnvironment.path(MacPath.normalized(target)))
    }
    self.setAside = WineEnvironment.path(MacPath.normalized(setAside))
    self.seeds = seeds
    self.collects = collects ? nil : false
  }

  /// A link to a target given as a Windows path (`C:\Iji\*.ini`), resolved against the
  /// prefix where it is now; one that leads out of its drive is refused (`WindowsPath`).
  public init(
    source: URL, windowsTarget: String, prefix: URL, setAside: URL, seeds: Bool = true,
    collects: Bool = true
  ) throws {
    let path = try WineCommand.macPath(of: windowsTarget, in: prefix)
    self.init(
      source: source, target: URL(fileURLWithPath: path), setAside: setAside, seeds: seeds,
      collects: collects)
  }

  var sourceURL: URL { URL(fileURLWithPath: source) }
  var setAsideURL: URL { URL(fileURLWithPath: setAside) }

  /// Places the link: what the target held set aside (after seeding an empty store from
  /// it), and a link to the source in its place.
  public func place() throws {
    let manager = FileManager.default
    try manager.createDirectory(at: sourceURL, withIntermediateDirectories: true)
    switch target {
    case .folder(let path):
      let folder = URL(fileURLWithPath: path)
      try manager.createDirectory(
        at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
      if Self.isLink(folder) {
        try manager.removeItem(at: folder)
      } else if manager.fileExists(atPath: path) {
        if seeds, try Self.isEmpty(sourceURL) {
          try Self.copyContents(of: folder, into: sourceURL)
        }
        try? manager.removeItem(at: setAsideURL)
        try manager.createDirectory(
          at: setAsideURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try manager.moveItem(at: folder, to: setAsideURL)
      }
      try manager.createSymbolicLink(atPath: path, withDestinationPath: source)
    case .files(let path, let pattern):
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      try manager.createDirectory(at: folder, withIntermediateDirectories: true)
      try manager.createDirectory(at: setAsideURL, withIntermediateDirectories: true)
      // Names match without case, as Windows matches them: the store's name wins, as its
      // copy does.
      var names = Self.Names(try Self.matching(pattern, in: sourceURL))
      for name in try Self.matching(pattern, in: folder) {
        let file = folder.appending(path: name)
        if Self.isLink(file) {
          try manager.removeItem(at: file)
        } else {
          // The store's copy always wins; one it hasn't got is filled from the prefix's.
          if seeds && names[name] == nil {
            try manager.copyItem(at: file, to: sourceURL.appending(path: name))
          }
          let aside = setAsideURL.appending(path: name)
          try? manager.removeItem(at: aside)
          try manager.moveItem(at: file, to: aside)
        }
        names.add(name)
      }
      for name in names.all
      where manager.fileExists(atPath: sourceURL.appending(path: name).path(percentEncoded: false))
      {
        try manager.createSymbolicLink(
          atPath: folder.appending(path: name).path(percentEncoded: false),
          withDestinationPath: sourceURL.appending(path: name).path(percentEncoded: false))
      }
    }
  }

  /// What a program wrote in place of the link, which it can't catch, moved into the
  /// store, replacing the store's copy, as it's the newest the program saved, and linked
  /// again: for a file-pattern link, each matching file that isn't a link (one the
  /// program made, or wrote over its link); for a folder link, a folder of the program's
  /// own in its place, its contents. At the session's close, and after a crash at the
  /// next launch's start. Their names.
  ///
  /// Nothing is collected from a link being placed or removed, as what's in its folder
  /// then is the build's.
  @discardableResult
  public func collectNewFiles() throws -> [String] {
    guard stage == nil || stage == .placed, collects != false else { return [] }
    let manager = FileManager.default
    switch target {
    case .folder(let path):
      let folder = URL(fileURLWithPath: path)
      guard !Self.isLink(folder), Self.isFolder(folder) else { return [] }
      try manager.createDirectory(at: sourceURL, withIntermediateDirectories: true)
      var stored = Self.Names(
        (try? manager.contentsOfDirectory(atPath: source)) ?? [])
      var moved: [String] = []
      for name in try manager.contentsOfDirectory(atPath: path) where name != ".DS_Store" {
        let destination = sourceURL.appending(path: stored[name] ?? name)
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: folder.appending(path: name), to: destination)
        stored.add(name)
        moved.append(name)
      }
      try manager.removeItem(at: folder)
      try manager.createSymbolicLink(atPath: path, withDestinationPath: source)
      return moved.sorted()
    case .files(let path, let pattern):
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      let stored = Self.Names(try Self.matching(pattern, in: sourceURL))
      var moved: [String] = []
      for name in try Self.matching(pattern, in: folder) {
        let file = folder.appending(path: name)
        guard !Self.isLink(file), !Self.isFolder(file) else { continue }
        // Replacing the store's copy under the store's name, matched without case.
        let destination = sourceURL.appending(path: stored[name] ?? name)
        try manager.createDirectory(at: sourceURL, withIntermediateDirectories: true)
        try? manager.removeItem(at: destination)
        try manager.moveItem(at: file, to: destination)
        try manager.createSymbolicLink(
          atPath: folder.appending(path: stored[name] ?? name).path(percentEncoded: false),
          withDestinationPath: destination.path(percentEncoded: false))
        moved.append(name)
      }
      return moved.sorted()
    }
  }

  /// Removes the link and puts back what it set aside; what a program wrote in its place
  /// is moved into the store first.
  public func remove() throws {
    try removeLinks()
    try putBack()
  }

  /// Removing's first half: what a program wrote collected (`collectNewFiles`), then
  /// the links removed. Nothing the build had is back yet.
  public func removeLinks() throws {
    try collectNewFiles()
    let manager = FileManager.default
    switch target {
    case .folder(let path):
      let folder = URL(fileURLWithPath: path)
      if Self.isLink(folder) { try manager.removeItem(at: folder) }
    case .files(let path, let pattern):
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      for name in try Self.matching(pattern, in: folder) {
        let file = folder.appending(path: name)
        if Self.isLink(file) { try manager.removeItem(at: file) }
      }
    }
  }

  /// Removing's second half: what the link set aside put back where nothing is now.
  public func putBack() throws {
    let manager = FileManager.default
    switch target {
    case .folder(let path):
      let folder = URL(fileURLWithPath: path)
      if manager.fileExists(atPath: setAside) {
        if !manager.fileExists(atPath: path) && !Self.isLink(folder) {
          try manager.moveItem(at: setAsideURL, to: folder)
        } else {
          try manager.removeItem(at: setAsideURL)
        }
      }
    case .files(let path, _):
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      for name in (try? manager.contentsOfDirectory(atPath: setAside)) ?? [] {
        let file = folder.appending(path: name)
        if !manager.fileExists(atPath: file.path(percentEncoded: false)) && !Self.isLink(file) {
          try manager.moveItem(at: setAsideURL.appending(path: name), to: file)
        }
      }
      try? manager.removeItem(at: setAsideURL)
    }
  }

  /// The session's own links, unless turned off: `C:\windows\temp` and the user's `Temp`
  /// to the folders `windows` and `user` in `folder` (the `temp` store at launch, a
  /// temporary folder of the session's own at build), never seeded.
  ///
  /// docs/modules/wine/drives-and-links.md § "The module's own links"
  public static func sessionTemp(prefix: URL, folder: URL, setAside: URL) -> [WineLink] {
    [
      ("windows/temp", "windows"), ("users/\(WinePrefix.user)/Temp", "user"),
    ].map { target, name in
      WineLink(
        source: folder.appending(path: name, directoryHint: .isDirectory),
        target: prefix.appending(path: "dosdevices/c:/\(target)", directoryHint: .isDirectory),
        setAside: setAside.appending(path: name, directoryHint: .isDirectory), seeds: false)
    }
  }

  // MARK: Files

  /// Names matched without case, each kept as first given.
  struct Names {
    private var byLowercase: [String: String] = [:]

    init(_ names: [String]) {
      for name in names { add(name) }
    }

    /// The name kept for one, matched without case.
    subscript(name: String) -> String? { byLowercase[name.lowercased()] }

    /// Adds a name, unless one matching it without case is kept already.
    mutating func add(_ name: String) {
      if byLowercase[name.lowercased()] == nil { byLowercase[name.lowercased()] = name }
    }

    var all: [String] { byLowercase.values.sorted() }
  }

  /// The names in a folder matching a pattern (`*` and `?`), without case, as Windows
  /// matches them.
  static func matching(_ pattern: String, in folder: URL) throws -> [String] {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)))
      ?? []
    return names.filter { fnmatch(pattern, $0, FNM_CASEFOLD | FNM_PERIOD) == 0 }.sorted()
  }

  static func isLink(_ url: URL) -> Bool {
    (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path(percentEncoded: false)))
      != nil
  }

  static func isFolder(_ url: URL) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(
      atPath: url.path(percentEncoded: false), isDirectory: &folder) && folder.boolValue
  }

  static func isEmpty(_ folder: URL) throws -> Bool {
    try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
      .allSatisfy { $0 == ".DS_Store" }
  }

  static func copyContents(of folder: URL, into destination: URL) throws {
    let manager = FileManager.default
    for name in try manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false)) {
      try manager.copyItem(at: folder.appending(path: name), to: destination.appending(path: name))
    }
  }
}
