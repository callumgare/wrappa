import Foundation
import WineKit
import WrappaExtensionKit

/// `wine://C:\…`, short form `C:\…`: a Windows path, resolved to the prefix's folder in
/// the tree when planned (docs/modules/wine.md § "Windows paths").
struct WineScheme: WrappaPathScheme {
  static let name = "wine"

  func resolve(_ path: String, use: PathUse, context: RequestContext) async throws
    -> PathResolution
  {
    guard let resolved = try Self.inTree(path, states: context.states) else { return .notMine }
    return .path(resolved)
  }

  /// A Windows path's place in the tree, from `Contents/`, or nil when it isn't one.
  static func inTree(_ path: String, states: [String: JSONValue]) throws -> String? {
    let written = path.hasPrefix("wine://") ? String(path.dropFirst("wine://".count)) : path
    let characters = Array(written)
    guard characters.count >= 3, characters[0].isASCII, characters[0].isLetter,
      characters[1] == ":", characters[2] == "\\" || characters[2] == "/"
    else { return nil }
    let letter = characters[0].lowercased()
    let rest = String(characters.dropFirst(3)).replacingOccurrences(of: "\\", with: "/")
    let resolved: String
    if letter == "c" {
      resolved = Self.prefixFolder + "drive_c/" + rest
    } else if let folder = states[WineState.drives]?[letter]?.stringValue
      ?? states[WineState.drives]?[letter.uppercased()]?.stringValue
    {
      resolved = folder.hasSuffix("/") ? folder + rest : folder + "/" + rest
    } else {
      throw Refusal(
        "\(written) is on \(letter.uppercased()):, which the prefix has no drive for: add it "
          + "with WINE::DRIVE before this line")
    }
    // docs/modules/wine.md § "Windows paths" - once it's packed, a path into the prefix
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
