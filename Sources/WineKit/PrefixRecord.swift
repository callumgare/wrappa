import CryptoKit
import Foundation

/// The prefix's record beside its image, `SharedSupport/wine-prefix.json`: the library's
/// format, Wine's version and features, the image's hash, and the drives at a path of the
/// Mac's (docs/modules/wine/prefix.md § "Packing").
public struct PrefixRecord: Codable, Sendable, Equatable {
  /// The format this library writes and reads.
  public static let currentFormat = 1
  /// The record's name beside the image.
  public static let fileName = "wine-prefix.json"

  /// The version of Wine the prefix was made with, and what it has.
  public struct Wine: Codable, Sendable, Equatable {
    /// The version's build id.
    public var version: String
    /// Its features, by name, sorted.
    public var has: [String]

    /// The version and its features, which are sorted.
    public init(version: String, has: [String]) {
      self.version = version
      self.has = has.sorted()
    }
  }

  /// The prefix's image.
  public struct Image: Codable, Sendable, Equatable {
    /// The SHA-256 of the image's bytes, lower-case hex.
    public var sha256: String
  }

  /// A drive at a path of the Mac's, made each time Wine's session opens
  /// (docs/modules/wine/drives-and-links.md § "Drives").
  public struct Drive: Codable, Sendable, Equatable {
    /// The drive's letter, lower-case.
    public var letter: String
    /// The Mac's path the drive is.
    public var path: String
    /// Whether Wine sees it as a CD-ROM.
    public var cdrom: Bool
    /// Its volume label, if it's given one.
    public var label: String?
    /// Its serial number, if it's given one.
    public var serial: String?

    /// A drive from its parts, its letter lower-cased.
    public init(
      letter: String, path: String, cdrom: Bool, label: String? = nil, serial: String? = nil
    ) {
      self.letter = letter.lowercased()
      self.path = path
      self.cdrom = cdrom
      self.label = label
      self.serial = serial
    }
  }

  /// The library's format: ``currentFormat``, once read.
  public var format: Int
  /// The version of Wine the prefix was made with.
  public var wine: Wine
  /// The prefix's image.
  public var image: Image
  /// The drives at a path of the Mac's.
  public var drives: [Drive]
  /// The format the record was written in, when it was older and was migrated as it was
  /// read; nil otherwise. Its prefix is migrated once it's attached or unpacked
  /// (``PrefixMigration/migrate(prefix:from:migrations:)``). Never written.
  public var migratedFrom: Int?

  private enum CodingKeys: String, CodingKey {
    case format, wine, image, drives
  }

  /// A record of the current format for an image whose hash is known.
  public init(wine: Wine, imageSHA256: String, drives: [Drive] = []) {
    format = Self.currentFormat
    self.wine = wine
    image = Image(sha256: imageSHA256)
    self.drives = drives
  }

  /// The record for an image on disk, its hash read from its bytes.
  public init(version: WineVersion, image: URL, drives: [Drive] = []) throws {
    self.init(
      wine: Wine(version: version.id, has: version.has.map(\.rawValue)),
      imageSHA256: try Self.sha256(of: image), drives: drives)
  }

  /// The shadow's name, from the image's hash (docs/modules/wine/prefix.md § "Shadows").
  public var shadowName: String { "\(image.sha256).shadow" }

  /// The record's features the library knows, by name.
  public var features: Set<WineFeature> { Set(wine.has.compactMap(WineFeature.init(rawValue:))) }

  /// The record as JSON, its keys sorted.
  public var data: Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    // Every field is a string, number, boolean or array of them: encoding can't fail.
    return (try? encoder.encode(self)) ?? Data()
  }

  /// Writes the record.
  public func write(to url: URL) throws {
    try (data + Data("\n".utf8)).write(to: url, options: .atomic)
  }

  /// Reads a record: one of an older format migrated by `migrations`, and one of a format
  /// it can't migrate refused, naming both formats; one that isn't JSON or lacks a field
  /// refused, naming the file.
  public static func read(
    from url: URL, migrations: [PrefixMigration] = PrefixRecord.migrations
  ) throws -> PrefixRecord {
    let name = url.lastPathComponent
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      throw WineError("\(name) couldn't be read: \(error.localizedDescription)")
    }
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw WineError("\(name) isn't the prefix's record: it isn't a JSON object")
    }
    guard let format = object["format"] as? Int else {
      throw WineError(
        "\(name) has no format, and this WineKit reads format \(currentFormat)")
    }
    let migrated = try migrated(object, format: format, name: name, migrations: migrations)
    do {
      var record = try JSONDecoder().decode(PrefixRecord.self, from: migrated ?? data)
      if migrated != nil { record.migratedFrom = format }
      return record
    } catch {
      throw WineError("\(name) isn't the prefix's record: \(describe(error))")
    }
  }

  /// A decoding failure, briefly.
  static func describe(_ error: any Error) -> String {
    switch error as? DecodingError {
    case .keyNotFound(let key, let context)?:
      let path = (context.codingPath + [key]).map(\.stringValue).joined(separator: ".")
      return "it has no \(path)"
    case .typeMismatch(_, let context)?, .valueNotFound(_, let context)?:
      return "its \(context.codingPath.map(\.stringValue).joined(separator: ".")) is the wrong kind"
    default:
      return "\(error)"
    }
  }

  /// The SHA-256 of a file's bytes, lower-case hex, read a piece at a time.
  public static func sha256(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
