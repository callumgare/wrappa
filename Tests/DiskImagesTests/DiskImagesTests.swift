import Foundation
import Testing
import WrappaTestSupport

@testable import DiskImages

/// What `hdiutil` says, read without attaching anything.
@Suite struct DiskImagesTests {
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
      DiskImages.attachedDevices(of: URL(fileURLWithPath: "/private/tmp/game.dmg"), in: info)
        == ["/dev/disk7"])
  }

  /// What a killed session left attached is found by its mount point.
  /// @see docs/modules/wine.md § "At launch" - `hdiutil detach -force` of any old attachment
  @Test func findsTheDisksMountedAtAFolder() {
    let info = """
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict><key>images</key><array>
        <dict><key>image-path</key><string>/private/tmp/game.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk7</string></dict>
            <dict><key>dev-entry</key><string>/dev/disk7s1</string>
              <key>mount-point</key><string>/private/tmp/wine/com.example.drift/prefix</string></dict>
          </array></dict>
        <dict><key>image-path</key><string>/private/tmp/other.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk8s1</string>
              <key>mount-point</key><string>/Volumes/Other</string></dict>
          </array></dict>
      </array></dict></plist>
      """
    #expect(
      DiskImages.attachedDevices(
        mountedAt: URL(fileURLWithPath: "/private/tmp/wine/com.example.drift/prefix/"), in: info)
        == ["/dev/disk7"])
    #expect(
      DiskImages.attachedDevices(mountedAt: URL(fileURLWithPath: "/Volumes/None"), in: info)
        .isEmpty)
  }

  /// What a build attached is found by its image's file or its mount point being in the
  /// build's folders; another's isn't, nor one in a folder whose name only starts alike.
  /// @see docs/wrapp/processes-and-mounts.md § "A `RUN`'s processes"
  @Test func findsTheDisksAttachedWithinFolders() {
    let info = """
      <?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict><key>images</key><array>
        <dict><key>image-path</key><string>/private/tmp/caches/builds/b1/stages/0/prefix.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk7</string></dict>
          </array></dict>
        <dict><key>image-path</key><string>/Users/x/Downloads/setup.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk8s1</string>
              <key>mount-point</key><string>/tmp/caches/builds/b1/tmp/4/dmg-x</string></dict>
          </array></dict>
        <dict><key>image-path</key><string>/private/tmp/caches/builds/b12/stages/0/prefix.dmg</string>
          <key>system-entities</key><array>
            <dict><key>dev-entry</key><string>/dev/disk9</string></dict>
          </array></dict>
      </array></dict></plist>
      """
    #expect(
      DiskImages.attachedDevices(
        within: [URL(fileURLWithPath: "/tmp/caches/builds/b1")], in: info)
        == ["/dev/disk7", "/dev/disk8"])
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
    let attached = DiskImages.parseHdiutil(DiskImages.plistPart(of: output))
    #expect(attached?.device == "/dev/disk9")
    #expect(attached?.volume.path == "/private/tmp/dmg-x")
  }

  /// @see docs/implementation-notes.md § "Attaching disk images" - an escalation that
  /// only unmounts isn't a detach
  @Test func aDetachSucceedsOnlyOnceTheDeviceIsGone() throws {
    let folder =
      testTemporaryDirectory
      .appending(path: "fake-disk-tools-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = try FakeDiskTools(in: folder)
    let tools = DiskImages.Tools(
      hdiutil: fake.hdiutil, diskutil: fake.diskutil, attachLock: fake.attachLock)
    try fake.attach(
      device: "/dev/disk7", image: URL(fileURLWithPath: "/private/tmp/game.dmg"),
      mountPoint: URL(fileURLWithPath: "/private/tmp/game"))

    // Busy: hdiutil refuses, diskutil unmounts but the disk stays, and eject fails.
    fake.set("detach-refused")
    #expect(!DiskImages.detach("/dev/disk7", tools: tools))
    #expect(fake.calls.contains("diskutil unmountDisk force /dev/disk7"))
    #expect(fake.calls.contains("diskutil eject /dev/disk7"))
    #expect(fake.devices == ["/dev/disk7"])

    // hdiutil saying it did isn't enough.
    fake.set("detach-refused", false)
    fake.set("detach-lies")
    #expect(!DiskImages.detach("/dev/disk7", tools: tools))

    fake.set("eject-works")
    #expect(DiskImages.detach("/dev/disk7", tools: tools))
    #expect(fake.devices.isEmpty)
  }

  /// `hdiutil info` failing is "can't tell", never "nothing attached".
  @Test func aFailedInfoIsUnknown() throws {
    let folder =
      testTemporaryDirectory
      .appending(path: "fake-disk-tools-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fake = try FakeDiskTools(in: folder)
    let tools = DiskImages.Tools(
      hdiutil: fake.hdiutil, diskutil: fake.diskutil, attachLock: fake.attachLock)
    let mount = URL(fileURLWithPath: "/private/tmp/game")
    try fake.attach(
      device: "/dev/disk7", image: URL(fileURLWithPath: "/private/tmp/game.dmg"),
      mountPoint: mount)
    #expect(try DiskImages.isAttached(device: "/dev/disk7", tools: tools))
    #expect(try DiskImages.attachedDevices(mountedAt: mount, tools: tools) == ["/dev/disk7"])
    fake.set("info-fails")
    #expect(throws: DiskImages.Failure.self) {
      try DiskImages.isAttached(device: "/dev/disk7", tools: tools)
    }
    #expect(throws: DiskImages.Failure.self) {
      try DiskImages.attachedDevices(mountedAt: mount, tools: tools)
    }
    #expect(!DiskImages.detach("/dev/disk7", tools: tools))
  }

  /// The answer to hdiutil's question reaches it on standard input.
  @Test func givesAProgramItsInput() throws {
    let result = try SystemProgram.run("/bin/cat", [], timeout: 10, input: "Y\nY\n")
    #expect(result.output == "Y\nY\n")
    #expect(try SystemProgram.run("/bin/cat", [], timeout: 10).output.isEmpty)
  }

  /// A program past its deadline is ended, and says so.
  @Test func endsAProgramPastItsDeadline() throws {
    let result = try SystemProgram.run("/bin/sleep", ["30"], timeout: 0.3)
    #expect(result.timedOut)
    #expect(result.summary == "it didn't finish in time")
  }
}

/// Paths read by their text or as real paths, keeping `/private`, which Foundation takes
/// off a path that exists and not off one that doesn't.
@Suite struct MacPathTests {
  @Test func aPrivatePathKeepsPrivate() {
    #expect(MacPath.normalized("/private/tmp/./a/../b/") == "/private/tmp/b")
  }

  @Test func aMissingPathHasItsFoldersResolved() {
    let missing = "wrappa-missing-\(UUID().uuidString)"
    #expect(
      MacPath.realText(URL(fileURLWithPath: "/tmp/\(missing)/x")) == "/private/tmp/\(missing)/x")
  }

  @Test func aPathIsInsideAFolderHoweverEachIsWritten() {
    #expect(
      MacPath.isAtOrInside(URL(fileURLWithPath: "/tmp/a/b"), URL(fileURLWithPath: "/private/tmp")))
    #expect(!MacPath.isAtOrInside(URL(fileURLWithPath: "/tmpx"), URL(fileURLWithPath: "/tmp")))
  }
}
