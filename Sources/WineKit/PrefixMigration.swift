import Foundation

/// One step of migrating a prefix of an older format to the next: what changes in its
/// record, and what changes in the prefix itself.
///
/// A record of an older format is migrated as it's read, in memory, step by step to the
/// format this library reads; the prefix itself, once it's attached (in its shadow) or
/// unpacked, by the same steps' ``prefix``, once for each prefix. Format 1 is the first, so
/// ``PrefixRecord/migrations`` has no step yet: a record of any format but 1 is refused,
/// naming both.
///
/// docs/modules/wine.md § "Packing" - unless the library can migrate it
public struct PrefixMigration: Sendable {
  /// The format it migrates from, to the one after it.
  public var from: Int
  /// Changes the record's JSON object, read from `from`'s format, into the next's; its
  /// `format` is set after.
  public var record: @Sendable (inout [String: Any]) throws -> Void
  /// Changes the prefix's folder, attached or unpacked, from `from`'s format to the next's.
  public var prefix: @Sendable (URL) throws -> Void

  /// A step from format `from` to the next, changing the record and the prefix.
  public init(
    from: Int, record: @escaping @Sendable (inout [String: Any]) throws -> Void,
    prefix: @escaping @Sendable (URL) throws -> Void
  ) {
    self.from = from
    self.record = record
    self.prefix = prefix
  }

  /// The file in a migrated prefix that says which format its folder has reached, so a
  /// prefix attached with its shadow is migrated once, not at every launch.
  public static let markerName = ".wine-prefix-format"

  /// The steps from `format` to the format this library reads, in order; nil when any is
  /// missing, or `format` is newer.
  static func steps(from format: Int, in migrations: [PrefixMigration]) -> [PrefixMigration]? {
    guard format <= PrefixRecord.currentFormat else { return nil }
    var steps: [PrefixMigration] = []
    for step in format..<PrefixRecord.currentFormat {
      guard let found = migrations.first(where: { $0.from == step }) else { return nil }
      steps.append(found)
    }
    return steps
  }

  /// Migrates a prefix's folder from `format` (its record's, as packed) to the format this
  /// library reads, by `migrations`' prefix steps, starting from the format its marker says
  /// it has reached, if it has one; then writes the marker. Does nothing for a prefix of
  /// the current format, or one migrated already. Whether it migrated it.
  @discardableResult
  public static func migrate(
    prefix: URL, from format: Int, migrations: [PrefixMigration] = PrefixRecord.migrations
  ) throws -> Bool {
    let marker = prefix.appending(path: markerName)
    let reached =
      (try? String(contentsOf: marker, encoding: .utf8))
      .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? format
    guard reached < PrefixRecord.currentFormat else { return false }
    guard let steps = steps(from: reached, in: migrations) else {
      throw PrefixRecord.unreadable(PrefixRecord.fileName, format: reached)
    }
    for step in steps { try step.prefix(prefix) }
    try Data("\(PrefixRecord.currentFormat)\n".utf8).write(to: marker, options: .atomic)
    return true
  }
}

extension PrefixRecord {
  /// The steps this library migrates an older format's prefix by: none, as format 1 is the
  /// first.
  public static let migrations: [PrefixMigration] = []

  /// A record of a format this library can't read.
  static func unreadable(_ name: String, format: Int) -> WineError {
    WineError("\(name) is format \(format), and this WineKit reads format \(currentFormat)")
  }

  /// The record's JSON object migrated from its format to the current one; nil when it's
  /// the current one already.
  static func migrated(
    _ object: [String: Any], format: Int, name: String, migrations: [PrefixMigration]
  ) throws -> Data? {
    guard format != currentFormat else { return nil }
    guard let steps = PrefixMigration.steps(from: format, in: migrations) else {
      throw unreadable(name, format: format)
    }
    var migrated = object
    for step in steps {
      try step.record(&migrated)
      migrated["format"] = step.from + 1
    }
    return try JSONSerialization.data(withJSONObject: migrated)
  }
}
