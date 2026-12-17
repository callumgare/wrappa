import DiskImages
import Foundation

/// Making, attaching and detaching the prefix's disk image: `HDIUtilImaging`, through
/// `hdiutil`, or a stand-in for tests.
///
/// docs/implementation-notes.md § "Testing Wine" - Disk images behind `DiskImaging`
public protocol DiskImaging: Sendable {
  /// Makes a compressed read-only image of a folder at `image` (APFS, case-insensitive,
  /// a 64 GB volume costing only what it holds), leaving the folder as it was.
  func makeImage(of folder: URL, at image: URL) throws
  /// Attaches the image at a mount point, which is made if it's missing: with `shadow`,
  /// every write goes to the shadow, which is made if it's missing; without, read-only.
  func attach(_ image: URL, shadow: URL?, at mountPoint: URL) throws
  /// Detaches what's attached at a mount point, and anything attached from `image`
  /// (found by its path, as a volume no longer at the mount point is), forcing it if it
  /// must; whether it's detached now (true when nothing was). Fails when it can't tell
  /// what's attached, which is never taken for "detached".
  @discardableResult
  func detach(_ mountPoint: URL, image: URL?) throws -> Bool
  /// Whether an image is attached at a mount point; true when it can't tell.
  func isAttached(at mountPoint: URL) -> Bool
}

extension DiskImaging {
  /// Detaches what's attached at a mount point; whether it's detached now, false when it
  /// can't tell.
  @discardableResult
  public func detach(_ mountPoint: URL) -> Bool {
    (try? detach(mountPoint, image: nil)) ?? false
  }
}

/// The real disk images, through `hdiutil` under wrappa's attach lock: held across the
/// attach, again across the detach, and across making the image, which attaches one of
/// its own while it copies (docs/implementation-notes.md § "Attaching disk images").
public struct HDIUtilImaging: DiskImaging {
  /// The volume's name, as Finder would show it.
  public static let volumeName = "Wine prefix"

  let tools: DiskImages.Tools

  /// The Mac's own `hdiutil` and `diskutil`.
  public init() {
    tools = .system
  }

  /// With stand-ins for `hdiutil` and `diskutil`, for tests.
  package init(tools: DiskImages.Tools) {
    self.tools = tools
  }

  /// Makes the image with `hdiutil`, under the attach lock (``DiskImaging/makeImage(of:at:)``).
  public func makeImage(of folder: URL, at image: URL) throws {
    let scratch = image.deletingLastPathComponent()
      .appending(path: ".\(image.lastPathComponent)-\(UUID().uuidString).sparseimage")
    defer { try? FileManager.default.removeItem(at: scratch) }
    try? FileManager.default.removeItem(at: image)
    do {
      try DiskImages.withAttachLock(at: tools.attachLock) {
        try DiskImages.make(
          [
            "create", "-quiet", "-srcfolder", folder.path(percentEncoded: false), "-fs", "APFS",
            "-volname", Self.volumeName, "-format", "UDSP", "-size", "64g",
            scratch.path(percentEncoded: false),
          ], tools: tools)
      }
      try DiskImages.make(
        [
          "convert", "-quiet", scratch.path(percentEncoded: false), "-format", "ULFO", "-o",
          image.path(percentEncoded: false),
        ], tools: tools)
    } catch let failure as DiskImages.Failure {
      throw WineError("the prefix's disk image couldn't be made (\(failure))")
    } catch let failure as DiskImages.LockFailure {
      throw WineError("the prefix's disk image couldn't be made: \(failure)")
    }
  }

  /// Attaches it with `hdiutil`, under the attach lock
  /// (``DiskImaging/attach(_:shadow:at:)``).
  public func attach(_ image: URL, shadow: URL?, at mountPoint: URL) throws {
    try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
    var options = ["-nobrowse", "-noautoopen"]
    if let shadow {
      try FileManager.default.createDirectory(
        at: shadow.deletingLastPathComponent(), withIntermediateDirectories: true)
      options += ["-shadow", shadow.path(percentEncoded: false)]
    } else {
      options.append("-readonly")
    }
    options += ["-mountpoint", mountPoint.path(percentEncoded: false)]
    do {
      _ = try DiskImages.withAttachLock(at: tools.attachLock) {
        try DiskImages.attach(image, options: options, tools: tools)
      }
    } catch let failure as DiskImages.Failure {
      throw WineError(
        "the prefix's disk image \(image.lastPathComponent) couldn't be attached (\(failure))")
    } catch let failure as DiskImages.LockFailure {
      throw WineError(
        "the prefix's disk image \(image.lastPathComponent) couldn't be attached: \(failure)")
    }
  }

  /// Detaches it with `hdiutil`, under the attach lock
  /// (``DiskImaging/detach(_:image:)``).
  @discardableResult
  public func detach(_ mountPoint: URL, image: URL?) throws -> Bool {
    do {
      let output = try DiskImages.info(tools: tools)
      var devices = DiskImages.attachedDevices(mountedAt: mountPoint, in: output)
      if let image {
        for device in DiskImages.attachedDevices(of: image, in: output)
        where !devices.contains(device) {
          devices.append(device)
        }
      }
      guard !devices.isEmpty else { return true }
      // An APFS image lists two whole devices, the image's and the container synthesized
      // on it: detaching the image's takes the container with it, so each is detached
      // only while it's still attached.
      return try DiskImages.withAttachLock(at: tools.attachLock) {
        for device in devices where try DiskImages.isAttached(device: device, tools: tools) {
          DiskImages.detach(device, tools: tools)
        }
        return try devices.allSatisfy { try !DiskImages.isAttached(device: $0, tools: tools) }
      }
    } catch let failure as DiskImages.Failure {
      throw WineError(
        "can't tell whether the prefix's disk image at \(mountPoint.path(percentEncoded: false)) is detached (\(failure))"
      )
    } catch let failure as DiskImages.LockFailure {
      throw WineError(
        "the prefix's disk image at \(mountPoint.path(percentEncoded: false)) couldn't be detached: \(failure)"
      )
    }
  }

  /// Whether `hdiutil info` shows an image at the mount point; true when it can't tell.
  public func isAttached(at mountPoint: URL) -> Bool {
    guard let devices = try? DiskImages.attachedDevices(mountedAt: mountPoint, tools: tools) else {
      return true
    }
    return !devices.isEmpty
  }
}
