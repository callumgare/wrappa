import Foundation
import WrappaExtensionKit

/// What a program loads and the links on the way to it
/// (docs/isolation.md § "How one is resolved"), and the step's `PATH`
/// (docs/isolation.md § "The search path").
extension ProgramResolver {
  /// The libraries a Mach-O loads that aren't macOS's own, and theirs: both slices of a
  /// universal binary, `@loader_path` and `@executable_path` followed, and `@rpath`
  /// looked up as dyld does, in the library's own rpaths, then in those of what loaded
  /// it, up to the executable's. Each has the links met on the way to it.
  func libraries(of program: String) -> [ResolvedProgram.Library] {
    let executableFolder = (program as NSString).deletingLastPathComponent
    var found: [ResolvedProgram.Library] = []
    var seen: Set<String> = [program]
    // Each as it's loaded (dyld's `@loader_path` is its folder), with its loaders' rpaths.
    var queue: [(loaded: String, inherited: [String])] = [(program, [])]
    var next = 0
    while next < queue.count, seen.count < 2000 {
      let (binary, inherited) = queue[next]
      next += 1
      let loaderFolder = (binary as NSString).deletingLastPathComponent
      for slice in MachO.slices(of: URL(fileURLWithPath: binary)) {
        let rpaths =
          slice.rpaths.map {
            Self.substitute($0, loader: loaderFolder, executable: executableFolder)
          } + inherited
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
          found.append(
            .init(
              path: real, installation: installation(of: real),
              links: Self.linksMet(path).filter { !Self.isMacOSOwn($0) }))
          queue.append((path, rpaths))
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

  /// The symbolic links met resolving a path, a component at a time as the kernel does,
  /// links within links included: each as a path whose folder is real, as a sandbox
  /// profile names one exactly (`/opt/homebrew/opt/pcre2`, for a library loaded from
  /// `/opt/homebrew/opt/pcre2/lib/…`, where `opt/pcre2` leads into the Cellar).
  package static func linksMet(_ path: String) -> [String] {
    var links: [String] = []
    var pending = path.split(separator: "/").map(String.init)
    // The real path so far; empty for `/`.
    var current = ""
    var hops = 0
    while !pending.isEmpty, hops < 64 {
      let part = pending.removeFirst()
      if part == "." { continue }
      if part == ".." {
        current = (current as NSString).deletingLastPathComponent
        if current == "/" { current = "" }
        continue
      }
      let candidate = current + "/" + part
      if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: candidate) {
        hops += 1
        links.append(candidate)
        if target.hasPrefix("/") { current = "" }
        pending = target.split(separator: "/").map(String.init) + pending
      } else {
        current = candidate
      }
    }
    return links
  }

  /// macOS's own links at the top of the disk, which every step may pass through.
  static let macOSLinks: Set<String> = ["/var", "/tmp", "/etc"]

  /// A step's `PATH`: the search path's folders, in its order, that an allowed path
  /// covers, that are macOS's own, or that a program the step uses (or its interpreter)
  /// was found in, so the shell finds the program planning resolved; a developer folder's
  /// just before the folder of the `xcrun` stub it stands in for; then macOS's own it
  /// lacks (docs/isolation.md § "The search path").
  package func stepSearchPath(programs: [ResolvedProgram]) -> [String] {
    var used: [ResolvedProgram] = []
    for program in programs {
      used.append(program)
      if case .program(let interpreter) = program.interpreter { used.append(interpreter) }
    }
    let programFolders = Set(used.compactMap(\.folder))
    var path: [String] = []
    func add(_ folder: String) {
      if !path.contains(folder) { path.append(folder) }
    }
    for folder in searchPath {
      for program in used where program.replacesStubIn == folder {
        if let developer = program.folder { add(developer) }
      }
      if Self.macOSFolders.contains(folder) || programFolders.contains(folder)
        || (folder.hasPrefix("/") && access.allows(URL(fileURLWithPath: folder)))
      {
        add(folder)
      }
    }
    for folder in Self.macOSFolders { add(folder) }
    return path
  }
}
