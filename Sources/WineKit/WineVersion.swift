import Foundation

/// What a version of Wine has, by name, so nothing guesses it from the version number
/// (docs/modules/wine.md § "Versions and their features").
public enum WineFeature: String, CaseIterable, Codable, Sendable, Comparable {
  case msync
  case pluginHook = "plugin-hook"
  case appEmbedded = "app-embedded"
  case viewLayer = "view-layer"
  case hostEventTime = "host-event-time"
  case activationPolicy = "activation-policy"
  case colorDepth = "color-depth"
  case gdiScaledCentred = "gdi-scaled-centred"
  case cocoaStartWait = "cocoa-start-wait"
  case rosettaFsAddr32 = "rosetta-fs-addr32"
  case rosettaSofticeProbes = "rosetta-softice-probes"

  /// Features sort by name, so a list of them is written the same way each time.
  public static func < (one: WineFeature, other: WineFeature) -> Bool {
    one.rawValue < other.rawValue
  }
}

/// A version of Wine the module offers: a `wine-mac-builds` build, by its id
/// (`macfixes-11.23-build4`), its archive's URL and SHA-256, whether it's a preview, and
/// what it has (docs/modules/wine.md § "Versions and their features").
public struct WineVersion: Codable, Sendable, Equatable, Hashable {
  /// The build's id, `macfixes-11.23-build4`.
  public var id: String
  /// Where its archive is downloaded from; nil for a version given without one.
  public var url: URL?
  /// The archive's SHA-256, lower-case hex.
  public var sha256: String?
  /// Whether it's a preview, not yet offered by default.
  public var preview: Bool
  /// What it has.
  public var has: Set<WineFeature>

  /// A version from its parts.
  public init(
    id: String, url: URL? = nil, sha256: String? = nil, preview: Bool = false,
    has: Set<WineFeature> = []
  ) {
    self.id = id
    self.url = url
    self.sha256 = sha256
    self.preview = preview
    self.has = has
  }

  private enum CodingKeys: String, CodingKey { case id, url, sha256, preview, has }

  /// Reads it from its JSON form, `preview` and `has` optional.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(String.self, forKey: .id)
    url = try container.decodeIfPresent(URL.self, forKey: .url)
    sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
    preview = try container.decodeIfPresent(Bool.self, forKey: .preview) ?? false
    has = Set(try container.decodeIfPresent([WineFeature].self, forKey: .has) ?? [])
  }

  /// Writes its JSON form, `preview` only when true.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encodeIfPresent(url, forKey: .url)
    try container.encodeIfPresent(sha256, forKey: .sha256)
    if preview { try container.encode(preview, forKey: .preview) }
    try container.encode(has.sorted(), forKey: .has)
  }

  /// The major version a build id names: `11` for `macfixes-11.23-build4`, the first
  /// number after the flavour.
  public static func major(of id: String) -> Int? {
    for part in id.split(separator: "-") {
      let digits = part.prefix { $0.isNumber }
      if !digits.isEmpty, part.dropFirst(digits.count).first.map({ $0 == "." }) ?? true {
        return Int(digits)
      }
    }
    return nil
  }

  /// The version's major version.
  public var major: Int? { Self.major(of: id) }

  /// Whether the version has a feature.
  public func has(_ feature: WineFeature) -> Bool { has.contains(feature) }

  /// Fails, naming the feature, when a step needs one the version lacks
  /// (docs/modules/wine.md § "Versions and their features" - a step that needs a feature
  /// the version lacks fails the plan, naming it).
  public func require(_ feature: WineFeature, for what: String) throws {
    guard !has(feature) else { return }
    throw WineError(
      "\(what) needs the Wine feature \(feature.rawValue), which \(id) doesn't have")
  }

  /// Whether a prefix packed with another version may be unpacked with this one: only
  /// the same major version (docs/modules/wine.md § "Versions and their features").
  public func checkUnpacking(packedWith other: String) throws {
    guard let mine = major, let theirs = Self.major(of: other), mine == theirs else {
      throw WineError(
        "the prefix was packed with Wine \(other), and the Wine laid in is \(id): WINE::PREFIX --unpack takes only a prefix of the same major version, so crossing major versions builds the app afresh"
      )
    }
  }
}
