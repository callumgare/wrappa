import Foundation
import Testing
import WrappaExtensionKit
import WrappaTestSupport

@testable import WrappaCoreInstructions

/// wrappa's own unpackers, and what they refuse
/// (docs/wrappfile/instructions.md § "ADD" - `--unpack`).
@Suite struct UnpackerTests {
  let root: URL
  let source: URL

  init() throws {
    root = FileManager.default.temporaryDirectory
      .appending(path: "wrappa-unpack-\(UUID().uuidString)", directoryHint: .isDirectory)
    source = root.appending(path: "src", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(
      at: source.appending(path: "Drift"), withIntermediateDirectories: true)
    try "hi\n".write(
      to: source.appending(path: "Drift/readme.txt"), atomically: true, encoding: .utf8)
  }

  /// Runs a shell command in the source folder, to make an archive with macOS's tools.
  func make(_ command: String) throws {
    let result = try runProgram(
      "/bin/sh", ["-c", command], currentDirectory: source,
      environment: ["PATH": "/usr/bin:/bin:/usr/sbin"])
    try #require(result.status == 0, "\(command): \(result.errorOutput)")
  }

  func unpackAll(_ name: String) throws -> URL {
    let out = root.appending(path: "out-\(UUID().uuidString)", directoryHint: .isDirectory)
    try Unpacker.unpackAll(source.appending(path: name), into: out, temporary: root)
    return out
  }

  func refusal(_ body: () throws -> Void) -> String? {
    do {
      try body()
      return nil
    } catch {
      return "\(error)"
    }
  }

  @Test func unpacksATarIntoTheFolder() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make("bsdtar -cf game.tar Drift")
    let out = try unpackAll("game.tar")
    #expect(
      try String(contentsOf: out.appending(path: "Drift/readme.txt"), encoding: .utf8) == "hi\n")
  }

  /// An entry with an absolute path fails, naming it, and nothing is written there.
  @Test func refusesAnAbsoluteEntry() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let outside = root.appending(path: "escaped.txt").path(percentEncoded: false)
    try make("bsdtar -cPf game.tar -s ',^Drift/readme.txt$,\(outside),' Drift/readme.txt")
    let message = refusal { _ = try unpackAll("game.tar") }
    #expect(message?.contains(outside) == true, "\(message ?? "unpacked")")
    #expect(!FileManager.default.fileExists(atPath: outside))
  }

  @Test func refusesAnEntryWithDotDot() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make("bsdtar -cf game.tar -s ',^Drift/readme.txt$,Drift/../../up.txt,' Drift/readme.txt")
    let message = refusal { _ = try unpackAll("game.tar") }
    #expect(message?.contains("Drift/../../up.txt") == true, "\(message ?? "unpacked")")
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "up.txt").path))
  }

  /// A link is kept, but nothing is written through it, as libarchive's
  /// `SECURE_SYMLINKS` would refuse.
  @Test func writesNothingThroughALink() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let outside = root.appending(path: "outside", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    try make(
      "ln -s \(outside.path(percentEncoded: false)) link && mkdir -p staged/link && "
        + "printf x > staged/link/planted.txt && bsdtar -cf game.tar link -C staged link/planted.txt"
    )
    let message = refusal { _ = try unpackAll("game.tar") }
    #expect(message?.contains("link/planted.txt") == true, "\(message ?? "unpacked")")
    #expect(!FileManager.default.fileExists(atPath: outside.appending(path: "planted.txt").path))
  }

  /// A hard link to an earlier entry that's a symlink links the symlink, never the file
  /// it leads to, so a file outside <dest> is never linked in.
  @Test func aHardLinkNeverFollowsASymlinkOut() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let outside = root.appending(path: "outside.txt")
    try "secret\n".write(to: outside, atomically: true, encoding: .utf8)
    try make(
      "ln -s \(outside.path(percentEncoded: false)) evil && ln -P evil copy && "
        + "bsdtar -cf game.tar evil copy")
    let message = refusal { _ = try unpackAll("game.tar") }
    #expect(message?.contains("copy") == true, "\(message ?? "unpacked")")
  }

  /// A hard link naming no file (`.`) fails cleanly.
  @Test func aHardLinkNamingNoFileFails() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make(
      "ln Drift/readme.txt Drift/copy.txt && "
        + "bsdtar -cf game.tar -s ',^Drift/readme.txt$,.,' Drift/readme.txt Drift/copy.txt")
    let message = refusal { _ = try unpackAll("game.tar") }
    #expect(message?.contains("Drift/copy.txt") == true, "\(message ?? "unpacked")")
    let one = refusal {
      _ = try Unpacker.extract(
        "Drift/copy.txt", from: source.appending(path: "game.tar"),
        into: root.appending(path: "one"), temporary: root)
    }
    #expect(one?.contains("Drift/copy.txt") == true, "\(one ?? "extracted")")
  }

  /// A hard link between two files is unpacked as one, and either name can be taken out.
  @Test func unpacksAndTakesOutAHardLink() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make("ln Drift/readme.txt Drift/copy.txt && bsdtar -cf game.tar Drift")
    let out = try unpackAll("game.tar")
    for name in ["readme.txt", "copy.txt"] {
      #expect(
        try String(contentsOf: out.appending(path: "Drift/\(name)"), encoding: .utf8) == "hi\n")
      let file = try Unpacker.extract(
        "Drift/\(name)", from: source.appending(path: "game.tar"),
        into: root.appending(path: "one-\(name)"), temporary: root)
      #expect(try String(contentsOf: file, encoding: .utf8) == "hi\n")
    }
  }

  @Test func keepsALinkAsItIs() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make("ln -s readme.txt Drift/latest.txt && bsdtar -cf game.tar Drift")
    let out = try unpackAll("game.tar")
    #expect(
      try FileManager.default.destinationOfSymbolicLink(
        atPath: out.appending(path: "Drift/latest.txt").path(percentEncoded: false)) == "readme.txt"
    )
  }

  /// A single compressed file unpacks to that one file, named without its extension.
  @Test(arguments: ["gzip", "bzip2"])
  func aSingleCompressedFile(compressor: String) throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let suffix = compressor == "gzip" ? "gz" : "bz2"
    try make("cp Drift/readme.txt readme.txt && \(compressor) readme.txt")
    let out = try unpackAll("readme.txt.\(suffix)")
    #expect(try String(contentsOf: out.appending(path: "readme.txt"), encoding: .utf8) == "hi\n")
  }

  @Test func refusesZstdNamingARegisteredUnpacker() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try Data([0x28, 0xB5, 0x2F, 0xFD, 0, 0, 0, 0]).write(to: source.appending(path: "x.tar.zst"))
    let message = refusal { _ = try unpackAll("x.tar.zst") }
    #expect(message?.contains("zstd") == true)
    #expect(message?.contains("REGISTER UNPACKER") == true)
  }

  /// The refusal carries libarchive's own reason.
  @Test func refusesAFileThatIsntAnArchive() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    let message = refusal { _ = try unpackAll("Drift/readme.txt") }
    #expect(message?.contains("libarchive: ") == true, "\(message ?? "unpacked")")
  }

  @Test func takesOneFileOut() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    try make("zip -q -r game.zip Drift")
    let file = try Unpacker.extract(
      "Drift/readme.txt", from: source.appending(path: "game.zip"),
      into: root.appending(path: "one"), temporary: root)
    #expect(file.lastPathComponent == "readme.txt")
    #expect(try String(contentsOf: file, encoding: .utf8) == "hi\n")
    #expect(
      refusal {
        _ = try Unpacker.extract(
          "Drift/missing.txt", from: source.appending(path: "game.zip"),
          into: root.appending(path: "two"), temporary: root)
      } != nil)
  }

  /// An attach given up on is found by its image's path in `hdiutil info`, to be
  /// detached.
  @Test func findsTheDisksAttachedFromAnImage() {
    let info = """
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict><key>images</key><array>
        <dict><key>image-path</key><string>/private/tmp/other.dmg</string>
          <key>system-entities</key><array><dict><key>dev-entry</key><string>/dev/disk5</string></dict></array></dict>
        <dict><key>image-path</key><string>/private/tmp/game.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk7</string></dict>
            <dict><key>dev-entry</key><string>/dev/disk7s1</string></dict></array></dict>
      </array></dict></plist>
      """
    #expect(
      DiskImage.attachedDevices(of: URL(fileURLWithPath: "/private/tmp/game.dmg"), in: info)
        == ["/dev/disk7"])
  }

  /// @see docs/wrappfile/instructions.md § "ADD" - `--accept-license`
  @Test(arguments: [true, false])
  func readsWhetherAnImageAsksForALicence(asks: Bool) {
    let info = """
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict>
      <key>Format</key><string>UDZO</string>
      <key>Properties</key><dict>
      <key>Encrypted</key><false/>
      <key>Software License Agreement</key><\(asks)/>
      </dict></dict></plist>
      """
    #expect(DiskImage.asksForLicense(imageinfo: info) == asks)
    #expect(!DiskImage.asksForLicense(imageinfo: "not a property list"))
  }

  /// The agreement hdiutil shows before its property list is skipped when that's read.
  @Test func readsAttachOutputAfterAnAgreement() {
    let output = """
      SOFTWARE LICENSE AGREEMENT
      Agree Y/N? <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict><key>system-entities</key><array>
      <dict><key>dev-entry</key><string>/dev/disk9</string></dict>
      <dict><key>dev-entry</key><string>/dev/disk9s1</string>
      <key>mount-point</key><string>/private/tmp/dmg-x</string></dict>
      </array></dict></plist>
      """
    let attached = DiskImage.parseHdiutil(DiskImage.plistPart(of: output))
    #expect(attached?.device == "/dev/disk9")
    #expect(attached?.volume.path == "/private/tmp/dmg-x")
  }

  /// The answer to hdiutil's question reaches it on standard input.
  @Test func givesAProgramItsInput() throws {
    let result = try SystemProgram.run("/bin/cat", [], timeout: 10, input: "Y\nY\n")
    #expect(result.output == "Y\nY\n")
    #expect(try SystemProgram.run("/bin/cat", [], timeout: 10).output.isEmpty)
  }

  /// Recognised by contents: a UDIF image by its `koly` trailer, zstd by its magic.
  @Test func recognisesByContents() throws {
    defer { try? FileManager.default.removeItem(at: root) }
    var image = Data(count: 1024)
    image.replaceSubrange(512..<516, with: Data("koly".utf8))
    try image.write(to: source.appending(path: "notes.txt"))
    #expect(try Unpacker.kind(of: source.appending(path: "notes.txt")) == .diskImage)
    #expect(try Unpacker.kind(of: source.appending(path: "Drift/readme.txt")) == .other)
  }
}
