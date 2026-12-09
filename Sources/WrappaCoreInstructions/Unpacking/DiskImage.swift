import Foundation
import WrappaExtensionKit

/// A disk image unpacked: attached read-only and out of sight, copied from, and detached,
/// whatever happens (docs/wrappfile/instructions.md § "ADD" - `--unpack`, a `.dmg`).
///
/// It's attached with `hdiutil`, which ships with macOS.
package enum DiskImage {
  /// macOS's own hidden files at a volume's top, left out.
  static let hidden: Set<String> = [".Trashes", ".fseventsd", ".Spotlight-V100", ".DS_Store"]

  /// How long attaching may take before it's given up on: longer than the two minutes
  /// after which a stuck `hdiutil attach` gives up by itself and lets the disk go.
  static let timeout: TimeInterval = 150
  static let detachTimeout: TimeInterval = 30

  /// Attaches an image, runs `body` with its first volume's folder, and detaches it, even
  /// when `body` throws.
  static func withAttached<T>(_ image: URL, temporary: URL, _ body: (URL) throws -> T) throws
    -> T
  {
    let attached = try attach(image, temporary: temporary)
    defer { detach(attached.device) }
    return try body(attached.volume)
  }

  struct Attached {
    /// The whole image's device, `/dev/diskN`, which detaching takes.
    var device: String
    var volume: URL
  }

  /// Attaches an image with `hdiutil`, at most one attach at a time on the Mac.
  ///
  /// Not `diskutil image attach`: one that's stuck hangs for good, its disk served by
  /// `diskimagesiod` (running as `_diskimagesiod`, which only root can stop), while a
  /// stuck `hdiutil attach` gives up after about two minutes and lets the disk go. And
  /// several attaches at once can make diskarbitration lose a disk, so they're taken in
  /// turn, across processes, under a lock.
  static func attach(_ image: URL, temporary: URL) throws -> Attached {
    let random = temporary.appending(path: "dmg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: random, withIntermediateDirectories: true)
    let result = try withAttachLock {
      try SystemProgram.run(
        "/usr/bin/hdiutil",
        [
          "attach", "-readonly", "-nobrowse", "-noautoopen", "-plist", "-mountrandom",
          random.path(percentEncoded: false), image.path(percentEncoded: false),
        ],
        timeout: timeout)
    }
    if result.status == 0, let attached = parseHdiutil(result.output) {
      return attached
    }
    if let device = wholeDevice(in: result.output) { detach(device) }
    throw Refusal(
      "\(image.lastPathComponent) is a disk image that couldn't be attached (hdiutil: \(result.summary))"
    )
  }

  /// The lock every attach by wrappa on the Mac takes in turn.
  static let attachLock = "/tmp/wrappa-disk-image-attach.lock"

  static func withAttachLock<T>(_ body: () throws -> T) throws -> T {
    let descriptor = open(attachLock, O_RDWR | O_CREAT | O_CLOEXEC, 0o666)
    guard descriptor >= 0 else { return try body() }
    defer { close(descriptor) }
    fchmod(descriptor, 0o666)
    // Waits for another attach for as long as it may take, and a little more.
    let deadline = Date().addingTimeInterval(timeout * 2)
    while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
      guard Date() < deadline else {
        throw Refusal("another disk image is still being attached: gave up waiting for it")
      }
      usleep(200_000)
    }
    defer { flock(descriptor, LOCK_UN) }
    return try body()
  }

  /// Detaches an image, forcing it when asked nicely fails, each try with a deadline.
  static func detach(_ device: String) {
    let tries: [(String, [String])] = [
      ("/usr/bin/hdiutil", ["detach", device]),
      ("/usr/bin/hdiutil", ["detach", device, "-force"]),
      ("/usr/sbin/diskutil", ["unmountDisk", "force", device]),
      ("/usr/sbin/diskutil", ["eject", device]),
    ]
    for (program, arguments) in tries
    where (try? SystemProgram.run(program, arguments, timeout: detachTimeout))?.status == 0 {
      return
    }
  }

  /// The first `/dev/diskN` a tool printed.
  static func wholeDevice(in output: String) -> String? {
    guard let range = output.range(of: #"/dev/disk[0-9]+"#, options: .regularExpression) else {
      return nil
    }
    return String(output[range])
  }

  /// `hdiutil attach -plist`'s first volume, and the image's device.
  static func parseHdiutil(_ output: String) -> Attached? {
    guard
      let plist = try? PropertyListSerialization.propertyList(
        from: Data(output.utf8), format: nil) as? [String: Any],
      let entities = plist["system-entities"] as? [[String: Any]],
      let device = entities.compactMap({ $0["dev-entry"] as? String }).first.flatMap(wholeDevice),
      let mount = entities.compactMap({ $0["mount-point"] as? String }).first
    else { return nil }
    return Attached(device: device, volume: URL(fileURLWithPath: mount))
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

/// Runs one of macOS's own programs to its end, or until a deadline, reading its output.
package enum SystemProgram {
  package struct Result: Sendable {
    package var status: Int32
    package var output: String
    package var errorOutput: String
    package var timedOut: Bool

    var summary: String {
      if timedOut { return "it didn't finish in time" }
      let text = (errorOutput.isEmpty ? output : errorOutput)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return "exit \(status)" + (text.isEmpty ? "" : ": \(text)")
    }
  }

  package static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval)
    throws -> Result
  {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-program-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let outputFile = folder.appending(path: "out")
    let errorFile = folder.appending(path: "err")
    FileManager.default.createFile(atPath: outputFile.path(percentEncoded: false), contents: nil)
    FileManager.default.createFile(atPath: errorFile.path(percentEncoded: false), contents: nil)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = try FileHandle(forWritingTo: outputFile)
    process.standardError = try FileHandle(forWritingTo: errorFile)
    process.standardInput = FileHandle.nullDevice
    try process.run()
    let deadline = Date().addingTimeInterval(timeout)
    var timedOut = false
    while process.isRunning {
      if Date() > deadline {
        timedOut = true
        process.terminate()
        usleep(500_000)
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        break
      }
      usleep(20_000)
    }
    process.waitUntilExit()
    return Result(
      status: process.terminationStatus,
      output: String(decoding: (try? Data(contentsOf: outputFile)) ?? Data(), as: UTF8.self),
      errorOutput: String(decoding: (try? Data(contentsOf: errorFile)) ?? Data(), as: UTF8.self),
      timedOut: timedOut)
  }
}
