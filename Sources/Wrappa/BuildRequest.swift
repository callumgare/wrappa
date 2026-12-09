import Foundation
import WrappaCoreInstructions
import WrappaExtensionKit

/// A build, described: every flag of `wrappa build`, by name. `lint` and `plan` take the
/// same value and read what they need (docs/swift-api.md § "Describing a build").
public struct BuildRequest: Sendable {
  /// The Wrappfile.
  public var wrappfile: URL
  /// The stage to build; `nil` for the default build.
  public var target: String?
  /// The inputs' values, by name.
  public var inputs: [String: InputValue]
  /// What the build may reach outside the app.
  public var access: Access
  /// The caller's id and icon for the app, over the Wrappfile's.
  public var app: AppOverride
  public var signing: Signing
  /// Where the app goes, and what may be there; without one, the app is left staged.
  public var destination: Destination?
  /// How long a step waits for a store's lock another build or app holds before the
  /// build fails (`--lock-wait`); 30 minutes by default
  /// (docs/wrappfile/stores.md § "Stores").
  public var lockWait: Duration = .seconds(30 * 60)
  /// Whether each line a step or started process writes is an `output` event; false
  /// leaves output out of the events (docs/swift-api.md § "Building").
  public var outputEvents = true
  /// Which layers the build uses: `.all` restores and keeps them; `.off` restores none and
  /// keeps none (`--cache`, docs/building/layers.md § "Build layers").
  public var cache: Cache = .all

  /// What is cached (docs/building/layers.md § "Build layers" - what is cached is a policy).
  public enum Cache: String, Sendable, Hashable {
    case all, off
  }

  /// A length of time as `--lock-wait` takes it, in Docker's format (`30s`, `1h30m`), or
  /// nil for text that isn't one (docs/wrappfile/types.md § "Text with a meaning").
  public static func duration(_ text: String) -> Duration? {
    DurationText.seconds(text).map { .milliseconds(Int64(($0 * 1000).rounded())) }
  }

  public init(wrappfile: URL) {
    self.wrappfile = wrappfile
    target = nil
    inputs = [:]
    access = Access()
    app = AppOverride()
    signing = .adHoc
    destination = nil
  }

  /// An input's value (docs/wrappfile/input.md).
  public enum InputValue: Sendable, Hashable, ExpressibleByStringLiteral {
    case text(String)
    case value(JSONValue)
    case hostRelativePath(URL)
    case url(URL)

    public init(stringLiteral value: String) { self = .text(value) }
  }

  /// Paths outside the app the build may read, and URLs it may request
  /// (docs/isolation.md § "Allowed paths", § "Allowed requests").
  public struct Access: Sendable, Hashable {
    public var paths: [URL]
    /// Any path, with a warning: `--allow-path=*`.
    public var anyPath: Bool
    public var requests: [String]

    public init(paths: [URL] = [], anyPath: Bool = false, requests: [String] = []) {
      self.paths = paths
      self.anyPath = anyPath
      self.requests = requests
    }
  }

  /// The caller's own id and icon for the app, which win over the Wrappfile's
  /// (docs/wrappfile/instructions.md § "APP").
  public struct AppOverride: Sendable, Hashable {
    public var id: String?
    /// An `.icns` anywhere on the Mac, allowed by being given.
    public var icon: URL?

    public init(id: String? = nil, icon: URL? = nil) {
      self.id = id
      self.icon = icon
    }
  }

  /// How the app is signed (docs/cli.md § "Signing").
  public enum Signing: Sendable, Hashable {
    /// Ad hoc, with `/usr/bin/codesign`: the app runs on the Mac that built it.
    case adHoc
    /// With an identity from the keychain, and the hardened runtime.
    case identity(String)
  }

  /// Where the app goes.
  public struct Destination: Sendable, Hashable {
    public var url: URL
    public var replacing: Replacing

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

/// A built app.
public struct BuiltApp: Sendable {
  /// Where it is: its destination, or its staging folder when it had none.
  public var url: URL
  public var plan: Plan
}
