import CryptoKit
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A Wrappfile read for planning: the one built, or a module it imports
/// (docs/modules/overview.md § "Importing").
struct LoadedFile {
  /// The file, its real path.
  var url: URL
  /// Its path as `at.file` gives it: from the folder of the Wrappfile the build was given
  /// (docs/building/planning.md § "Its schema").
  var name: String
  var tree: SyntaxTree
  var bound = BoundTree(nodes: [], problems: [], warnings: [], unchecked: [])
  /// Whether it's imported, rather than the Wrappfile built.
  var isModule: Bool
  /// The module each `USE` in it imports, by the `USE`'s location; a `USE` whose module
  /// couldn't be read has none.
  var imports: [SourceLocation: Int] = [:]
  /// What its stages and their names are written in front of, as the built Wrappfile
  /// names them: `""` for that file, `engine::` for a module it imports as `engine`
  /// (docs/building/planning.md § "Its schema" - a module's stage through the module's
  /// name as the target's Wrappfile calls it).
  var prefix: String
  /// The instructions it registers, and those of the modules it imports, by the names an
  /// importer uses before its own module's name (`INSTALL`, `TOOLS::INSTALL`).
  var instructions: [String: CustomInstruction] = [:]

  /// The folder a relative path written in it is in: a module's own
  /// (docs/wrappfile/paths.md § "Paths without a scheme").
  var folder: URL { url.deletingLastPathComponent() }
}

/// The Wrappfile built and every module it imports, directly or through others, each read
/// once, parsed and bound: the built one first.
struct Program {
  var files: [LoadedFile] = []
  /// What reading them found wrong: a module that isn't there, isn't allowed, is a core
  /// module this wrappa doesn't have, or imports itself.
  var problems: [Problem] = []
  let access: Access
  let root: URL

  /// Reads the Wrappfile built, at a path whose folder `at.file` is written from, and the
  /// modules it imports. Nil when the Wrappfile can't be read.
  static func load(_ wrappfile: URL, text: String, access: Access) -> Program {
    var program = Program(access: access, root: wrappfile.deletingLastPathComponent())
    _ = program.load(
      Access.realPath(wrappfile), name: wrappfile.lastPathComponent, text: text, isModule: false,
      prefix: "", stack: [])
    return program
  }

  /// Reads one file and what it imports, binding it once they're read. Its index.
  private mutating func load(
    _ url: URL, name: String, text: String, isModule: Bool, prefix: String, stack: [URL]
  ) -> Int {
    let index = files.count
    let tree = Parser.parse(text, file: name, signatures: Signatures())
    files.append(LoadedFile(url: url, name: name, tree: tree, isModule: isModule, prefix: prefix))
    var unresolved = false
    var instructions = CustomInstruction.registered(in: tree.nodes)
    for use in Self.uses(in: tree.nodes) {
      guard let module = importModule(use, from: index, stack: stack + [url]) else {
        unresolved = true
        continue
      }
      files[index].imports[use.location] = module
      // docs/modules/overview.md § "Its namespace" - an instruction install is WINE::INSTALL.
      let front = Self.moduleName(of: use, file: files[module]).map { $0.uppercased() + "::" }
      if Self.isDirect(use) || front != nil {
        for (name, instruction) in files[module].instructions {
          instructions[(front ?? "") + name] = instructions[(front ?? "") + name] ?? instruction
        }
      }
    }
    files[index].instructions = instructions
    files[index].bound = Binder.bind(
      tree, instructions: instructions, unresolvedModules: unresolved)
    return index
  }

  /// The module a `USE` imports: a file, read once whatever names import it, or a core
  /// module, of which this wrappa has none yet.
  private mutating func importModule(_ use: Node, from importer: Int, stack: [URL]) -> Int? {
    guard let word = use.firstPlainWord else { return nil }
    guard let path = word.literal else {
      problems.append(
        Problem(
          check: "not-yet-supported",
          message: "a module's path is written out: one worked out from a value isn't read yet",
          location: word.location))
      return nil
    }
    // docs/modules/overview.md § "Importing" - a file starts with ./, ../ or /; anything
    // else is a core module's name.
    guard path.hasPrefix("./") || path.hasPrefix("../") || path.hasPrefix("/") else {
      let file = path.contains("/") || path.lowercased().hasSuffix(".wrappfile")
      problems.append(
        Problem(
          check: "unknown-module",
          message: "\(path) is a core module's name, and this wrappa has no core module \(path)"
            + (file ? ": a module's file is written ./\(path)" : ""),
          location: word.location))
      return nil
    }
    let full = URL(fileURLWithPath: HostPath.full(path, folder: files[importer].folder))
    let real = Access.realPath(full)
    if stack.contains(real) {
      problems.append(
        Problem(
          check: "module-cycle",
          message: "\(path) imports itself, through "
            + (stack.drop { $0 != real }.map(\.lastPathComponent) + [real.lastPathComponent])
            .joined(separator: " › "), location: use.location))
      return nil
    }
    if let loaded = files.firstIndex(where: { $0.url == real }) { return loaded }
    let shown = full.path(percentEncoded: false)
    let data: Data
    do {
      data = try Data(contentsOf: full)
    } catch {
      problems.append(
        Problem(
          check: "file-missing", message: "the module \(shown) isn't there",
          location: word.location))
      return nil
    }
    // docs/modules/overview.md § "Importing" - read only when it's allowed, or pinned.
    if let checksum = Self.checksum(of: use) {
      let actual = "sha256:" + FileChecksum.hex(of: data)
      guard actual.lowercased() == checksum.lowercased() else {
        problems.append(
          Problem(
            check: "checksum-mismatch",
            message: "the module \(shown) doesn't match its checksum: expected \(checksum), "
              + "found \(actual)", location: use.location))
        return nil
      }
    } else if !access.allows(full) {
      problems.append(
        Problem(
          check: "path-not-allowed",
          message: "the module \(shown) is outside the app, and nothing allows reading it: "
            + "allow its folder (--allow-path), or pin it with --checksum",
          location: word.location))
      return nil
    }
    guard let text = String(data: data, encoding: .utf8) else {
      problems.append(
        Problem(
          check: "file-missing", message: "the module \(shown) isn't text",
          location: word.location))
      return nil
    }
    let prefix =
      files[importer].prefix
      + (Self.isDirect(use) ? "" : (Self.moduleName(of: use, url: real) ?? "?") + "::")
    return load(
      real, name: displayName(of: full), text: text, isModule: true, prefix: prefix,
      stack: stack)
  }

  /// A module's path as `at.file` writes it: from the built Wrappfile's folder, or in full
  /// when it's outside it.
  private func displayName(of url: URL) -> String {
    let folder = root.standardizedFileURL.path(percentEncoded: false)
    let path = url.standardizedFileURL.path(percentEncoded: false)
    let base = folder.hasSuffix("/") ? folder : folder + "/"
    return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
  }

  /// Every `USE` in nodes, at any depth, in the order written.
  static func uses(in nodes: [Node], depth: Int = 0) -> [Node] {
    guard depth <= Binder.deepest else { return [] }
    var found: [Node] = []
    for node in nodes {
      if node.keyword.uppercased() == "USE" { found.append(node) }
      found += uses(in: node.body ?? [], depth: depth + 1)
      for branch in node.branches { found += uses(in: branch.body, depth: depth + 1) }
    }
    return found
  }

  /// Whether a `USE` imports `DIRECTLY`.
  static func isDirect(_ use: Node) -> Bool {
    use.asName == nil && use.items.count >= 2
      && {
        if case .word(let word) = use.items.last {
          word.literal?.uppercased() == "DIRECTLY"
        } else {
          false
        }
      }()
  }

  /// `--checksum=sha256:<hash>` on a `USE`, as written.
  static func checksum(of use: Node) -> String? {
    for case .option(let option) in use.items where option.name == "checksum" {
      if case .word(let word)? = option.value { return word.literal }
    }
    return nil
  }

  /// The name a `USE` gives its module: `AS <name>`, or its file's name without a
  /// `.wrappfile` suffix; nil for one imported `DIRECTLY`, or a file name that makes no
  /// name (docs/modules/overview.md § "Its name").
  static func moduleName(of use: Node, file: LoadedFile) -> String? {
    moduleName(of: use, url: file.url)
  }

  static func moduleName(of use: Node, url: URL) -> String? {
    if isDirect(use) { return nil }
    if let name = use.asName { return name.literal?.lowercased() }
    return fileModuleName(url.lastPathComponent)
  }

  /// A file's name as a module's: without a `.wrappfile` suffix, in any case; nil for a
  /// file named just `Wrappfile`, or a name that breaks the rule for stage names or is
  /// `app`, which must be given a name with `AS`.
  static func fileModuleName(_ file: String) -> String? {
    var name = file
    if name.lowercased().hasSuffix(".wrappfile") { name.removeLast(".wrappfile".count) }
    guard name.lowercased() != "wrappfile", name.lowercased() != "app",
      NameRule.stage.allows(name)
    else { return nil }
    return name.lowercased()
  }
}

extension FileChecksum {
  /// The SHA-256 of bytes, in hex.
  static func hex(of data: Data) -> String {
    var hasher = SHA256()
    hasher.update(data: data)
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
