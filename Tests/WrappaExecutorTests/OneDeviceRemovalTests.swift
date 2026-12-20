import Darwin
import Foundation
import Testing

import let WrappaTestSupport.testTemporaryDirectory

@testable import WrappaExecutor

/// Removing what's at a set-aside path's original place never crosses onto another
/// volume: a device boundary is simulated by the device each path is said to be on, and
/// read from the Mac only where it can't remove anything.
/// @see docs/extensions/extension-protocol.md § "`set-aside`: moving a target's contents aside" - never crossing onto another volume
@Suite struct OneDeviceRemovalTests {
  /// A folder holding `a.txt` and `inner/mnt/b.txt`, and a device lookup that puts
  /// `inner/mnt` and what's in it on another device.
  private func tree() throws -> (root: URL, top: String, device: OneDeviceRemoval.Device) {
    let root =
      testTemporaryDirectory
      .appending(path: "wrappa-one-device-\(UUID().uuidString)", directoryHint: .isDirectory)
    let top = root.appending(path: "top")
    try FileManager.default.createDirectory(
      at: top.appending(path: "inner/mnt"), withIntermediateDirectories: true)
    try Data("a\n".utf8).write(to: top.appending(path: "a.txt"))
    try Data("b\n".utf8).write(to: top.appending(path: "inner/mnt/b.txt"))
    let mount = top.appending(path: "inner/mnt").path(percentEncoded: false)
    let device: OneDeviceRemoval.Device = { path in
      guard let real = OneDeviceRemoval.device(path) else { return nil }
      return path == mount || path.hasPrefix(mount + "/") ? real &+ 1 : real
    }
    return (root, top.path(percentEncoded: false), device)
  }

  @Test func aTreeOnOneDeviceIsRemoved() throws {
    let (root, top, _) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    try OneDeviceRemoval.remove(top)
    #expect(!FileManager.default.fileExists(atPath: top))
  }

  @Test func aTreeHoldingAMountPointIsLeftWhole() throws {
    let (root, top, device) = try tree()
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(throws: OneDeviceRemoval.OnAnotherDevice.self) {
      try OneDeviceRemoval.remove(top, device: device)
    }
    // Refused before anything was removed.
    #expect(FileManager.default.fileExists(atPath: top + "/a.txt"))
    #expect(FileManager.default.fileExists(atPath: top + "/inner/mnt/b.txt"))
  }

  /// `/dev` is a volume of its own: found as one, by reading only.
  @Test func aRealMountPointIsFound() throws {
    #expect(try OneDeviceRemoval.firstOnAnotherDevice(in: "/dev") == "/dev")
  }
}
