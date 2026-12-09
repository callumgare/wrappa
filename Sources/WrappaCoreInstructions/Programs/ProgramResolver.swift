import Foundation
import WrappaExtensionKit

/// A program a step uses, as resolved when planned, or when built for one in the tree
/// (docs/isolation.md § "How one is resolved").
package struct ResolvedProgram: Sendable, Hashable {
  /// As written: the first word, a `--uses`, or a shebang's interpreter.
  package var name: String
  /// Its real path; a path in the app, from `Contents/`, for one in the tree.
  package var path: String
  /// Where it was found, before its links were followed, when that's elsewhere.
  package var foundAt: String?
  /// The search path's folder it was found in, for a bare name, which the step's `PATH`
  /// gets so the shell finds it (docs/isolation.md § "The search path").
  package var folder: String?
  /// The installation allowed with it: a Homebrew keg, MacPorts, the Nix store path, or
  /// the folder above an allowed `bin/`.
  package var installation: String?
  package var interpreter: Interpreter
  /// The libraries it loads that aren't macOS's own, and theirs, each with its
  /// installation.
  package var libraries: [Library]
  /// Whether it's in the app's tree.
  package var inTree = false

  package indirect enum Interpreter: Sendable, Hashable {
    /// A Mach-O, or a script whose interpreter is the kernel's to find: none.
    case none
    /// A script in the tree whose shebang is read when the build reaches it
    /// (docs/building/layers.md § "A script's interpreter").
    case decidedWhenBuilt
    case program(ResolvedProgram)
  }

  package struct Library: Sendable, Hashable {
    package var path: String
    package var installation: String?
  }

  /// As the plan's JSON shows it: `{"name", "path", "interpreter", "installation"}`
  /// (docs/building/planning.md § "Its schema").
  package var json: JSONValue {
    let interpreterJSON: JSONValue =
      switch interpreter {
      case .none: .null
      case .decidedWhenBuilt: "decided when built"
      case .program(let program): program.json
      }
    return [
      "name": .string(name), "path": .string(path), "interpreter": interpreterJSON,
      "installation": installation.map(JSONValue.string) ?? .null,
    ]
  }

  /// What the step's sandbox lets it read and run for this program: the program, its
  /// installation, its libraries and theirs, and its interpreter's, as real paths; and,
  /// in `exact`, the links it was found through.
  package var allowed: (paths: [String], exact: [String]) {
    var paths: [String] = []
    var exact: [String] = []
    if !inTree {
      paths.append(path)
      if let foundAt { exact.append(foundAt) }
      if let installation { paths.append(installation) }
      for library in libraries {
        paths.append(library.path)
        if let installation = library.installation { paths.append(installation) }
      }
    }
    if case .program(let interpreter) = interpreter {
      let more = interpreter.allowed
      paths += more.paths
      exact += more.exact
    }
    return (paths, exact)
  }
}

/// Why a program couldn't be resolved, as the plan reports it.
package struct ProgramNotFound: Error, Sendable, CustomStringConvertible {
  package var check: String
  package var message: String
  package var description: String { message }
}

/// Resolves the programs a step uses: on the search path, links followed, a script's
/// interpreter, Apple's `xcrun` stubs, installations and libraries
/// (docs/isolation.md § "Programs a step uses").
package struct ProgramResolver: Sendable {
  /// The search path wrappa was given, the whole of it.
  package var searchPath: [String]
  /// What the build may read: the folder above a `bin/` it covers is an installation.
  package var access: Access
  /// The tree's `Contents/`, when the build has one to look in; nil when planned.
  package var tree: URL?
  /// The active developer folder (`xcode-select -p`), or nil where there's none.
  package var developerFolder: String?

  package init(
    searchPath: [String], access: Access, tree: URL? = nil,
    developerFolder: String? = ProgramResolver.activeDeveloperFolder()
  ) {
    self.searchPath = searchPath
    self.access = access
    self.tree = tree
    self.developerFolder = developerFolder
  }

  /// macOS's own folders, always on a step's `PATH` (docs/isolation.md § "The search path").
  package static let macOSFolders = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

  /// Resolves a program as written. Nil for one of macOS's own, which needs nothing.
  package func resolve(_ written: String) throws(ProgramNotFound) -> ResolvedProgram? {
    var found: String
    var folder: String?
    if written.hasPrefix("/") {
      found = written
      guard Self.isExecutableFile(found) else {
        throw ProgramNotFound(
          check: "program-not-found", message: "\(written) isn't a program that's there")
      }
    } else if written.contains("/") {
      return try resolveInTree(written)
    } else {
      guard let (path, inFolder) = lookUp(written) else {
        throw ProgramNotFound(
          check: "program-not-found",
          message: "\(written) isn't on the search path (\(searchPath.joined(separator: ":")))")
      }
      found = path
      folder = inFolder
    }
    return try resolveFile(written, found: found, folder: folder, withInterpreter: true)
  }

  /// A path in the app: its interpreter, read once the build reaches the step.
  private func resolveInTree(_ written: String) throws(ProgramNotFound) -> ResolvedProgram? {
    let normalized: String
    do {
      normalized = try AppPath.normalize(written)
    } catch {
      throw ProgramNotFound(check: "program-not-found", message: "\(written) leaves the app")
    }
    var program = ResolvedProgram(
      name: written, path: normalized, foundAt: nil, folder: nil, installation: nil,
      interpreter: .decidedWhenBuilt, libraries: [], inTree: true)
    guard let tree else { return program }
    let file = tree.appending(path: normalized)
    program.interpreter = .none
    if let shebang = Shebang.read(file) {
      program.interpreter = try interpreter(shebang)
    }
    return program
  }

  /// A file of the Mac's, found: links followed, its stub, installation, libraries and
  /// interpreter.
  private func resolveFile(
    _ written: String, found: String, folder: String?, withInterpreter: Bool
  ) throws(ProgramNotFound) -> ResolvedProgram? {
    var real = Access.realPath(URL(fileURLWithPath: found)).path(percentEncoded: false)
    if Self.isMacOSOwn(real) {
      guard real.hasPrefix("/usr/bin/"),
        MachO.links(URL(fileURLWithPath: real), library: Self.xcselect)
      else { return nil }
      // One of Apple's xcrun stubs: the developer folder's program is what runs.
      real = try developerProgram(written, stub: real)
    }
    var program = ResolvedProgram(
      name: written, path: real, foundAt: found == real ? nil : found, folder: folder,
      installation: installation(of: real), interpreter: .none, libraries: libraries(of: real),
      inTree: false)
    if withInterpreter, let shebang = Shebang.read(URL(fileURLWithPath: real)) {
      program.interpreter = try interpreter(shebang)
    }
    return program
  }

  /// A shebang's interpreter, resolved as a program is, `env`'s name looked up on the
  /// search path.
  private func interpreter(_ shebang: Shebang) throws(ProgramNotFound)
    -> ResolvedProgram.Interpreter
  {
    if let name = shebang.envName {
      guard let (path, folder) = lookUp(name) else {
        throw ProgramNotFound(
          check: "program-not-found",
          message:
            "its interpreter, \(name), isn't on the search path (\(searchPath.joined(separator: ":")))"
        )
      }
      guard let program = try resolveFile(name, found: path, folder: folder, withInterpreter: false)
      else {
        return .program(
          ResolvedProgram(
            name: name,
            path: Access.realPath(URL(fileURLWithPath: path)).path(percentEncoded: false),
            foundAt: nil, folder: nil, installation: nil, interpreter: .none, libraries: []))
      }
      return .program(program)
    }
    let path = shebang.interpreter
    guard path.hasPrefix("/"), Self.isExecutableFile(path) else {
      throw ProgramNotFound(
        check: "program-not-found",
        message: "its interpreter, \(path), isn't a program that's there")
    }
    guard let program = try resolveFile(path, found: path, folder: nil, withInterpreter: false)
    else {
      return .program(
        ResolvedProgram(
          name: path, path: Access.realPath(URL(fileURLWithPath: path)).path(percentEncoded: false),
          foundAt: nil, folder: nil, installation: nil, interpreter: .none, libraries: []))
    }
    return .program(program)
  }

  /// A bare name on the search path: the first executable file of that name, and the
  /// folder it's in.
  private func lookUp(_ name: String) -> (String, String)? {
    for folder in searchPath where folder.hasPrefix("/") {
      let candidate = (folder.hasSuffix("/") ? folder : folder + "/") + name
      if Self.isExecutableFile(candidate) { return (candidate, folder) }
    }
    return nil
  }

  /// The program an `xcrun` stub hands off to: the one of its name in the developer
  /// folder's `usr/bin/`, or its default toolchain's.
  private func developerProgram(_ written: String, stub: String) throws(ProgramNotFound) -> String {
    let name = (stub as NSString).lastPathComponent
    guard let developerFolder else {
      throw ProgramNotFound(
        check: "needs-command-line-tools",
        message: "\(written) is one of Apple's developer tools, which needs Xcode's Command "
          + "Line Tools, and this Mac has none")
    }
    for folder in ["usr/bin", "Toolchains/XcodeDefault.xctoolchain/usr/bin"] {
      let candidate = "\(developerFolder)/\(folder)/\(name)"
      if Self.isExecutableFile(candidate) {
        return Access.realPath(URL(fileURLWithPath: candidate)).path(percentEncoded: false)
      }
    }
    throw ProgramNotFound(
      check: "needs-command-line-tools",
      message: "\(written) is one of Apple's developer tools, and the developer folder "
        + "(\(developerFolder)) has no \(name)")
  }

  /// The installation a real path is in, where wrappa recognises one.
  package func installation(of real: String) -> String? {
    let parts = real.split(separator: "/").map(String.init)
    for cellar in [["opt", "homebrew", "Cellar"], ["usr", "local", "Cellar"]]
    where parts.count > cellar.count + 2 && Array(parts.prefix(cellar.count)) == cellar {
      return "/" + parts.prefix(cellar.count + 2).joined(separator: "/")
    }
    if parts.count > 2 && parts[0] == "opt" && parts[1] == "local" { return "/opt/local" }
    if parts.count > 3 && parts[0] == "nix" && parts[1] == "store" {
      return "/nix/store/" + parts[2]
    }
    // The folder above a `bin/` an allowed path covers.
    if parts.count >= 3 && parts[parts.count - 2] == "bin" {
      let above = "/" + parts.dropLast(2).joined(separator: "/")
      if access.allows(URL(fileURLWithPath: above)) { return above }
    }
    return nil
  }

  /// The libraries a Mach-O loads that aren't macOS's own, and theirs: `@rpath`,
  /// `@loader_path` and `@executable_path` followed, both slices of a universal binary.
  private func libraries(of program: String) -> [ResolvedProgram.Library] {
    let executableFolder = (program as NSString).deletingLastPathComponent
    var found: [ResolvedProgram.Library] = []
    var seen: Set<String> = [program]
    var queue = [program]
    while let binary = queue.popLast(), seen.count < 2000 {
      let loaderFolder = (binary as NSString).deletingLastPathComponent
      for slice in MachO.slices(of: URL(fileURLWithPath: binary)) {
        let rpaths = slice.rpaths.map {
          Self.substitute($0, loader: loaderFolder, executable: executableFolder)
        }
        for name in slice.libraries {
          var candidates: [String]
          if name.hasPrefix("@rpath/") {
            let rest = name.dropFirst("@rpath/".count)
            candidates = rpaths.map { "\($0)/\(rest)" }
          } else {
            candidates = [Self.substitute(name, loader: loaderFolder, executable: executableFolder)]
          }
          candidates = candidates.filter { !Self.isMacOSOwn($0) }
          guard
            let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) })
          else { continue }
          let real = Access.realPath(URL(fileURLWithPath: path)).path(percentEncoded: false)
          guard !Self.isMacOSOwn(real), seen.insert(real).inserted else { continue }
          found.append(.init(path: real, installation: installation(of: real)))
          queue.append(real)
        }
      }
    }
    return found
  }

  private static func substitute(_ path: String, loader: String, executable: String) -> String {
    if path.hasPrefix("@loader_path") {
      return loader + path.dropFirst("@loader_path".count)
    }
    if path.hasPrefix("@executable_path") {
      return executable + path.dropFirst("@executable_path".count)
    }
    return path
  }

  /// The library every `xcrun` stub links.
  static let xcselect = "/usr/lib/libxcselect.dylib"

  /// Whether a real path is macOS's own, which every step may read and run, and the
  /// shared cache holds: `/System`, `/usr` but `/usr/local`, `/bin` and `/sbin`.
  package static func isMacOSOwn(_ path: String) -> Bool {
    (path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/bin/")
      || path.hasPrefix("/sbin/")) && !path.hasPrefix("/usr/local/")
  }

  static func isExecutableFile(_ path: String) -> Bool {
    var isFolder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
      && !isFolder.boolValue && Darwin.access(path, X_OK) == 0
  }

  /// The developer folder `xcode-select` has chosen: `DEVELOPER_DIR`, its link, or the
  /// Command Line Tools where they're installed.
  package static func activeDeveloperFolder() -> String? {
    if let given = ProcessInfo.processInfo.environment["DEVELOPER_DIR"], !given.isEmpty {
      return given
    }
    if let link = try? FileManager.default.destinationOfSymbolicLink(
      atPath: "/var/db/xcode_select_link")
    {
      return link
    }
    let tools = "/Library/Developer/CommandLineTools"
    return FileManager.default.fileExists(atPath: tools) ? tools : nil
  }

  /// A step's `PATH`: the search path's folders an allowed path covers, and macOS's own,
  /// in its order; macOS's it lacks, at its end; then the folder each program the step
  /// uses was found in, if it isn't on it already (docs/isolation.md § "The search path").
  package func stepSearchPath(programs: [ResolvedProgram]) -> [String] {
    var path: [String] = []
    for folder in searchPath where !path.contains(folder) {
      if Self.macOSFolders.contains(folder)
        || (folder.hasPrefix("/") && access.allows(URL(fileURLWithPath: folder)))
      {
        path.append(folder)
      }
    }
    for folder in Self.macOSFolders where !path.contains(folder) { path.append(folder) }
    for program in programs {
      var folders = [program.folder]
      if case .program(let interpreter) = program.interpreter { folders.append(interpreter.folder) }
      for case let folder? in folders where !path.contains(folder) { path.append(folder) }
    }
    return path
  }
}
