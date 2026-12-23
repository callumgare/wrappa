import Foundation
import WrappaExtensionKit

/// `EDIT`: changes settings in `.ini` files or a property list
/// (docs/wrapp/instructions/edit.md § "EDIT").
///
/// wrappa's own editors, `--ini` and `--plist`, are declared here; a registered editor's
/// options are its signature's, planned by the planner.
public struct Edit: WrappaInstruction {
  public static let keyword = "EDIT"

  @Option(name: "ini", repeating: .text) var ini: [String]
  @Option(name: "keys-must-exist") var keysMustExist = false
  @Option(name: "plist", repeating: .text) var plist: [String]
  @Option(name: "create") var create = false
  @Argument(name: "target", kind: .text(.anyPath)) var target: String?

  public init() {}

  public func body(_ step: any StepContext) async throws {
    guard let core = step as? any CoreStepContext else {
      throw step.refuse("EDIT is wrappa's own")
    }
    // docs/wrapp/instructions/edit.md § "EDIT" - an EDIT uses one editor, and --ini and
    // --plist have no default target.
    if !ini.isEmpty && !plist.isEmpty {
      throw core.problem(
        "two-editors", "EDIT uses one editor: --ini and --plist are two; give each its own EDIT")
    }
    if ini.isEmpty && plist.isEmpty {
      throw core.problem("missing-option", "EDIT needs an editor's option: --ini or --plist")
    }
    guard let target else {
      throw core.problem(
        "wrong-argument-count",
        "EDIT needs its target: --\(ini.isEmpty ? "plist" : "ini") has no default target")
    }
    if keysMustExist && ini.isEmpty {
      throw core.problem("unknown-option", "--keys-must-exist is --ini's, not --plist's")
    }
    // docs/wrapp/paths.md § "Where a path can have a scheme" - a registered scheme's
    // path was resolved when planned; what's left with a scheme (a stage's, a store's, a
    // URL) isn't a file in the app or the Mac's for a build's EDIT to change.
    if target.contains("://") {
      throw core.problem(
        "wrong-kind",
        "EDIT of \(target): a build's EDIT changes a file in the app or on the Mac, not a "
          + "stage's, a store's or a URL")
    }
    let iniSettings = try ini.map { option in
      guard let setting = IniSetting(option) else {
        throw core.problem(
          "wrong-kind", "--ini=\(option): it's written --ini=<section>.<key>=<value>")
      }
      return setting
    }
    let plistSettings = try plist.map { option in
      guard let setting = PlistSetting(option) else {
        throw core.problem(
          "wrong-kind", "--plist=\(option): it's written --plist=<key>[:<type>]=<value>")
      }
      return setting
    }
    let glob = !ini.isEmpty && Self.isGlob(target)
    // docs/wrapp/instructions/edit.md § "EDIT" - --create with a glob is found when the
    // build is planned, as the line shows it.
    if glob && create {
      throw core.problem(
        "create-with-glob",
        "--create makes one file, and \(target) is a pattern: there's no one file to make")
    }

    try await step.work("edit") {
      let contents = try step.tree()
      let tree = AppTree(contents: contents)
      if plistSettings.isEmpty {
        for file in try Self.iniFiles(target, glob: glob, create: create, in: contents, tree) {
          try Self.edit(file, named: Self.shown(file, in: contents), tree) { data in
            Data(
              try IniEditor.edit(
                Array(data), settings: iniSettings, keysMustExist: keysMustExist))
          }
        }
      } else {
        let file = try Self.file(
          target, create: create, empty: PlistEditor.empty, in: contents, tree)
        try Self.edit(file, named: target, tree) { data in
          try PlistEditor.edit(data, settings: plistSettings)
        }
      }
    }
  }

  /// A launch's `EDIT`: `target`, a path in `folder` (a store's), edited as a build's is in
  /// the app's tree, which a launch never writes to
  /// (docs/wrapp/instructions/edit.md § "EDIT").
  package static func editAtLaunch(
    _ target: String, in folder: URL, ini: [String], plist: [String], keysMustExist: Bool,
    create: Bool
  ) throws {
    if !ini.isEmpty && !plist.isEmpty {
      throw Refusal("EDIT uses one editor: --ini and --plist are two; give each its own EDIT")
    }
    let iniSettings = try ini.map { option in
      guard let setting = IniSetting(option) else {
        throw Refusal("--ini=\(option): it's written --ini=<section>.<key>=<value>")
      }
      return setting
    }
    let plistSettings = try plist.map { option in
      guard let setting = PlistSetting(option) else {
        throw Refusal("--plist=\(option): it's written --plist=<key>[:<type>]=<value>")
      }
      return setting
    }
    // docs/wrapp/paths.md § "`store://`" - the file is in the store's folder: a `..`
    // never leaves it, and the tree it's written in is the folder alone.
    guard let target = StorePath.normalize(target) else {
      throw Refusal("\(target) leaves its store's folder")
    }
    let glob = !ini.isEmpty && isGlob(target)
    if glob && create {
      throw Refusal(
        "--create makes one file, and \(target) is a pattern: there's no one file to make")
    }
    let tree = AppTree(folder: folder)
    if plistSettings.isEmpty {
      for file in try iniFiles(target, glob: glob, create: create, in: folder, tree) {
        try edit(file, named: shown(file, in: folder), tree) { data in
          Data(try IniEditor.edit(Array(data), settings: iniSettings, keysMustExist: keysMustExist))
        }
      }
    } else {
      let file = try file(target, create: create, empty: PlistEditor.empty, in: folder, tree)
      try edit(file, named: target, tree) { data in
        try PlistEditor.edit(data, settings: plistSettings)
      }
    }
  }

  /// Rewrites a file, failing with its name: the new contents are written beside it and
  /// renamed over it, so a reader (a program running at launch) never sees half of it, and
  /// it keeps its mode. A file with other hard links is written in place instead, so they
  /// all keep seeing it. A read-only file or folder is made writable for the write and its
  /// mode put back, as a `RUN` as root could edit it.
  static func edit(_ file: URL, named: String, _ tree: AppTree, _ change: (Data) throws -> Data)
    throws
  {
    do {
      let real = try tree.file(file, shown: named)
      let data = try Data(contentsOf: real)
      let changed = try change(data)
      guard changed != data else { return }
      try replace(real, with: changed)
    } catch let refusal as Refusal {
      throw Refusal("\(named): \(refusal.message)")
    }
  }

  private static func replace(_ real: URL, with changed: Data) throws {
    let manager = FileManager.default
    let path = real.path(percentEncoded: false)
    let attributes = try manager.attributesOfItem(atPath: path)
    let mode = attributes[.posixPermissions] as? Int ?? 0o644
    if (attributes[.referenceCount] as? Int ?? 1) > 1 {
      try writable(path, mode: mode) { try changed.write(to: real) }
      return
    }
    let folder = real.deletingLastPathComponent()
    let folderPath = folder.path(percentEncoded: false)
    let folderMode = try manager.attributesOfItem(atPath: folderPath)[.posixPermissions] as? Int
    try writable(folderPath, mode: folderMode ?? 0o755) {
      let temporary = folder.appending(path: ".\(real.lastPathComponent).wrappa-edit-\(UUID())")
      let temporaryPath = temporary.path(percentEncoded: false)
      defer { try? manager.removeItem(at: temporary) }
      try changed.write(to: temporary)
      try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: temporaryPath)
      guard rename(temporaryPath, path) == 0 else {
        throw Refusal("can't be replaced: \(String(cString: strerror(errno)))")
      }
    }
  }

  /// Runs `body` with the owner's write bit on `path`, put back as `mode` after.
  private static func writable(_ path: String, mode: Int, _ body: () throws -> Void) throws {
    let manager = FileManager.default
    if mode & 0o200 == 0 {
      try manager.setAttributes([.posixPermissions: mode | 0o200], ofItemAtPath: path)
    }
    defer {
      if mode & 0o200 == 0 {
        try? manager.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
      }
    }
    try body()
  }

  /// Whether a path is a glob: a `*` or `?` in its last part
  /// (docs/wrapp/instructions/edit.md § "EDIT").
  package static func isGlob(_ path: String) -> Bool {
    let last = path.split(separator: "/").last ?? ""
    return last.contains("*") || last.contains("?")
  }

  /// A path in the app as the person wrote it, from `Contents/`.
  static func shown(_ file: URL, in contents: URL) -> String {
    let parts = Access.realPath(file, followingLast: false).pathComponents
    let base = Access.realPath(contents).pathComponents
    guard parts.starts(with: base) else { return file.path(percentEncoded: false) }
    return parts.dropFirst(base.count).joined(separator: "/")
  }

  /// The files an `--ini` target means: the file; every `*.ini` directly in a folder; or
  /// each file a glob matches (docs/wrapp/instructions/edit.md § "EDIT").
  static func iniFiles(
    _ target: String, glob: Bool, create: Bool, in contents: URL, _ tree: AppTree
  ) throws -> [URL] {
    let manager = FileManager.default
    if glob {
      let folderPath = (target as NSString).deletingLastPathComponent
      let pattern = (target as NSString).lastPathComponent
      let folder = try AppPath.resolve(folderPath.isEmpty ? "." : folderPath, in: contents)
      let names =
        (try? manager.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
      let matched = names.sorted().filter { Glob.matches(pattern, $0) }
        .map { folder.appending(path: $0) }
        .filter { isFile($0) }
      guard !matched.isEmpty else {
        throw Refusal("no file matches the pattern \(target)")
      }
      return matched
    }
    let url = try AppPath.resolve(target, in: contents)
    var isFolder: ObjCBool = false
    if manager.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isFolder),
      isFolder.boolValue
    {
      // docs/wrapp/instructions/edit.md § "EDIT" - --create with a folder fails the step,
      // as only the tree shows it's one.
      if create {
        throw Refusal(
          "--create makes one file, and \(target) is a folder: there's no one file to make")
      }
      let real = Access.realPath(url)
      let names = try manager.contentsOfDirectory(atPath: real.path(percentEncoded: false))
      // A name starting with `.` (an AppleDouble `._x.ini`) isn't one, as with a glob.
      let files = names.sorted()
        .filter { !$0.hasPrefix(".") && ($0 as NSString).pathExtension.lowercased() == "ini" }
        .map { url.appending(path: $0) }
        .filter { isFile($0) }
      // docs/wrapp/instructions/edit.md § "EDIT" - no file matched fails the step.
      guard !files.isEmpty else {
        throw Refusal("the folder \(target) has no .ini file directly in it")
      }
      return files
    }
    return [try file(target, create: create, empty: Data(), in: contents, tree)]
  }

  /// The one file a target names; with `--create`, made with `empty` if it isn't there,
  /// with any folders above it.
  static func file(
    _ target: String, create: Bool, empty: Data, in contents: URL, _ tree: AppTree
  ) throws -> URL {
    let url = try AppPath.resolve(target, in: contents)
    let path = url.path(percentEncoded: false)
    var isFolder: ObjCBool = false
    if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) {
      if isFolder.boolValue {
        throw Refusal("\(target) is a folder, and this editor takes a file")
      }
      return url
    }
    guard create else {
      throw Refusal("\(target) isn't there (--create makes it)")
    }
    // A link to nothing would lead the new file wherever it points.
    if (try? FileManager.default.attributesOfItem(atPath: path)) != nil {
      throw Refusal("\(target) is a link to nothing, which --create doesn't follow")
    }
    try tree.makeFolder(url.deletingLastPathComponent(), shown: target)
    try empty.write(to: try tree.file(url, shown: target))
    return url
  }

  /// Whether what's at a URL is a file, a link to one included.
  private static func isFile(_ url: URL) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(
      atPath: url.path(percentEncoded: false), isDirectory: &isFolder) && !isFolder.boolValue
  }
}

/// A glob's last part: `*` any run of characters, `?` any one, a leading `.` matched only
/// by a `.`, as a shell does; the rest as written (docs/wrapp/instructions/edit.md § "EDIT").
package enum Glob {
  package static func matches(_ pattern: String, _ name: String) -> Bool {
    if name.hasPrefix(".") && !pattern.hasPrefix(".") { return false }
    return matches(Array(pattern), Array(name))
  }

  private static func matches(_ pattern: [Character], _ name: [Character]) -> Bool {
    // Positions reached in the name after each pattern character.
    var reached: Set<Int> = [0]
    for character in pattern {
      var next: Set<Int> = []
      for position in reached {
        switch character {
        case "*": next.formUnion(position...name.count)
        case "?": if position < name.count { next.insert(position + 1) }
        default:
          if position < name.count && name[position] == character { next.insert(position + 1) }
        }
      }
      reached = next
      if reached.isEmpty { return false }
    }
    return reached.contains(name.count)
  }
}
