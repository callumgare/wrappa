import DiskImages
import Foundation
import WrappaExtensionKit

/// A disk image unpacked: attached read-only and out of sight, copied from, and detached,
/// whatever happens (docs/wrappfile/instructions.md § "ADD" - `--unpack`, a `.dmg`).
///
/// It's attached with `hdiutil`, which ships with macOS, through `DiskImages`, which
/// `WineKit` shares (docs/implementation-notes.md § "Attaching disk images").
package enum DiskImage {
  /// macOS's own hidden files at a volume's top, left out.
  static let hidden: Set<String> = [".Trashes", ".fseventsd", ".Spotlight-V100", ".DS_Store"]

  /// Attaches an image, runs `body` with its first volume's folder, and detaches it, even
  /// when `body` throws, all under the attach lock: a detach whose unmount stalls, with an
  /// attach in that window, can latch diskarbitration for two minutes.
  ///
  /// One that asks for a licence agreement to be accepted is attached only with
  /// `acceptLicense` (`ADD --accept-license`), which accepts it.
  static func withAttached<T>(
    _ image: URL, temporary: URL, acceptLicense: Bool = false, _ body: (URL) throws -> T
  ) throws -> T {
    if !acceptLicense && asksForLicense(image) {
      throw licenseRefusal(image)
    }
    do {
      return try DiskImages.withAttachLock {
        let attached = try attach(image, temporary: temporary, acceptLicense: acceptLicense)
        defer { DiskImages.detach(attached.device) }
        return try body(attached.volume)
      }
    } catch let failure as DiskImages.LockFailure {
      throw Refusal(failure.description)
    }
  }

  /// Attaches an image read-only and out of sight at a random folder; the caller holds the
  /// attach lock. One that fails has anything it attached detached first.
  static func attach(_ image: URL, temporary: URL, acceptLicense: Bool = false) throws
    -> DiskImages.Attached
  {
    let random = temporary.appending(path: "dmg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: random, withIntermediateDirectories: true)
    do {
      return try DiskImages.attach(
        image,
        options: [
          "-readonly", "-nobrowse", "-noautoopen", "-mountrandom",
          random.path(percentEncoded: false),
        ],
        // hdiutil shows the agreement through a pager and asks for it to be accepted on
        // standard input; with nothing there, it isn't.
        input: acceptLicense ? String(repeating: "Y\n", count: 64) : nil,
        environment: acceptLicense ? ["PAGER": "/bin/cat"] : [:])
    } catch let failure as DiskImages.Failure {
      let said = (failure.result.output + failure.result.errorOutput).lowercased()
      if !acceptLicense && (said.contains("licen") || said.contains("agree")) {
        throw licenseRefusal(image, hdiutil: failure.result.summary)
      }
      throw Refusal(
        "\(image.lastPathComponent) is a disk image that couldn't be attached (hdiutil: \(failure.result.summary))"
      )
    }
  }

  /// docs/wrappfile/instructions.md § "ADD" - `--accept-license`: without it, an image
  /// that asks for a licence agreement fails the step, naming the option.
  static func licenseRefusal(_ image: URL, hdiutil: String? = nil) -> Refusal {
    Refusal(
      "\(image.lastPathComponent) is a disk image that asks for its licence agreement to be accepted: give ADD --accept-license to accept it"
        + (hdiutil.map { " (hdiutil: \($0))" } ?? ""))
  }

  /// Whether an image asks for a licence agreement to be accepted when it's attached, as
  /// `hdiutil imageinfo` says; false when it can't tell, and attaching then finds out.
  static func asksForLicense(_ image: URL) -> Bool {
    guard
      let result = try? SystemProgram.run(
        "/usr/bin/hdiutil", ["imageinfo", "-plist", image.path(percentEncoded: false)],
        timeout: DiskImages.detachTimeout),
      result.status == 0
    else { return false }
    return asksForLicense(imageinfo: result.output)
  }

  /// `hdiutil imageinfo -plist`'s `Properties` → `Software License Agreement`.
  static func asksForLicense(imageinfo output: String) -> Bool {
    guard
      let plist = try? PropertyListSerialization.propertyList(
        from: Data(DiskImages.plistPart(of: output).utf8), format: nil) as? [String: Any],
      let properties = plist["Properties"] as? [String: Any]
    else { return false }
    return properties["Software License Agreement"] as? Bool ?? false
  }

  /// Copies a volume's contents into a folder, but macOS's own hidden files at its top.
  static func copyVolume(_ volume: URL, into folder: URL) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    for name in try manager.contentsOfDirectory(atPath: volume.path(percentEncoded: false))
    where !hidden.contains(name) {
      try manager.copyItem(at: volume.appending(path: name), to: folder.appending(path: name))
    }
  }
}
