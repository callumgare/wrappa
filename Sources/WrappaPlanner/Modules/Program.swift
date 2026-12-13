import CryptoKit
import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit
import WrappaSyntax

/// A `.wap` file read for planning: the one built, or a module it imports
/// (docs/modules/overview.md § "Importing").
struct LoadedFile {
  /// The file, its real path.
  var url: URL
  /// Its path as `at.file` gives it: from the folder of the `.wap` file the build was given
  /// (docs/building/planning.md § "Its schema").
  var name: String
  var tree: SyntaxTree
  var bound = BoundTree(nodes: [], problems: [], warnings: [], unchecked: [])
  /// Whether it's imported, rather than the `.wap` file built.
  var isModule: Bool
  /// The module each `USE` in it imports, by the `USE`'s location; a `USE` whose module
  /// couldn't be read has none.
  var imports: [SourceLocation: Int] = [:]
  /// What its stages and their names may be written in front of, as the built `.wap` file
  /// names them, one for each chain of imports: `""` for that file, `engine::` for a module
  /// it imports as `engine`, `wine::engine::` for one wine imports.
  var prefixes: [String] = []
  /// Its bytes' SHA-256, in hex, which every `USE --checksum` of it is checked against.
  var sha256 = ""

  /// What its stages are shown with: the shortest of its names, the first in order among
  /// those as short, whatever order its imports were read in
  /// (docs/building/planning.md § "Its schema" - a module's stage through the module's
  /// name as the target's `.wap` file calls it).
  var prefix: String {
    prefixes.min { ($0.count, $0) < ($1.count, $1) } ?? ""
  }
  /// The instructions it registers, and those of the modules it imports, by the names an
  /// importer uses before its own module's name (`INSTALL`, `TOOLS::INSTALL`).
  var instructions: [String: CustomInstruction] = [:]
  /// What each of them returns, by the same names, worked out once; those whose kind can't
  /// be told are left out.
  var returnedKinds: [String: String] = [:]

  /// The kind of handle a use of an instruction returns, by its name as written in this
  /// file; nil when it can't be told.
  func returnedKind(of name: String) -> String? {
    returnedKinds[name.uppercased()]
  }

  /// The folder a relative path written in it is in: a module's own
  /// (docs/wrapp/paths.md § "Paths without a scheme").
  var folder: URL { url.deletingLastPathComponent() }
}

/// The `.wap` file built and every module it imports, directly or through others, each read
/// once, parsed and bound: the built one first.
struct Program {
  var files: [LoadedFile] = []
  /// What reading them found wrong: a module that isn't there, isn't allowed, is a core
  /// module this wrappa doesn't have, or imports itself.
  var problems: [Problem] = []
  let access: Access
  let root: URL
  /// The code instructions' registrations the pre-pass read, which binding reads their
  /// signatures from.
  var code = CodeSignatures()
  /// The core modules the program using wrappa includes, by name, which a `USE` of a bare
  /// name imports (docs/modules/overview.md § "Core modules").
  var cores: [String: CoreModuleText] = [:]

  /// Reads the `.wap` file built, at a path whose folder `at.file` is written from, and the
  /// modules it imports, on a stack deep enough for a chain of them as long as wrappa reads
  /// (`Binder.deepest`); then the names each module is known by.
  static func load(
    _ wapFile: URL, text: String, access: Access, code: CodeSignatures = CodeSignatures(),
    cores: [String: CoreModuleText] = [:]
  ) -> Program {
    DeepStack.run {
      var program = Program(access: access, root: wapFile.deletingLastPathComponent())
      program.code = code
      program.cores = cores
      _ = program.load(
        Access.realPath(wapFile), name: wapFile.lastPathComponent, text: text,
        isModule: false, stack: [])
      program.nameModules()
      return program
    }
  }

  /// Reads one file and what it imports, binding it once they're read. Its index.
  private mutating func load(
    _ url: URL, name: String, text: String, isModule: Bool, stack: [URL]
  ) -> Int {
    let index = files.count
    var tree = Parser.parse(text, file: name, signatures: Signatures())
    files.append(LoadedFile(url: url, name: name, tree: tree, isModule: isModule))
    var unresolved = false
    let code = self.code
    var instructions = CustomInstruction.registered(in: tree.nodes) { register in
      code.registration(in: url, at: register.location)
    }
    for use in Self.uses(in: tree.nodes) {
      guard let module = importModule(use, from: index, stack: stack + [url]) else {
        unresolved = true
        continue
      }
      files[index].imports[use.location] = module
      // docs/modules/overview.md § "Its namespace" - an instruction install is WINE::INSTALL.
      let front = Self.moduleName(of: use).map { $0.uppercased() + "::" }
      if Self.isDirect(use) || front != nil {
        for (name, instruction) in files[module].instructions {
          instructions[(front ?? "") + name] = instructions[(front ?? "") + name] ?? instruction
        }
      }
    }
    // docs/wrapp/blocks-and-scope.md § "Contexts" - a custom instruction named like a
    // keyword of the language is read as one line of words where the keyword isn't taken.
    let sharing = Signatures.sharingKeywords(instructions.keys)
    if !sharing.isEmpty {
      tree = Parser.parse(text, file: name, signatures: Signatures(custom: sharing))
      files[index].tree = tree
    }
    files[index].instructions = instructions
    files[index].returnedKinds = CustomInstruction.returnedKinds(in: instructions)
    files[index].bound = Binder.bind(
      tree, instructions: instructions, unresolvedModules: unresolved)
    return index
  }

  /// The module a `USE` imports: a file, read once whatever names import it, or a core
  /// module, by its name. Each `USE` is checked: what it may read,
  /// before anything about the file is looked at, unless it pins it with `--checksum`,
  /// which every `USE` of the file is checked against.
  /// See docs/modules/overview.md § "Importing".
  private mutating func importModule(_ use: Node, from importer: Int, stack: [URL]) -> Int? {
    guard let word = use.firstPlainWord else { return nil }
    // docs/modules/overview.md § "Importing" - a file starts with ./, ../ or /; anything
    // else is a core module's name.
    if let name = word.literal, !Self.isFilePath(name) {
      return importCore(name, use: use, word: word, stack: stack)
    }
    guard let path = filePath(of: word) else { return nil }
    guard stack.count < Binder.deepest else {
      problems.append(
        Problem(
          check: "too-deep",
          message: "modules import each other more than \(Binder.deepest) deep here: wrappa reads "
            + "no deeper", location: use.location))
      return nil
    }
    let full = URL(fileURLWithPath: HostPath.full(path, folder: files[importer].folder))
    let shown = full.path(percentEncoded: false)
    let checksum = Self.checksum(of: use)
    // Not allowed is said the same whether or not the file is there.
    if checksum == nil && !access.allows(full) {
      problems.append(
        Problem(
          check: "path-not-allowed",
          message: "the module \(shown) is outside the app, and nothing allows reading it: "
            + "allow its folder (--allow-path), or pin it with --checksum",
          location: word.location))
      return nil
    }
    let real = Access.realPath(full)
    if stack.contains(real) {
      problems.append(
        Problem(
          check: "module-cycle",
          message: "\(path) imports itself, through "
            + (stack.drop { $0 != real }.map(\.lastPathComponent) + [full.lastPathComponent])
            .joined(separator: " › "), location: use.location))
      return nil
    }
    let loaded = files.firstIndex { $0.url == real }
    var data: Data?
    if loaded == nil {
      // docs/modules/overview.md § "Importing" - a `USE` names a file, never a folder.
      var isFolder: ObjCBool = false
      if FileManager.default.fileExists(
        atPath: full.path(percentEncoded: false), isDirectory: &isFolder), isFolder.boolValue
      {
        problems.append(
          Problem(
            check: "not-a-file",
            message: "the module \(shown) is a folder: a USE names a module's file",
            location: word.location))
        return nil
      }
      data = try? Data(contentsOf: full)
      guard data != nil else {
        problems.append(
          Problem(
            check: "file-missing", message: "the module \(shown) isn't there",
            location: word.location))
        return nil
      }
    }
    let hash = loaded.map { files[$0].sha256 } ?? FileChecksum.hex(of: data!)
    if let checksum, "sha256:" + hash != checksum.lowercased() {
      problems.append(
        Problem(
          check: "checksum-mismatch",
          message: "the module \(shown) doesn't match its checksum: expected \(checksum), "
            + "found sha256:\(hash)", location: use.location))
      return nil
    }
    if let loaded { return loaded }
    guard let data, let text = String(data: data, encoding: .utf8) else {
      problems.append(
        Problem(
          check: "file-missing", message: "the module \(shown) isn't text",
          location: word.location))
      return nil
    }
    let index = load(
      real, name: displayName(of: full), text: text, isModule: true, stack: stack)
    files[index].sha256 = hash
    return index
  }

  /// A core module, by its name: its `.wap` file, compiled into the program using wrappa,
  /// read once, whatever imports it. It's taken by its name alone: never `DIRECTLY`, nor
  /// pinned with `--checksum`, as it's part of wrappa
  /// (docs/modules/overview.md § "Core modules").
  private mutating func importCore(_ name: String, use: Node, word: Word, stack: [URL]) -> Int? {
    for case .option(let option) in use.items where option.name == "checksum" {
      problems.append(
        Problem(
          check: "unknown-option",
          message: "USE --checksum pins a module's file, and \(name) is a core module, part of "
            + "wrappa, with no file to pin: write USE \(name)", location: option.location))
      return nil
    }
    if Self.isDirect(use) {
      problems.append(
        Problem(
          check: "wrong-argument-count",
          message: "a core module is imported by its name alone, never DIRECTLY: write "
            + "USE \(name), or USE \(name) AS <name>", location: use.location))
      return nil
    }
    guard let module = cores[name.lowercased()] else {
      let file = name.contains("/") || name.lowercased().hasSuffix(".wap")
      problems.append(
        Problem(
          check: "unknown-module",
          message: "\(name) is a core module's name, and the program using wrappa doesn't "
            + "include a core module \(name)"
            + (file ? ": a module's file is written ./\(name)" : ""),
          location: word.location))
      return nil
    }
    let url = module.url
    guard !stack.contains(url) else {
      problems.append(
        Problem(
          check: "module-cycle",
          message: "\(name) imports itself, through "
            + (stack.drop { $0 != url }.map(\.lastPathComponent) + [url.lastPathComponent])
            .joined(separator: " › "), location: use.location))
      return nil
    }
    if let loaded = files.firstIndex(where: { $0.url == url }) { return loaded }
    return load(url, name: module.name, text: module.fileText, isModule: true, stack: stack)
  }

  /// Whether a `USE`'s word names a file, rather than a core module.
  static func isFilePath(_ path: String) -> Bool {
    path.hasPrefix("./") || path.hasPrefix("../") || path.hasPrefix("/")
  }

  /// The names each module is known by from the `.wap` file built, through each chain of
  /// `USE`s that imports it (`wine::eng::`, `eng::`), as names nest
  /// (docs/modules/overview.md § "Its namespace"). A few per module are enough to name it.
  private mutating func nameModules() {
    guard !files.isEmpty else { return }
    files[0].prefixes = [""]
    var pending = [0]
    while let file = pending.popLast() {
      for use in Self.uses(in: files[file].tree.nodes) {
        guard let module = files[file].imports[use.location] else { continue }
        let name = Self.moduleName(of: use)
        guard Self.isDirect(use) || name != nil else { continue }
        for prefix in files[file].prefixes {
          let named = prefix + (name.map { $0 + "::" } ?? "")
          guard !files[module].prefixes.contains(named), files[module].prefixes.count < 16 else {
            continue
          }
          files[module].prefixes.append(named)
          pending.append(module)
        }
      }
    }
  }

  /// A module's path as `at.file` writes it: from the built `.wap` file's folder, or in full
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
  /// `.wap` suffix; nil for one imported `DIRECTLY`, or a file name that makes no
  /// name (docs/modules/overview.md § "Its name").
  /// Its file's name is the path as written, not where a link leads.
  static func moduleName(of use: Node) -> String? {
    if isDirect(use) { return nil }
    if let name = use.asName { return name.literal?.lowercased() }
    guard let path = use.firstPlainWord?.literal else { return nil }
    return fileModuleName(URL(fileURLWithPath: path).lastPathComponent)
  }

  /// A file's name as a module's: without a `.wap` suffix, in any case, or the whole
  /// name when it has none; nil for a name that breaks the rule for stage names
  /// (`2d`) or is `app`, which must be given a name with `AS`.
  static func fileModuleName(_ file: String) -> String? {
    var name = file
    if name.lowercased().hasSuffix(".wap") { name.removeLast(".wap".count) }
    guard name.lowercased() != "app", NameRule.stage.allows(name)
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

extension Program {
  /// The path a `USE` names, written out, of a file (docs/modules/overview.md
  /// § "Importing").
  fileprivate mutating func filePath(of word: Word) -> String? {
    // docs/modules/overview.md § "Importing" - written out, never worked out from a value.
    guard let path = word.literal else {
      problems.append(
        Problem(
          check: "not-written-out",
          message: "a module's path is written out, never worked out from a value (${…}), "
            + "as its module is read before the .wap file runs",
          location: word.location))
      return nil
    }
    return path
  }
}
