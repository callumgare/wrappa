import Foundation
import Testing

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
