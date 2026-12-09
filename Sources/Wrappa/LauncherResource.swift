import Foundation
import WrappaLauncherRevision

/// Why the launcher every app carries couldn't be used.
enum LauncherResourceError: Error, Equatable, CustomStringConvertible {
  /// No resource bundle holding the launcher was found in any of these folders.
  case notFound(searched: [URL])
  /// The launcher didn't report its revision.
  case unreadableRevision(binary: URL, status: Int32)

  var description: String {
    switch self {
    case .notFound(let searched):
      let folders = searched.map { $0.path(percentEncoded: false) }.joined(separator: ", ")
      return
        "can't find wrappa's launcher: \(LauncherResource.bundleName) isn't in any of \(folders)"
    case .unreadableRevision(let binary, let status):
      return
        "wrappa's launcher at \(binary.path(percentEncoded: false)) didn't report its revision (it exited \(status))"
    }
  }
}

/// The launcher every app carries, compiled and shipped as a resource of the `Wrappa`
/// product.
///
/// See docs/implementation-notes.md § "The package's layers" - the launcher ships
/// compiled, and wrappa finds the resource bundle itself rather than through
/// `Bundle.module`, which looks only beside the main executable and calls `fatalError`
/// when it's missing.
enum LauncherResource {
  /// The resource bundle SwiftPM makes for this target: `<package>_<target>.bundle`.
  static let bundleName = "wrappa_Wrappa.bundle"

  /// The launcher's name in the resource bundle.
  static let binaryName = "wrappa-launcher"

  /// The revision the library expects its launcher to report.
  static var expectedRevision: String { LauncherRevision.value }

  /// Finds the launcher binary: in the resource bundle beside the binary this code is
  /// in, then beside the main executable, then in the main bundle's resources, then in
  /// `override`, a folder the caller says holds the resource bundle.
  static func locate(override: URL? = nil) throws -> URL {
    let searched = foldersToSearch(override: override)
    for folder in searched {
      for binary in binaries(inBundleIn: folder)
      where FileManager.default.isExecutableFile(atPath: binary.path(percentEncoded: false)) {
        return binary
      }
    }
    throw LauncherResourceError.notFound(searched: searched)
  }

  /// The folders `locate(override:)` looks in for the resource bundle, in order, without
  /// repeats.
  static func foldersToSearch(override: URL?) -> [URL] {
    var folders: [URL] = []
    if let image = folderOfThisImage() {
      folders.append(image)
    }
    if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
      folders.append(executable.deletingLastPathComponent())
    }
    if let resources = Bundle.main.resourceURL {
      folders.append(resources)
    }
    if let override {
      folders.append(override)
    }
    var seen: Set<String> = []
    return folders.filter {
      seen.insert($0.standardizedFileURL.path(percentEncoded: false)).inserted
    }
  }

  /// Where the launcher may be in the resource bundle in `folder`: SwiftPM's native build
  /// system makes a flat bundle, Swift Build a macOS one, with `Contents/Resources/`.
  static func binaries(inBundleIn folder: URL) -> [URL] {
    let bundle = folder.appending(path: bundleName, directoryHint: .isDirectory)
    return [
      bundle.appending(path: "Contents/Resources/\(binaryName)", directoryHint: .notDirectory),
      bundle.appending(path: binaryName, directoryHint: .notDirectory),
    ]
  }

  /// The resource bundle's folder of resources, the launcher's folder: what else ships
  /// with it (the generic app icon) is beside it.
  static func resourcesFolder(override: URL? = nil) throws -> URL {
    try locate(override: override).deletingLastPathComponent()
  }

  /// The launcher's revision, as it reports it for `--revision`.
  static func revision(of binary: URL) throws -> String {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-launcher-revision-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // A file rather than a pipe, so a full pipe can never block the launcher.
    let output = folder.appending(path: "revision")
    FileManager.default.createFile(atPath: output.path(percentEncoded: false), contents: nil)
    let process = Process()
    process.executableURL = binary
    process.arguments = ["--revision"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = try FileHandle(forWritingTo: output)
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    let revision = String(decoding: try Data(contentsOf: output), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0, !revision.isEmpty else {
      throw LauncherResourceError.unreadableRevision(
        binary: binary, status: process.terminationStatus)
    }
    return revision
  }

  /// The folder of the binary this code was linked into: the library's own, or the
  /// executable it's statically linked into.
  private static func folderOfThisImage() -> URL? {
    var info = Dl_info()
    guard dladdr(#dsohandle, &info) != 0, let path = info.dli_fname else { return nil }
    return URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
      .deletingLastPathComponent()
  }
}
