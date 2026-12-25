import Foundation
import WrappaExtensionKit

/// `ADD`: puts a file or folder in the tree (docs/wrapp/instructions/add.md § "ADD"): one
/// of the Mac's, another stage's (`stage://`) or a download, as it is or unpacked.
public struct Add: WrappaInstruction {
  public static let keyword = "ADD"
  public static let usableIn: Set<Use> = [.build]

  @Option(name: "checksum", kind: .text(.checksum)) var checksum: String?
  @Option(name: "mirror", repeating: .text(.url)) var mirrors: [String]
  @Option(name: "unpack", repeating: .any) var unpack: [JSONValue]
  @Option(name: "chmod", kind: Schema.text.pattern("^0?[0-7]{3}$")) var chmod: String?
  @Option(name: "rebuild-on-contents-change") var rebuildOnContentsChange = true
  @Option(name: "accept-license") var acceptLicense = false
  @Argument(name: "source", kind: .text(.hostRelativePath)) var source: String
  @Argument(name: "destination", kind: .text(.appRelativePath)) var destination: String

  public init() {}

  /// Whether a source is a download wrappa makes itself: `http` or `https`.
  package static func isDownload(_ source: String) -> Bool {
    let lower = source.lowercased()
    return lower.hasPrefix("http://") || lower.hasPrefix("https://")
  }

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("ADD is wrappa's own")
    }
    let stage = Self.stagePath(source)
    // docs/extensions/extension-points.md § "Downloading" - a registered scheme's path
    // that resolves to its own is downloaded by its handler, then wrappa's, as a URL's is.
    let handled = await core.downloadedByHandler(source)
    let download = Self.isDownload(source) || handled
    // docs/wrapp/paths.md § "`store://`" - ADD reads a store's file; which store, and
    // that a build may reach it, is the planner's.
    let store = StorePath.split(source)
    if stage == nil && !download && store == nil && source.contains("://") {
      // docs/wrapp/paths.md § "Paths with a scheme" - a scheme no registration names.
      throw core.problem(
        "undeclared-name", "\(source): nothing registers its path scheme here")
    }
    let levels = try unpackLevels(core)
    try checkOptions(core, levels: levels, download: download)
    let mode = try chmod.map { try Self.mode($0) }
    var downloadName = "download"
    if download {
      // A download's name is its URL's last segment; one ending in `/` has none, so
      // <dest> must name the file.
      if let own = RequestURL.name(of: source) {
        downloadName = own
      } else if destination.hasSuffix("/") {
        throw core.problem(
          "download-needs-a-name",
          "\(source) names no file, so ADD's destination must: \(destination) ends in /")
      }
      try await core.requestAccess(source, pinned: checksum != nil)
    }
    // docs/wrapp/instructions/add.md § "ADD" - a stage's path is always allowed: it's read
    // from that stage's tree, built first.
    let read =
      stage == nil && !download && store == nil
      ? try await step.fsAccess(source, checksum: checksum) : nil
    if let read, !levels.isEmpty, Self.isFolder(read) {
      throw core.problem(
        "unpack-not-a-file", "ADD --unpack unpacks a file, and \(source) is a folder")
    }
    let name = downloadName
    let addedAs = Self.form(source: source, levels: levels, download: download)
    try await step.work("add") {
      let contents = try step.tree()
      let temporary = try core.temporaryFolder()
      var from: URL
      if download {
        // Checked against the checksum as it's downloaded.
        from = try await core.download(
          source, checksum: checksum, mirrors: mirrors, name: name)
      } else if let store {
        from = try await core.storeFile(store.store, path: store.path)
      } else {
        from = try read ?? Self.stageFile(stage!, in: core)
        if let checksum {
          // What's checked is what's added, alone: a copy of the source of its own, before
          // it's merged into what's at <dest>, unpacked, or given --chmod
          // (docs/wrapp/instructions/add.md § "ADD" - a folder is checked as it's added).
          let copy = temporary.appending(
            path: "checked-\(UUID().uuidString)/\(from.lastPathComponent)")
          try FileManager.default.createDirectory(
            at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
          // The source's own link is followed, as `wrappa hash` follows it
          // (docs/cli/hash.md § "wrappa hash"); links inside a folder are copied as links.
          try FileManager.default.copyItem(at: Access.realPath(from), to: copy)
          try FileChecksum.verify(copy, matches: checksum, shown: source)
          from = copy
        }
      }
      if !levels.isEmpty {
        guard !Self.isFolder(from) else {
          throw core.problem(
            "unpack-not-a-file", "ADD --unpack unpacks a file, and \(source) is a folder")
        }
        let unpacking = Date()
        let unpacked = try await unpacked(
          from, levels: levels, core: core, temporary: temporary)
        // docs/formats/events.md § "The builder's events" - a download's report says how long
        // unpacking it took.
        if download { await core.unpacked(seconds: Date().timeIntervalSince(unpacking)) }
        guard let unpacked else { return }
        from = unpacked
      }
      try FileCopy.add(from, to: destination, in: contents, mode: mode, form: addedAs)
    }
  }

  /// How the source is added (docs/wrapp/instructions/add.md § "ADD"): an archive unpacked
  /// whole into `<dest>`; a source, or the path `--unpack` takes out, written ending in `/`
  /// or `/.` as its contents, as `cp -Rp <src>/` copies; anything else as itself.
  static func form(source: String, levels: [String?], download: Bool) -> FileCopy.Form {
    switch levels.last {
    case nil: return !download && HostPath.writtenAsFolder(source) ? .contents : .item
    case nil?: return .unpacked
    case let path??: return HostPath.writtenAsFolder(path) ? .contents : .item
    }
  }

  /// Each level unpacked in turn, by the registered unpacker that handles it or wrappa's
  /// own; nil when the last, whole, was unpacked into the destination by its handler
  /// (docs/extensions/extension-points.md § "REGISTER UNPACKER" - it unpacks all of it).
  func unpacked(
    _ archive: URL, levels: [String?], core: any CoreStepContext, temporary: URL
  ) async throws -> URL? {
    var from = archive
    for (index, level) in levels.enumerated() {
      switch try await core.unpackWithHandler(
        from, level: index, path: level, temporary: temporary, mount: nil)
      {
      case .intoDestination?:
        return nil
      case .at(let folder)?:
        from = try level.map { try Self.inUnpacked($0, folder: folder) } ?? folder
      case nil:
        let (archive, acceptLicense) = (from, acceptLicense)
        // An image waits on `hdiutil`, and any archive may take a while.
        from = try await offThePool {
          try Self.unpack(
            archive, levels: [level], temporary: temporary, acceptLicense: acceptLicense)
        }
      }
    }
    return from
  }

  /// The options that go only with others: `--accept-license` with `--unpack`, `--mirror`
  /// with `--checksum` and a download.
  func checkOptions(_ core: any CoreStepContext, levels: [String?], download: Bool) throws {
    // docs/wrapp/instructions/add.md § "ADD" - `--accept-license` only with `--unpack`.
    if acceptLicense && levels.isEmpty {
      throw core.problem(
        "accept-license-without-unpack",
        "ADD --accept-license needs --unpack: only a disk image being unpacked has a licence agreement to accept"
      )
    }
    // docs/wrapp/instructions/add.md § "ADD" - `--mirror` only with `--checksum`, and only
    // for a download.
    if !mirrors.isEmpty {
      if checksum == nil {
        throw core.problem(
          "mirror-without-checksum",
          "ADD --mirror needs --checksum: the checksum is what makes another URL safe")
      }
      if !download {
        throw core.problem(
          "mirror-not-a-download", "ADD --mirror is for a download, and \(source) isn't one")
      }
    }
  }

  /// `--unpack`'s levels, in order: a path in the archive, or nil for all of it. Every
  /// one but the last names the file the next unpacks.
  func unpackLevels(_ core: any CoreStepContext) throws -> [String?] {
    var levels: [String?] = []
    for (index, value) in unpack.enumerated() {
      switch value {
      case .string(let path) where !path.isEmpty: levels.append(path)
      case .bool(true) where index == unpack.count - 1: levels.append(nil)
      default:
        throw core.problem(
          "wrong-kind",
          "ADD --unpack: every --unpack but the last names the file the next one unpacks")
      }
    }
    return levels
  }

  /// Unpacks a file over each level in turn, in a folder of the step's own; returns the
  /// last level's file, or the folder holding all of it.
  static func unpack(
    _ archive: URL, levels: [String?], temporary: URL, acceptLicense: Bool = false
  ) throws -> URL {
    var current = archive
    for (index, level) in levels.enumerated() {
      let folder = temporary.appending(path: "unpacked-\(index)-\(UUID().uuidString)")
      if let path = level {
        current = try Unpacker.extract(
          path, from: current, into: folder, temporary: temporary, acceptLicense: acceptLicense)
      } else {
        try Unpacker.unpackAll(
          current, into: folder, temporary: temporary, acceptLicense: acceptLicense)
        current = folder
      }
    }
    return current
  }

  /// A path in what an unpacker unpacked, which must be there, and must not lead out of
  /// it, through `..` or a link.
  package static func inUnpacked(_ path: String, folder: URL) throws -> URL {
    let file = try AppPath.resolve(path, in: folder)
    let real = Access.realPath(file)
    guard real.pathComponents.starts(with: Access.realPath(folder).pathComponents) else {
      throw Refusal("\(path) leads out of what was unpacked")
    }
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      throw Refusal("\(path) isn't in what was unpacked")
    }
    return file
  }

  static func isFolder(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(
      atPath: url.path(percentEncoded: false), isDirectory: &isFolder) && isFolder.boolValue
  }

  /// `stage://<stage>/<path>`'s stage and path, or nil for another source
  /// (docs/wrapp/paths.md § "`stage://`" - the stage's name ends at the first `/`).
  static func stagePath(_ source: String) -> (stage: String, path: String)? {
    guard source.hasPrefix("stage://") else { return nil }
    let rest = source.dropFirst("stage://".count)
    guard let slash = rest.firstIndex(of: "/") else { return (String(rest), "") }
    return (String(rest[..<slash]), String(rest[rest.index(after: slash)...]))
  }

  /// The file a stage's path names, in its tree, which it mustn't leave through a link.
  static func stageFile(_ stage: (stage: String, path: String), in core: any CoreStepContext)
    throws -> URL
  {
    let contents = try core.stageContents(stage.stage)
    let file = try AppPath.resolve(stage.path, in: contents)
    let real = Access.realPath(file)
    // Bounded at the stage's Contents/, as a step's tree is (docs/wrapp/paths.md § "`stage://`").
    let tree = Access.realPath(contents)
    guard real.pathComponents.starts(with: tree.pathComponents) else {
      throw Refusal("stage://\(stage.stage)/\(stage.path) leads out of that stage's tree")
    }
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      throw Refusal("stage://\(stage.stage)/\(stage.path) isn't in that stage's tree")
    }
    return file
  }

  /// A mode written in octal, as `--chmod` takes it.
  static func mode(_ text: String) throws -> Int {
    guard let mode = Int(text, radix: 8), mode <= 0o777 else {
      throw Refusal("--chmod=\(text) isn't a mode from 000 to 777")
    }
    return mode
  }
}
