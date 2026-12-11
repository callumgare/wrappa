import Foundation

/// A link in the prefix that puts a folder in place of a folder or of files, so what a
/// program writes there goes to a store, placed and removed on disk.
///
/// docs/modules/wine.md § "Links"
public struct WineLink: Codable, Sendable, Equatable {
  /// What it replaces: a folder, or the files in a folder matching a pattern.
  public enum Target: Codable, Sendable, Equatable {
    case folder(String)
    case files(folder: String, pattern: String)
  }

  /// The folder linked to: a store's, or one in the app.
  public var source: String
  public var target: Target
  /// Where what the target held is set aside while the link is in place.
  public var setAside: String
  /// Whether what the target held fills an empty store the first time.
  public var seeds: Bool

  /// A link from a target's Mac path (`target`, the last segment a pattern for files when
  /// it holds `*` or `?`).
  public init(source: URL, target: URL, setAside: URL, seeds: Bool = true) {
    self.source = WineEnvironment.path(source.standardizedFileURL)
    let last = target.lastPathComponent
    if last.contains("*") || last.contains("?") {
      self.target = .files(
        folder: WineEnvironment.path(target.deletingLastPathComponent().standardizedFileURL),
        pattern: last)
    } else {
      self.target = .folder(WineEnvironment.path(target.standardizedFileURL))
    }
    self.setAside = WineEnvironment.path(setAside.standardizedFileURL)
    self.seeds = seeds
  }

  /// A link to a target given as a Windows path (`C:\Iji\*.ini`), resolved against the
  /// prefix where it is now.
  public init(source: URL, windowsTarget: String, prefix: URL, setAside: URL, seeds: Bool = true) {
    let path = WineCommand.macPath(of: windowsTarget, in: prefix)
    self.init(
      source: source, target: URL(fileURLWithPath: path), setAside: setAside, seeds: seeds)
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
      var names = Set(try Self.matching(pattern, in: sourceURL))
      for name in try Self.matching(pattern, in: folder) {
        let file = folder.appending(path: name)
        if Self.isLink(file) {
          try manager.removeItem(at: file)
        } else {
          // The store's copy always wins; one it hasn't got is filled from the prefix's.
          let stored = sourceURL.appending(path: name)
          if seeds && !manager.fileExists(atPath: stored.path(percentEncoded: false)) {
            try manager.copyItem(at: file, to: stored)
          }
          let aside = setAsideURL.appending(path: name)
          try? manager.removeItem(at: aside)
          try manager.moveItem(at: file, to: aside)
        }
        names.insert(name)
      }
      for name in names
      where manager.fileExists(atPath: sourceURL.appending(path: name).path(percentEncoded: false))
      {
        try manager.createSymbolicLink(
          atPath: folder.appending(path: name).path(percentEncoded: false),
          withDestinationPath: sourceURL.appending(path: name).path(percentEncoded: false))
      }
    }
  }

  /// For a file-pattern link: moves the matching files a program made new in the folder
  /// (not links) into the store, replacing the store's copy, and links them. At the
  /// session's close, and after a crash at the next launch's start. Their names.
  @discardableResult
  public func collectNewFiles() throws -> [String] {
    guard case .files(let path, let pattern) = target else { return [] }
    let manager = FileManager.default
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    var moved: [String] = []
    for name in try Self.matching(pattern, in: folder) {
      let file = folder.appending(path: name)
      guard !Self.isLink(file), !Self.isFolder(file) else { continue }
      let stored = sourceURL.appending(path: name)
      try manager.createDirectory(at: sourceURL, withIntermediateDirectories: true)
      try? manager.removeItem(at: stored)
      try manager.moveItem(at: file, to: stored)
      try manager.createSymbolicLink(
        atPath: file.path(percentEncoded: false),
        withDestinationPath: stored.path(percentEncoded: false))
      moved.append(name)
    }
    return moved.sorted()
  }

  /// Removes the link and puts back what it set aside; for files, new ones are moved
  /// into the store first.
  public func remove() throws {
    let manager = FileManager.default
    switch target {
    case .folder(let path):
      let folder = URL(fileURLWithPath: path)
      if Self.isLink(folder) { try manager.removeItem(at: folder) }
      if manager.fileExists(atPath: setAside) {
        if !manager.fileExists(atPath: path) {
          try manager.moveItem(at: setAsideURL, to: folder)
        } else {
          try manager.removeItem(at: setAsideURL)
        }
      }
    case .files(let path, let pattern):
      try collectNewFiles()
      let folder = URL(fileURLWithPath: path, isDirectory: true)
      for name in try Self.matching(pattern, in: folder) {
        let file = folder.appending(path: name)
        if Self.isLink(file) { try manager.removeItem(at: file) }
      }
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
  /// docs/modules/wine.md § "The module's own links"
  public static func sessionTemp(prefix: URL, folder: URL, setAside: URL) -> [WineLink] {
    [
      (#"C:\windows\temp"#, "windows"), (#"C:\users\\#(WinePrefix.user)\Temp"#, "user"),
    ].map { target, name in
      WineLink(
        source: folder.appending(path: name, directoryHint: .isDirectory),
        windowsTarget: target, prefix: prefix,
        setAside: setAside.appending(path: name, directoryHint: .isDirectory), seeds: false)
    }
  }

  // MARK: Files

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
