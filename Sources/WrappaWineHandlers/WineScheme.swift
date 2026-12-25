import Foundation
import WineKit
import WrappaExtensionKit

/// `wine://C:\…`, short form `C:\…`: a Windows path, resolved to the prefix's folder in
/// the tree when planned (docs/modules/wine/drives-and-links.md § "Windows paths").
struct WineScheme: WrappaPathScheme {
  static let name = "wine"

  func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
    -> PathResolution
  {
    guard let resolved = try Self.inTree(path, states: context.states) else { return .notMine }
    // docs/modules/wine/drives-and-links.md § "Windows paths" - a path in the app, so taken only where a
    // path in the app is: never read from as the Mac's, which a plain path would be read
    // as there (docs/extensions/protocol/actions.md § "Resolving"). A drive at a path
    // of the Mac's is the Mac's, and read from as ever.
    if use == .source && !resolved.hasPrefix("/") {
      throw CoreRefusal(
        "wrong-kind",
        "\(path) is a path in the app (\(resolved)), taken only where a path in the app is, "
          + "not where something is read from: copy a file already in the prefix with RUN cp, "
          + "or read one from another stage's prefix with stage://<stage>/\(resolved)")
    }
    return .path(resolved)
  }

  /// A Windows path's place in the tree, from `Contents/`, or nil when it isn't one.
  static func inTree(_ path: String, states: [String: JSONValue]) throws -> String? {
    let written = path.hasPrefix("wine://") ? String(path.dropFirst("wine://".count)) : path
    // docs/modules/wine/drives-and-links.md § "Windows paths" - exactly: one whose `..` leads out of its
    // drive, so out of the prefix or its drive's folder, is refused.
    let read: WindowsPath
    do {
      guard let windows = try WindowsPath.read(written) else { return nil }
      read = windows
    } catch let error as WineError {
      throw Refusal(error.message)
    }
    let letter = read.letter
    let rest = read.relative
    var resolved: String
    if letter == "c" {
      resolved = Self.prefixFolder + "drive_c" + (rest.isEmpty ? "" : "/" + rest)
    } else if let folder = states[WineState.drives]?[letter]?.stringValue
      ?? states[WineState.drives]?[letter.uppercased()]?.stringValue
    {
      let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
      resolved = rest.isEmpty ? base : base + "/" + rest
    } else {
      throw Refusal(
        "\(written) is on \(letter.uppercased()):, which the prefix has no drive for: add it "
          + "with WINE::DRIVE before this line")
    }
    // docs/modules/wine/drives-and-links.md § "Windows paths" - a trailing separator is
    // kept, so a path written as a folder (`C:\Tools\`) is one where it's used.
    if written.hasSuffix("\\") || written.hasSuffix("/"), !resolved.hasSuffix("/") {
      resolved += "/"
    }
    // docs/modules/wine/drives-and-links.md § "Windows paths" - once it's packed, a path into the prefix
    // fails; another letter's folder elsewhere in the app is reached as ever.
    if resolved.hasPrefix(Self.prefixFolder), states[WineState.prefix]?.stringValue == "packed" {
      let place = WineState.packedPlace(states[WineState.packedAt]?.stringValue)
      throw CoreRefusal(
        "prefix-not-created",
        "\(written) is a path in the prefix, which was packed into its disk image by "
          + "\(place): a path into it can't be reached once it's packed")
    }
    return resolved
  }

  /// The prefix's folder in the tree, from `Contents/`.
  static let prefixFolder = "SharedSupport/\(PrefixImage.folderName)/"
}
