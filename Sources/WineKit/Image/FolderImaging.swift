import Foundation

/// A stand-in for disk images, for tests: no `hdiutil`, no attach lock, in a moment.
///
/// Making an image copies the folder to `<image>.folder` beside an image file of a few
/// random bytes, so each image has a new hash, as `hdiutil` gives each image new ids.
/// Attaching clones that folder, or the shadow's when there is one, to the mount point;
/// detaching moves the mount point's contents into the shadow, a folder at the shadow's
/// path. A test hook, never spec.
///
/// docs/implementation-notes.md § "Testing Wine" - Disk images behind `DiskImaging`
@_spi(Testing) public struct FolderImaging: DiskImaging {
  /// The file marking a mount point attached, beside it.
  static func marker(of mountPoint: URL) -> URL {
    mountPoint.deletingLastPathComponent()
      .appending(path: ".\(mountPoint.lastPathComponent).folder-imaging.json")
  }

  struct Attachment: Codable {
    var shadow: String?
  }

  /// The stand-in; it has nothing to configure.
  public init() {}

  /// The folder an image's contents are kept in, `<image>.folder`.
  public static func folder(of image: URL) -> URL {
    image.deletingLastPathComponent().appending(
      path: image.lastPathComponent + ".folder", directoryHint: .isDirectory)
  }

  /// Copies the folder to `<image>.folder`, and writes a few random bytes as the image.
  public func makeImage(of folder: URL, at image: URL) throws {
    let copy = Self.folder(of: image)
    try? FileManager.default.removeItem(at: copy)
    try FileManager.default.copyItem(at: folder, to: copy)
    var bytes = [UInt8](repeating: 0, count: 32)
    for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
    try Data(bytes).write(to: image)
  }

  /// Clones the image's folder, or the shadow's when there is one, to the mount point,
  /// and writes the marker beside it.
  public func attach(_ image: URL, shadow: URL?, at mountPoint: URL) throws {
    guard !isAttached(at: mountPoint) else {
      throw WineError("\(mountPoint.path(percentEncoded: false)) has an image attached already")
    }
    let manager = FileManager.default
    let source: URL
    if let shadow, manager.fileExists(atPath: shadow.path(percentEncoded: false)) {
      source = shadow
    } else {
      source = Self.folder(of: image)
    }
    guard manager.fileExists(atPath: source.path(percentEncoded: false)) else {
      throw WineError("the prefix's disk image \(image.lastPathComponent) couldn't be attached")
    }
    try? manager.removeItem(at: mountPoint)
    try manager.createDirectory(
      at: mountPoint.deletingLastPathComponent(), withIntermediateDirectories: true)
    try manager.copyItem(at: source, to: mountPoint)
    let attachment = Attachment(shadow: shadow?.path(percentEncoded: false))
    try JSONEncoder().encode(attachment).write(to: Self.marker(of: mountPoint))
  }

  /// Moves the mount point's contents into the shadow, or removes them without one, and
  /// leaves the mount point empty; true when nothing was attached.
  @discardableResult
  public func detach(_ mountPoint: URL, image: URL?) throws -> Bool {
    let manager = FileManager.default
    let marker = Self.marker(of: mountPoint)
    guard let data = try? Data(contentsOf: marker),
      let attachment = try? JSONDecoder().decode(Attachment.self, from: data)
    else { return true }
    if let shadow = attachment.shadow.map({ URL(fileURLWithPath: $0, isDirectory: true) }) {
      try? manager.createDirectory(
        at: shadow.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? manager.removeItem(at: shadow)
      guard (try? manager.moveItem(at: mountPoint, to: shadow)) != nil else { return false }
    } else {
      try? manager.removeItem(at: mountPoint)
    }
    try? manager.createDirectory(at: mountPoint, withIntermediateDirectories: true)
    try? manager.removeItem(at: marker)
    return true
  }

  /// Whether the marker beside the mount point is there.
  public func isAttached(at mountPoint: URL) -> Bool {
    FileManager.default.fileExists(atPath: Self.marker(of: mountPoint).path(percentEncoded: false))
  }
}
