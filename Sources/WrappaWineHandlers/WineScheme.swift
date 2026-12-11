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
    let written = path.hasPrefix("wine://") ? String(path.dropFirst("wine://".count)) : path
    let characters = Array(written)
    guard characters.count >= 3, characters[0].isASCII, characters[0].isLetter,
      characters[1] == ":", characters[2] == "\\" || characters[2] == "/"
    else { return .notMine }
    let letter = characters[0].lowercased()
    let rest = String(characters.dropFirst(3)).replacingOccurrences(of: "\\", with: "/")
    let state = context.states[WineState.prefix]?.stringValue ?? "none"
    if state == "packed" {
      let packedAt = context.states[WineState.packedAt]?.stringValue ?? "an earlier line"
      let place =
        packedAt == "the build's end" ? "the build's end" : "WINE::PREFIX --pack at \(packedAt)"
      throw CoreRefusal(
        "prefix-not-created",
        "\(written) is a path in the prefix, which was packed into its disk image by \(place): "
          + "a path into it can't be reached once it's packed")
    }
    if letter == "c" {
      return .path("SharedSupport/\(PrefixImage.folderName)/drive_c/" + rest)
    }
    if let folder = context.states[WineState.drives]?[letter]?.stringValue
      ?? context.states[WineState.drives]?[letter.uppercased()]?.stringValue
    {
      return .path(folder.hasSuffix("/") ? folder + rest : folder + "/" + rest)
    }
    throw Refusal(
      "\(written) is on \(letter.uppercased()):, which the prefix has no drive for: add it "
        + "with WINE::DRIVE before this line")
  }

}
