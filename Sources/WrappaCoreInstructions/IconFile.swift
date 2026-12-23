import Foundation

/// An app's icon file, which macOS shows only when it's an `.icns`
/// (docs/wrapp/instructions/app.md § "APP").
package enum IconFile {
  /// The warning for an icon that isn't an `.icns`, by its first bytes; nil for one that
  /// is, or that can't be read, which is reported where it's used.
  package static func warning(for file: URL, named name: String) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
    defer { try? handle.close() }
    guard let head = try? handle.read(upToCount: 4) ?? Data(), head != Data("icns".utf8) else {
      return nil
    }
    return "the app's icon \(name) isn't an .icns file, so macOS won't show it"
  }
}
