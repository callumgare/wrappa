import CoreServices
import Foundation
@_spi(Testing) import WineKit
import WrappaExtensionKit

/// The module's tools, `shadows` and `audit`, run outside any build; adapters over
/// `WineKit` (docs/modules/wine.md § "Tools").
enum WineTools {
  /// The home folder whose stores and caches are read: the process's own `HOME`, so a
  /// test's stays its own; one missing or relative is refused.
  static func home() throws(WineError) -> URL {
    try WineTree.home(ProcessInfo.processInfo.environment)
  }

  static func prefix(_ app: String) throws -> WineAppPrefix {
    do {
      return try WineAppPrefix(
        app: URL(fileURLWithPath: app, isDirectory: true).standardizedFileURL, home: home())
    } catch let error as WineError {
      throw Refusal(error.message)
    }
  }

  /// The images' hashes of the app given and every other copy Launch Services knows by
  /// its bundle id.
  static func images(_ prefix: WineAppPrefix) -> Set<String> {
    var hashes: Set<String> = []
    if let record = prefix.record { hashes.insert(record.image.sha256) }
    let copies =
      LSCopyApplicationURLsForBundleIdentifier(prefix.appID as CFString, nil)?
      .takeRetainedValue() as? [URL] ?? []
    for copy in copies {
      let record = copy.appending(path: "Contents/SharedSupport/\(PrefixRecord.fileName)")
      if let read = try? PrefixRecord.read(from: record) { hashes.insert(read.image.sha256) }
    }
    return hashes
  }

  /// Disk images through `hdiutil`, or a test's stand-in, read from the process's own
  /// environment: docs/implementation-notes.md § "Testing core modules"
  static func imaging() -> any DiskImaging {
    #if DEBUG
      if ProcessInfo.processInfo.environment["WRAPPA_TEST_WINE_IMAGES"] == "folder" {
        return FolderImaging()
      }
    #endif
    return HDIUtilImaging()
  }

  static func json<T: Encodable>(_ value: T) throws -> JSONValue {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try JSONDecoder().decode(JSONValue.self, from: encoder.encode(value))
  }
}

/// `shadows <app> [--remove=<hash>]`: the app's shadows, each with its image's hash, its
/// size, whether that image is in an app here, and whether it's attached; `--remove`
/// removes one first (docs/modules/wine.md § "Tools" - exactly).
struct ShadowsTool: WrappaTool {
  static let name = "shadows"

  @Argument(name: "app") var app: String
  @Option(name: "remove") var remove: String?

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let prefix = try WineTools.prefix(app)
    if let remove {
      do {
        try WineShadows.remove(remove, from: prefix, imaging: WineTools.imaging())
      } catch let error as WineError {
        throw Refusal(error.message)
      }
    }
    return try WineTools.json(WineShadows.list(prefix, images: WineTools.images(prefix)))
  }
}

/// `audit <app>`: what the app's shadow changes from its image, files and registry values
/// (docs/modules/wine.md § "Tools" - exactly).
struct AuditTool: WrappaTool {
  static let name = "audit"

  @Argument(name: "app") var app: String

  init() {}

  func run(_ tool: ToolContext) async throws -> JSONValue {
    let prefix = try WineTools.prefix(app)
    do {
      return try WineTools.json(
        WineAudit.run(prefix, imaging: WineTools.imaging(), temp: tool.temp))
    } catch let error as WineError {
      throw Refusal(error.message)
    }
  }
}
