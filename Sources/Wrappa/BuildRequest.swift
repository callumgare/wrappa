import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// A build, described: every flag of `wrappa build`, by name. `lint` and `plan` take the
/// same value and read what they need (docs/swift-api.md § "Describing a build").
public struct BuildRequest: Sendable {
  /// The `.wap` file.
  public var file: URL
  /// The file's text, in place of what's on disk, as a code editor has it before it's
  /// saved; nil reads the file. `file` is still its path: a relative `USE` or `REGISTER`
  /// path is read from its folder, and its problems are at its name.
  public var text: String?
  /// The stage to build; `nil` for the default build.
  public var target: String?
  /// The inputs' values, by name.
  public var inputs: [String: InputValue]
  /// What the build may reach outside the app.
  public var access: Access
  /// The caller's id and icon for the app, over the `.wap` file's.
  public var app: AppOverride
  /// How the app is signed: ad hoc by default.
  public var signing: Signing
  /// Where the app goes, and what may be there; without one, the app is left staged.
  public var destination: Destination?
  /// How long a step waits for a store's lock another build or app holds before the
  /// build fails (`--lock-wait`); 30 minutes by default
  /// (docs/wrapp/stores.md § "How a lock is held").
  public var lockWait: Duration = .seconds(30 * 60)
  /// Whether each line a step or started process writes is an `output` event; false
  /// leaves output out of the events (docs/swift-api.md § "Building").
  public var outputEvents = true
  /// Which layers the build uses: `.all` restores and keeps them; `.off` restores none and
  /// keeps none (`--cache`, docs/building/what-builds-keep.md § "Layers").
  public var cache: Cache = .all

  /// What is cached (docs/building/what-builds-keep.md § "Layers" - what is cached is a policy).
  public enum Cache: String, Sendable, Hashable {
    /// Layers are restored where they're kept, and kept where they aren't.
    case all
    /// No layer is restored or kept: every step runs.
    case off
  }

  /// A length of time as `--lock-wait` takes it, in Docker's format (`30s`, `1h30m`), or
  /// nil for text that isn't one (docs/wrapp/types.md § "Text with a meaning").
  public static func duration(_ text: String) -> Duration? {
    DurationText.seconds(text).map { .milliseconds(Int64(($0 * 1000).rounded())) }
  }

  /// A build of a `.wap` file, every other setting its default.
  public init(file: URL) {
    self.file = file
    target = nil
    inputs = [:]
    access = Access()
    app = AppOverride()
    signing = .adHoc
    destination = nil
  }

  /// An input's value (docs/wrapp/instructions/input.md).
  public enum InputValue: Sendable, Hashable, ExpressibleByStringLiteral {
    /// Text, read by the input's kind exactly as `--input` reads it: a relative
    /// `host-relative-path` is from the process's current directory.
    case text(String)
    /// A JSON value, as it is.
    case value(JSONValue)
    /// An absolute file URL, for an input of kind `host-relative-path`.
    case hostRelativePath(URL)
    /// A URL, for an input of kind `url`.
    case url(URL)

    /// Text, as a string literal gives it.
    public init(stringLiteral value: String) { self = .text(value) }
  }

  /// Paths outside the app the build may read, and URLs it may request
  /// (docs/isolation.md § "Allowed paths", § "Allowed requests").
  public struct Access: Sendable, Hashable {
    /// Paths outside the app the build may read: `--allow-path`.
    public var paths: [URL]
    /// Any path, with a warning: `--allow-path=*`.
    public var anyPath: Bool
    /// URLs the build may request, each a URL or a pattern: `--allow-net-req`.
    public var requests: [String]

    /// What the build may reach, nothing by default.
    public init(paths: [URL] = [], anyPath: Bool = false, requests: [String] = []) {
      self.paths = paths
      self.anyPath = anyPath
      self.requests = requests
    }
  }

  /// The caller's own id and icon for the app, which win over the `.wap` file's
  /// (docs/wrapp/instructions/app.md § "APP").
  public struct AppOverride: Sendable, Hashable {
    /// The app's bundle id, over the `.wap` file's.
    public var id: String?
    /// An `.icns` anywhere on the Mac, allowed by being given.
    public var icon: URL?

    /// The caller's id and icon, neither given by default.
    public init(id: String? = nil, icon: URL? = nil) {
      self.id = id
      self.icon = icon
    }
  }

  /// How the app is signed (docs/cli/build.md § "Signing").
  public enum Signing: Sendable, Hashable {
    /// Ad hoc, with `/usr/bin/codesign`: the app runs on the Mac that built it.
    case adHoc
    /// With an identity from the keychain, and the hardened runtime.
    case identity(String)
  }

  /// Where the app goes.
  public struct Destination: Sendable, Hashable {
    /// Where the app is put: its `.app` folder's path.
    public var url: URL
    /// What may already be there and be replaced.
    public var replacing: Replacing

    /// A destination, replacing an app with the same bundle id by default.
    public init(_ url: URL, replacing: Replacing = .sameBundleID) {
      self.url = url
      self.replacing = replacing
    }

    /// What may be replaced there (docs/swift-api.md § "Installing").
    public enum Replacing: Sendable, Hashable {
      /// An app with the same bundle id: `wrappa build --out`'s rule.
      case sameBundleID
      /// Anything: `--force`.
      case anything
      /// Nothing.
      case never
    }
  }
}

// docs/swift-api.md § "Describing a build" - `BuildRequest` is `Codable`, in the JSON form
// given there: wrappa's own kebab-case names, a URL as its text, `lockWait` in seconds.
extension BuildRequest: Codable {
  enum CodingKeys: String, CodingKey {
    case file, text, target, inputs, access, app, signing, destination, cache
    case lockWait = "lock-wait"
    case outputEvents = "output-events"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(file: try container.decode(URL.self, forKey: .file))
    text = try container.decodeIfPresent(String.self, forKey: .text)
    target = try container.decodeIfPresent(String.self, forKey: .target)
    inputs = try container.decodeIfPresent([String: InputValue].self, forKey: .inputs) ?? [:]
    access = try container.decodeIfPresent(Access.self, forKey: .access) ?? Access()
    app = try container.decodeIfPresent(AppOverride.self, forKey: .app) ?? AppOverride()
    signing = try container.decodeIfPresent(Signing.self, forKey: .signing) ?? .adHoc
    destination = try container.decodeIfPresent(Destination.self, forKey: .destination)
    if let seconds = try container.decodeIfPresent(Double.self, forKey: .lockWait) {
      lockWait = .milliseconds(Int64((seconds * 1000).rounded()))
    }
    outputEvents = try container.decodeIfPresent(Bool.self, forKey: .outputEvents) ?? true
    cache = try container.decodeIfPresent(Cache.self, forKey: .cache) ?? .all
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(file, forKey: .file)
    try container.encodeIfPresent(text, forKey: .text)
    try container.encode(target, forKey: .target)
    try container.encode(inputs, forKey: .inputs)
    try container.encode(access, forKey: .access)
    try container.encode(app, forKey: .app)
    try container.encode(signing, forKey: .signing)
    try container.encode(destination, forKey: .destination)
    let (seconds, attoseconds) = lockWait.components
    try container.encode(Double(seconds) + Double(attoseconds) / 1e18, forKey: .lockWait)
    try container.encode(outputEvents, forKey: .outputEvents)
    try container.encode(cache, forKey: .cache)
  }
}

extension BuildRequest.Cache: Codable {}

/// `{"text": "…"}`, `{"value": <JSON>}`, `{"host-relative-path": "<file URL>"}` or
/// `{"url": "<URL>"}`.
extension BuildRequest.InputValue: Codable {
  enum CodingKeys: String, CodingKey {
    case text, value, url
    case hostRelativePath = "host-relative-path"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    if let text = try container.decodeIfPresent(String.self, forKey: .text) {
      self = .text(text)
    } else if container.contains(.value) {
      self = .value(try container.decode(JSONValue.self, forKey: .value))
    } else if let path = try container.decodeIfPresent(URL.self, forKey: .hostRelativePath) {
      self = .hostRelativePath(path)
    } else if let url = try container.decodeIfPresent(URL.self, forKey: .url) {
      self = .url(url)
    } else {
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath,
          debugDescription: "an input's value is text, value, host-relative-path or url"))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .text(let text): try container.encode(text, forKey: .text)
    case .value(let value): try container.encode(value, forKey: .value)
    case .hostRelativePath(let url): try container.encode(url, forKey: .hostRelativePath)
    case .url(let url): try container.encode(url, forKey: .url)
    }
  }
}

/// `{"paths": […], "any-path": false, "requests": […]}`.
extension BuildRequest.Access: Codable {
  enum CodingKeys: String, CodingKey {
    case paths, requests
    case anyPath = "any-path"
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      paths: try container.decodeIfPresent([URL].self, forKey: .paths) ?? [],
      anyPath: try container.decodeIfPresent(Bool.self, forKey: .anyPath) ?? false,
      requests: try container.decodeIfPresent([String].self, forKey: .requests) ?? [])
  }
}

/// `{"id": "…", "icon": "<file URL>"}`, either null.
extension BuildRequest.AppOverride: Codable {}

/// `"ad-hoc"`, or `{"identity": "…"}`.
extension BuildRequest.Signing: Codable {
  enum CodingKeys: String, CodingKey {
    case identity
  }

  public init(from decoder: any Decoder) throws {
    if let text = try? decoder.singleValueContainer().decode(String.self) {
      guard text == "ad-hoc" else {
        throw DecodingError.dataCorrupted(
          .init(
            codingPath: decoder.codingPath, debugDescription: "signing is ad-hoc or an identity"))
      }
      self = .adHoc
      return
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self = .identity(try container.decode(String.self, forKey: .identity))
  }

  public func encode(to encoder: any Encoder) throws {
    switch self {
    case .adHoc:
      var container = encoder.singleValueContainer()
      try container.encode("ad-hoc")
    case .identity(let identity):
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(identity, forKey: .identity)
    }
  }
}

/// `{"url": "<file URL>", "replacing": "same-bundle-id" | "anything" | "never"}`.
extension BuildRequest.Destination: Codable {
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      try container.decode(URL.self, forKey: .url),
      replacing: try container.decodeIfPresent(Replacing.self, forKey: .replacing)
        ?? .sameBundleID)
  }
}

extension BuildRequest.Destination.Replacing: Codable {
  public init(from decoder: any Decoder) throws {
    let text = try decoder.singleValueContainer().decode(String.self)
    switch text {
    case "same-bundle-id": self = .sameBundleID
    case "anything": self = .anything
    case "never": self = .never
    default:
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath,
          debugDescription: "replacing is same-bundle-id, anything or never, not \(text)"))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .sameBundleID: try container.encode("same-bundle-id")
    case .anything: try container.encode("anything")
    case .never: try container.encode("never")
    }
  }
}
